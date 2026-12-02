import Foundation

/// Where the docker CLI and Docker Desktop live on this Mac, from a fixed list of the usual
/// install paths. Never a `PATH` lookup: the app is not started from a shell, so its `PATH`
/// is not the one Terminal has.
struct DockerLocator: Sendable {
    let homeDirectory: String
    let isExecutable: @Sendable (String) -> Bool
    let exists: @Sendable (String) -> Bool

    init(
        homeDirectory: String = NSHomeDirectory(),
        isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) },
        exists: @escaping @Sendable (String) -> Bool = { FileManager.default.fileExists(atPath: $0) }
    ) {
        self.homeDirectory = homeDirectory
        self.isExecutable = isExecutable
        self.exists = exists
    }

    /// Docker Desktop's link first, then Homebrew on both architectures, then the CLI inside
    /// the app bundle, then OrbStack and Rancher Desktop, which install their own.
    var cliCandidates: [String] {
        [
            "/usr/local/bin/docker",
            "/opt/homebrew/bin/docker",
            "/Applications/Docker.app/Contents/Resources/bin/docker",
            "\(homeDirectory)/.docker/bin/docker",
            "\(homeDirectory)/.orbstack/bin/docker",
            "\(homeDirectory)/.rd/bin/docker",
        ]
    }

    var desktopCandidates: [String] {
        ["/Applications/Docker.app", "\(homeDirectory)/Applications/Docker.app"]
    }

    func cliPath() -> String? {
        cliCandidates.first(where: isExecutable)
    }

    /// Lets the "not running" state offer to open Docker Desktop rather than only describe it.
    func desktopAppURL() -> URL? {
        desktopCandidates.first(where: exists).map { URL(fileURLWithPath: $0) }
    }
}
