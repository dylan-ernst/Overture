import Foundation

enum ServiceSortOption: String, CaseIterable, Identifiable, Sendable {
    case port
    case name
    case cpu
    case memory
    case uptime

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .port: "Port"
        case .name: "Service"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .uptime: "Uptime"
        }
    }
}

/// Pure filtering and sorting, kept out of the view models so it can be tested directly.
enum ServiceFilter {
    /// Ports below 1024 need root to bind, so nothing a developer starts lands there.
    /// Anything owned by another user is not this user's development work either.
    static func isDeveloperService(_ service: DevService, currentUser: String) -> Bool {
        if service.framework != nil { return true }
        guard service.port >= 1024 else { return false }
        guard let process = service.process else { return false }
        guard process.user == currentUser else { return false }
        return !CriticalProcessGuard.protectedPathPrefixes.contains { process.executablePath.hasPrefix($0) }
    }

    static func matches(_ service: DevService, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else { return true }
        return service.searchHaystack.contains(trimmed)
    }

    static func apply(
        to services: [DevService],
        query: String,
        includeSystemPorts: Bool,
        currentUser: String,
        sort: ServiceSortOption = .port,
        ascending: Bool = true
    ) -> [DevService] {
        let filtered = services.filter { service in
            (includeSystemPorts || isDeveloperService(service, currentUser: currentUser))
                && matches(service, query: query)
        }

        let sorted = filtered.sorted { lhs, rhs in
            switch sort {
            case .port: lhs.port < rhs.port
            case .name: lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            case .cpu: lhs.cpuPercent < rhs.cpuPercent
            case .memory: lhs.residentMemoryBytes < rhs.residentMemoryBytes
            case .uptime: lhs.uptime < rhs.uptime
            }
        }

        return ascending ? sorted : sorted.reversed()
    }
}
