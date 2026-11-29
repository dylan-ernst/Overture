import Foundation

/// The project a running service was started from.
///
/// Resolved from the process's working directory, which for a dev server started the usual
/// way (`npm run dev`, `vite`, `python -m app`) is the project root itself. The working
/// directory alone is not enough, because a server started from a subfolder reports that
/// subfolder, so the resolver climbs to the nearest directory that looks like a project.
struct ProjectLocation: Hashable, Sendable {
    /// Absolute path of the project root.
    let root: String
    /// The working directory the process actually reported, which may be below `root`.
    let workingDirectory: String
    /// The marker file or folder that identified `root`, kept so the interface can explain itself.
    let marker: String

    /// Folder name, punctuation turned into spaces and words capitalized:
    /// `Mint-Theory` reads as "Mint Theory". A name that already carries internal
    /// capitals keeps it, so `GymTracker` does not become "Gymtracker".
    var displayName: String { Self.displayName(forFolder: root) }

    /// The same naming for any folder, so a workspace created from a folder reads exactly as
    /// a running service from that folder does.
    static func displayName(forFolder path: String) -> String {
        let folder = (path as NSString).lastPathComponent
        let words = folder
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .split(separator: " ", omittingEmptySubsequences: true)
            .map(capitalizeKeepingInnerCaps)

        let joined = words.joined(separator: " ")
        return joined.isEmpty ? folder : joined
    }

    /// Path with the home directory shortened to `~`, which is how a developer reads it.
    var abbreviatedRoot: String {
        (root as NSString).abbreviatingWithTildeInPath
    }

    /// True when the server was started from a subfolder rather than the project root,
    /// which is worth showing because it changes which files the server is serving.
    var isServingFromSubfolder: Bool { workingDirectory != root }

    /// The part of the working directory below the root, for example `dist`.
    var subfolderPath: String? {
        guard isServingFromSubfolder, workingDirectory.hasPrefix(root + "/") else { return nil }
        return String(workingDirectory.dropFirst(root.count + 1))
    }

    private static func capitalizeKeepingInnerCaps(_ word: Substring) -> String {
        let hasInnerCapital = word.dropFirst().contains { $0.isUppercase }
        if hasInnerCapital, word.first?.isUppercase == true {
            return String(word)
        }
        return word.capitalized
    }
}
