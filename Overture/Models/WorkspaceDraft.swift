import Foundation

/// What the workspace editor holds while the user types. A plain value, so validation and
/// the smart defaults are testable without SwiftData or a view.
struct WorkspaceDraft: Equatable {
    var name: String = ""
    /// Absolute path of the project folder.
    var directoryPath: String = ""
    var symbolName: String = WorkspaceAppearance.defaultSymbol
    /// See `Workspace.prefersSymbol`.
    var prefersSymbol: Bool = false
    var tone: AccentTone = .blue

    /// The name the last folder suggested. While the name still equals it, picking another
    /// folder replaces it; once the user types their own, it is left alone.
    private(set) var suggestedName: String = ""

    enum Problem: Equatable {
        case missingName
        case missingFolder
        case folderNotAbsolute
        case folderNotFound
        case notAFolder
        case folderInUse(by: String)

        var message: String {
            switch self {
            case .missingName: "Give the workspace a name."
            case .missingFolder: "Choose the project folder."
            case .folderNotAbsolute: "The folder must be a full path, starting with / or ~."
            case .folderNotFound: "That folder does not exist."
            case .notAFolder: "That path is a file, not a folder."
            case .folderInUse(let name): "\(name) already uses this folder."
            }
        }
    }

    init() {}

    /// A new workspace for a folder, named after it.
    init(folder: String, tone: AccentTone) {
        self.tone = tone
        chooseFolder(folder)
    }

    /// Loads an existing workspace for editing. Its name counts as the user's own, so
    /// choosing a different folder does not rename it.
    init(editing workspace: Workspace) {
        name = workspace.name
        directoryPath = workspace.directoryPath
        symbolName = workspace.symbolName
        prefersSymbol = workspace.prefersSymbol
        tone = workspace.tone
    }

    /// Sets the folder and, unless the user has typed a name of their own, names the
    /// workspace after it.
    mutating func chooseFolder(_ path: String) {
        directoryPath = Self.normalize(path)
        let suggestion = directoryPath.isEmpty ? "" : ProjectLocation.displayName(forFolder: directoryPath)

        if trimmedName.isEmpty || name == suggestedName {
            name = suggestion
        }
        suggestedName = suggestion
    }

    /// Picking a symbol by hand means the user wants it over the favicon.
    mutating func chooseSymbol(_ symbol: String) {
        symbolName = symbol
        prefersSymbol = true
    }

    mutating func chooseFavicon() {
        prefersSymbol = false
    }

    var trimmedName: String {
        name.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Every reason the draft cannot be saved, in the order the form shows its fields.
    ///
    /// - Parameter otherFolders: folder path to workspace name for every workspace except
    ///   the one being edited, so a folder belongs to one workspace only.
    func problems(otherFolders: [String: String], fileManager: FileManager = .default) -> [Problem] {
        var problems: [Problem] = []

        if trimmedName.isEmpty { problems.append(.missingName) }

        let path = Self.normalize(directoryPath)
        if path.isEmpty {
            problems.append(.missingFolder)
        } else if !path.hasPrefix("/") {
            problems.append(.folderNotAbsolute)
        } else {
            var isDirectory: ObjCBool = false
            if !fileManager.fileExists(atPath: path, isDirectory: &isDirectory) {
                problems.append(.folderNotFound)
            } else if !isDirectory.boolValue {
                problems.append(.notAFolder)
            } else if let owner = otherFolders[path] {
                problems.append(.folderInUse(by: owner))
            }
        }

        return problems
    }

    /// Expands `~`, drops a trailing slash and resolves `..`, so the same folder typed two
    /// ways is recognized as one. Symlinks are kept as typed, since that is the path the
    /// user chose to work in.
    static func normalize(_ path: String) -> String {
        let trimmed = path.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return "" }
        let expanded = (trimmed as NSString).expandingTildeInPath
        guard expanded.hasPrefix("/") else { return expanded }
        return (expanded as NSString).standardizingPath
    }
}
