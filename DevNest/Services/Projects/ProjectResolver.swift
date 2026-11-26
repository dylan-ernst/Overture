import Foundation

/// Turns a process working directory into the project it belongs to.
///
/// Pure rules over a path plus existence checks, so it is fully testable and never reads
/// the contents of a file. The climb is bounded and stops at the home directory, so a
/// server started from somewhere random can never be labelled with an unrelated project.
struct ProjectResolver: ProjectResolving {
    /// Files and folders that mark a project root, nearest one wins.
    ///
    /// Package manifests come before `.git` so a package inside a monorepo resolves to the
    /// package rather than the whole repository.
    static let markers: [String] = [
        "package.json", "Cargo.toml", "go.mod", "pyproject.toml", "requirements.txt",
        "Gemfile", "composer.json", "pubspec.yaml", "mix.exs", "build.gradle",
        "build.gradle.kts", "pom.xml", "Package.swift",
        // Last resort, and deliberately the only one that is not a package manifest.
        // `Makefile` and `CMakeLists.txt` are not here on purpose: both are common in
        // subdirectories, so they would label a subfolder as the project. Those repos
        // still resolve, through `.git`.
        ".git",
    ]

    /// Install prefixes that belong to a package manager or to macOS, never to a project.
    ///
    /// Without this, a Homebrew service whose working directory is
    /// `/opt/homebrew/var/postgresql@15` climbs to `/opt/homebrew`, which is itself a git
    /// repository, and PostgreSQL gets labelled "Homebrew".
    static let excludedPrefixes: [String] = [
        "/opt/homebrew", "/opt/local", "/usr", "/bin", "/sbin", "/System", "/Library",
        "/Applications", "/private/var", "/var", "/cores", "/dev", "/Volumes/Preboot",
    ]

    /// How far to climb before giving up. A project root deeper than this below the
    /// working directory is not something a flat guess should invent.
    static let maximumClimb = 8

    private let checker: PathExistenceChecking
    private let homeDirectory: String

    init(checker: PathExistenceChecking = FileManagerPathChecker(), homeDirectory: String = NSHomeDirectory()) {
        self.checker = checker
        self.homeDirectory = Self.standardized(homeDirectory)
    }

    func resolve(workingDirectory: String) -> ProjectLocation? {
        let start = Self.standardized(workingDirectory)

        guard start.hasPrefix("/"), !Self.isExcluded(start) else { return nil }

        var directory = start

        for _ in 0..<Self.maximumClimb {
            // The home directory and the filesystem root are boundaries, not projects:
            // a loose `node server.js` run from home has no project to show.
            guard directory != "/", directory != homeDirectory, !Self.isExcluded(directory) else {
                return nil
            }

            if let marker = firstMarker(in: directory) {
                return ProjectLocation(root: directory, workingDirectory: start, marker: marker)
            }

            let parent = (directory as NSString).deletingLastPathComponent
            guard parent != directory, !parent.isEmpty else { return nil }
            directory = parent
        }

        return nil
    }

    private func firstMarker(in directory: String) -> String? {
        Self.markers.first { checker.exists(directory + "/" + $0) }
    }

    static func isExcluded(_ path: String) -> Bool {
        excludedPrefixes.contains { path == $0 || path.hasPrefix($0 + "/") }
    }

    /// Drops a trailing slash so `/tmp/site/` and `/tmp/site` are the same directory.
    static func standardized(_ path: String) -> String {
        var trimmed = path
        while trimmed.count > 1, trimmed.hasSuffix("/") {
            trimmed.removeLast()
        }
        return trimmed
    }
}
