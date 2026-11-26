import Foundation

protocol PortScanning: Sendable {
    func listeningPorts() async throws -> [ListeningPort]
}
