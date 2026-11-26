import Foundation

protocol ProjectResolving: Sendable {
    /// The project a working directory belongs to, or nil when it is not inside one.
    func resolve(workingDirectory: String) -> ProjectLocation?
}

/// Checks whether a path exists. Injected so the resolver's rules can be tested
/// against a fixed set of paths instead of whatever happens to be on this disk.
protocol PathExistenceChecking: Sendable {
    func exists(_ path: String) -> Bool
}

struct FileManagerPathChecker: PathExistenceChecking {
    func exists(_ path: String) -> Bool {
        FileManager.default.fileExists(atPath: path)
    }
}
