import Foundation

protocol SystemScanning: Sendable {
    func scan() async throws -> SystemSnapshot
}
