import Darwin
import Foundation

/// Launches services with `posix_spawn`, which, unlike `Foundation.Process`, can put the
/// child in a new process group before it runs a single instruction.
struct SpawnServiceLauncher: ServiceLaunching {
    func launch(_ spec: LaunchSpec) throws -> LaunchedProcess {
        var pipeEnds: [Int32] = [-1, -1]
        guard pipe(&pipeEnds) == 0 else { throw LaunchError.pipeFailed(errno) }
        let (readEnd, writeEnd) = (pipeEnds[0], pipeEnds[1])
        // Close-on-exec on both ends, so a command Overture runs on another thread while this
        // one is spawning cannot inherit the write end and hold the pipe open.
        _ = fcntl(readEnd, F_SETFD, FD_CLOEXEC)
        _ = fcntl(writeEnd, F_SETFD, FD_CLOEXEC)

        let pid: Int32
        do {
            pid = try spawn(spec, outputTo: writeEnd)
        } catch {
            close(readEnd)
            close(writeEnd)
            throw error
        }
        close(writeEnd)

        let process = LaunchedProcess(pid: pid)
        startReading(readEnd, into: process)
        startReaping(process)
        return process
    }

    func signal(group: Int32, _ signal: Int32) throws {
        // Group 0 and 1 mean "my own group" and launchd's to the kernel. Overture's own group
        // would take Overture down. None of them is a group Overture launched.
        guard group > 1, group != getpgrp() else { throw LaunchError.refusedGroup(group) }
        guard killpg(group, signal) == 0 else {
            if errno == ESRCH { return }
            throw LaunchError.signalFailed(group: group, code: errno)
        }
    }

    func isGroupAlive(_ group: Int32) -> Bool {
        guard group > 1 else { return false }
        return killpg(group, 0) == 0 || errno == EPERM
    }

    // MARK: Private

    private func spawn(_ spec: LaunchSpec, outputTo writeEnd: Int32) throws -> Int32 {
        var attributes: posix_spawnattr_t?
        posix_spawnattr_init(&attributes)
        defer { posix_spawnattr_destroy(&attributes) }

        // A new group led by the child, signals at their defaults (Overture's own handling
        // must not leak into a dev server), nothing blocked, and every descriptor closed
        // except the three set up below.
        let flags = POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_SETSIGDEF | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_CLOEXEC_DEFAULT
        posix_spawnattr_setflags(&attributes, Int16(flags))
        posix_spawnattr_setpgroup(&attributes, 0)
        var defaults = sigset_t()
        sigfillset(&defaults)
        posix_spawnattr_setsigdefault(&attributes, &defaults)
        var unblocked = sigset_t()
        sigemptyset(&unblocked)
        posix_spawnattr_setsigmask(&attributes, &unblocked)

        var actions: posix_spawn_file_actions_t?
        posix_spawn_file_actions_init(&actions)
        defer { posix_spawn_file_actions_destroy(&actions) }
        posix_spawn_file_actions_addchdir_np(&actions, spec.workingDirectory)
        posix_spawn_file_actions_addopen(&actions, STDIN_FILENO, "/dev/null", O_RDONLY, 0)
        posix_spawn_file_actions_adddup2(&actions, writeEnd, STDOUT_FILENO)
        posix_spawn_file_actions_adddup2(&actions, writeEnd, STDERR_FILENO)

        let arguments = [LaunchSpec.shellPath] + spec.arguments
        let environment = ProcessInfo.processInfo.environment
            .merging(spec.environment) { _, service in service }
            .map { "\($0.key)=\($0.value)" }

        let argv = arguments.map { strdup($0) } + [nil]
        let envp = environment.map { strdup($0) } + [nil]
        defer {
            argv.forEach { free($0) }
            envp.forEach { free($0) }
        }

        var pid: Int32 = 0
        let result = posix_spawn(&pid, LaunchSpec.shellPath, &actions, &attributes, argv, envp)
        guard result == 0 else { throw LaunchError.spawnFailed(result) }
        return pid
    }

    /// Drains the pipe until every process holding it has closed it, so a chatty server can
    /// never block on a full pipe buffer.
    private func startReading(_ readEnd: Int32, into process: LaunchedProcess) {
        Thread.detachNewThread {
            var buffer = [UInt8](repeating: 0, count: 4096)
            while true {
                let count = read(readEnd, &buffer, buffer.count)
                if count > 0 {
                    process.append(Data(buffer[0..<count]))
                } else if count < 0, errno == EINTR {
                    continue
                } else {
                    break
                }
            }
            close(readEnd)
        }
    }

    /// Overture is the parent, so it must reap the child or it stays a zombie. A blocking
    /// `waitpid` on its own thread cannot miss an exit that happens before anything is
    /// watching, which a kqueue registered after the spawn could.
    private func startReaping(_ process: LaunchedProcess) {
        let pid = process.pid
        Thread.detachNewThread {
            var status: Int32 = 0
            var result: Int32
            repeat {
                result = waitpid(pid, &status, 0)
            } while result == -1 && errno == EINTR
            // -1 here would mean someone else reaped it, which nothing in Overture does.
            process.finish(result == pid ? ServiceExit(waitStatus: status) : .exited(code: -1))
        }
    }
}
