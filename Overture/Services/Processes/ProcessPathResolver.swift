import Darwin
import Foundation

protocol ProcessPathResolving: Sendable {
    /// Absolute executable path for a pid, or nil when the kernel will not say.
    func path(for pid: Int32) -> String?
}

/// `ps` prints the executable path for most processes, but when a program was executed by
/// bare name it prints just that name. `proc_pidpath` always returns the real path and
/// needs no privileges for the current user's own processes.
struct LibprocPathResolver: ProcessPathResolving {
    func path(for pid: Int32) -> String? {
        var buffer = [CChar](repeating: 0, count: Int(MAXPATHLEN))
        let length = proc_pidpath(pid, &buffer, UInt32(buffer.count))
        guard length > 0 else { return nil }
        return String(cString: buffer)
    }
}
