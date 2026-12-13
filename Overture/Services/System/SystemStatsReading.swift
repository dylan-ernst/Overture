import Darwin
import Foundation

enum SystemStatsError: LocalizedError {
    case machCall(String, kern_return_t)

    var errorDescription: String? {
        switch self {
        case .machCall(let call, let code):
            "\(call) failed (\(String(cString: mach_error_string(code))))."
        }
    }
}

/// Whole-machine CPU and memory, read without root and without starting a process.
protocol SystemStatsReading: Sendable {
    func memory() throws -> MemoryReading
    func cpuTicks() throws -> CPUTicks
    /// Nil when the kernel does not report it.
    func memoryPressure() -> MemoryPressure?
    var coreCount: Int { get }
}

/// Reads the Mach host statistics, the same counters `vm_stat` and `top` print. Each call is
/// a single system call, microseconds, so sampling every two seconds costs nothing measurable.
struct MachSystemStatsReader: SystemStatsReading {
    /// Read once: every `mach_host_self()` adds a reference to the host port that is never
    /// released, and sampling every two seconds would pile them up over a long session.
    private static let host = mach_host_self()

    var coreCount: Int { ProcessInfo.processInfo.activeProcessorCount }

    func memory() throws -> MemoryReading {
        var stats = vm_statistics64()
        var count = mach_msg_type_number_t(MemoryLayout<vm_statistics64>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &stats) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics64(Self.host, HOST_VM_INFO64, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw SystemStatsError.machCall("host_statistics64", result) }

        var pageSize: vm_size_t = 0
        let pageResult = host_page_size(Self.host, &pageSize)
        guard pageResult == KERN_SUCCESS else { throw SystemStatsError.machCall("host_page_size", pageResult) }
        let page = UInt64(pageSize)
        let `internal` = UInt64(stats.internal_page_count)
        let purgeable = UInt64(stats.purgeable_count)
        return MemoryReading(
            total: ProcessInfo.processInfo.physicalMemory,
            app: (`internal` > purgeable ? `internal` - purgeable : 0) * page,
            wired: UInt64(stats.wire_count) * page,
            compressed: UInt64(stats.compressor_page_count) * page,
            cached: (UInt64(stats.external_page_count) + purgeable) * page
        )
    }

    func cpuTicks() throws -> CPUTicks {
        var load = host_cpu_load_info()
        var count = mach_msg_type_number_t(MemoryLayout<host_cpu_load_info>.stride / MemoryLayout<integer_t>.stride)
        let result = withUnsafeMutablePointer(to: &load) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                host_statistics(Self.host, HOST_CPU_LOAD_INFO, $0, &count)
            }
        }
        guard result == KERN_SUCCESS else { throw SystemStatsError.machCall("host_statistics", result) }

        let ticks = load.cpu_ticks
        return CPUTicks(
            user: UInt32(ticks.0),
            system: UInt32(ticks.1),
            idle: UInt32(ticks.2),
            nice: UInt32(ticks.3)
        )
    }

    func memoryPressure() -> MemoryPressure? {
        var level: Int32 = 0
        var size = MemoryLayout<Int32>.size
        guard sysctlbyname("kern.memorystatus_vm_pressure_level", &level, &size, nil, 0) == 0 else { return nil }
        return MemoryPressure(rawValue: Int(level))
    }
}
