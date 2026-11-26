import Foundation

/// One complete reading of the machine: what is listening, what is running, what collides.
struct SystemSnapshot: Sendable, Equatable {
    var services: [DevService]
    var processes: [SystemProcess]
    var conflicts: [PortConflict]
    var capturedAt: Date

    static let empty = SystemSnapshot(services: [], processes: [], conflicts: [], capturedAt: .distantPast)

    var recognizedServices: [DevService] { services.filter { $0.framework != nil } }

    var totalCPUPercent: Double { services.reduce(0) { $0 + $1.cpuPercent } }

    var totalMemoryBytes: UInt64 { services.reduce(0) { $0 + $1.residentMemoryBytes } }
}
