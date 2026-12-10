import Foundation

/// Which Homebrew installs this Mac has, from the two prefixes Homebrew itself uses. Never a
/// `PATH` lookup: the app is not started from a shell, so its `PATH` is not Terminal's.
struct HomebrewLocator: Sendable {
    /// Apple Silicon first, since that is where a current Mac's services live.
    static let prefixes = ["/opt/homebrew", "/usr/local"]

    let isExecutable: @Sendable (String) -> Bool

    init(isExecutable: @escaping @Sendable (String) -> Bool = { FileManager.default.isExecutableFile(atPath: $0) }) {
        self.isExecutable = isExecutable
    }

    func installations() -> [HomebrewInstallation] {
        Self.prefixes
            .map(HomebrewInstallation.init(prefix:))
            .filter { isExecutable($0.brewPath) }
    }
}
