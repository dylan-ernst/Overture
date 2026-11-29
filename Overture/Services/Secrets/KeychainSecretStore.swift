import Foundation
import Security

/// Secret environment values in the login keychain, as generic passwords.
///
/// One keychain service per Overture service (`<prefix>.<serviceID>`) with the variable
/// name as the account, so a whole service's secrets can be removed by service alone.
/// Items are readable only while the Mac is unlocked.
struct KeychainSecretStore: SecretStoring {
    struct KeychainError: LocalizedError, Equatable {
        let status: OSStatus

        var errorDescription: String? {
            let detail = SecCopyErrorMessageString(status, nil) as String? ?? "unknown error"
            return "Keychain error \(status): \(detail)"
        }
    }

    /// Changed only by tests, so they never touch Overture's real items.
    let servicePrefix: String

    init(servicePrefix: String = "dev.dylanernst.Overture.environment") {
        self.servicePrefix = servicePrefix
    }

    func value(for key: String, service: UUID) throws -> String? {
        var query = baseQuery(service: service, key: key)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = result as? Data, let text = String(data: data, encoding: .utf8) else {
            throw KeychainError(status: errSecDecode)
        }
        return text
    }

    func setValue(_ value: String, for key: String, service: UUID) throws {
        let data = Data(value.utf8)
        let query = baseQuery(service: service, key: key)

        let updateStatus = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        if updateStatus == errSecSuccess { return }
        guard updateStatus == errSecItemNotFound else { throw KeychainError(status: updateStatus) }

        var item = query
        item[kSecValueData as String] = data
        item[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlocked
        // What Keychain Access shows, so the item explains itself if someone finds it there.
        item[kSecAttrLabel as String] = "Overture: \(key)"
        let addStatus = SecItemAdd(item as CFDictionary, nil)
        guard addStatus == errSecSuccess else { throw KeychainError(status: addStatus) }
    }

    func removeValue(for key: String, service: UUID) throws {
        try delete(baseQuery(service: service, key: key))
    }

    /// Deletes in a loop because the login keychain removes only one matching item per
    /// `SecItemDelete`, measured: a service with two secrets kept one after a single call.
    /// Bounded, so a keychain that keeps reporting success cannot spin forever.
    func removeAll(service: UUID) throws {
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName(service),
        ]

        for _ in 0..<Self.maximumItemsPerService {
            let status = SecItemDelete(query as CFDictionary)
            if status == errSecItemNotFound { return }
            guard status == errSecSuccess else { throw KeychainError(status: status) }
        }
        throw KeychainError(status: errSecInternalError)
    }

    /// Far more variables than any service has, so reaching it means something is wrong.
    private static let maximumItemsPerService = 500

    // MARK: Private

    private func serviceName(_ service: UUID) -> String {
        "\(servicePrefix).\(service.uuidString)"
    }

    private func baseQuery(service: UUID, key: String) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: serviceName(service),
            kSecAttrAccount as String: key,
        ]
    }

    /// Nothing to delete is not a failure.
    private func delete(_ query: [String: Any]) throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}
