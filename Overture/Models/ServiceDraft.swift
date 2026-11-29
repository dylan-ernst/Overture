import Foundation

/// One environment variable row in the service editor.
struct EnvironmentEntry: Identifiable, Equatable {
    let id: UUID
    var key: String
    var value: String
    var isSecret: Bool
    /// A secret already in the Keychain whose value the editor never loaded. It stays as
    /// saved until the user chooses to replace it, so opening the editor never reads a
    /// secret onto the screen.
    var keepsSavedSecret: Bool

    init(key: String = "", value: String = "", isSecret: Bool = false, keepsSavedSecret: Bool = false) {
        self.id = UUID()
        self.key = key
        self.value = value
        self.isSecret = isSecret
        self.keepsSavedSecret = keepsSavedSecret
    }

    var trimmedKey: String { key.trimmingCharacters(in: .whitespaces) }

    /// A row the user added and left blank, which is dropped rather than reported.
    var isBlank: Bool { trimmedKey.isEmpty && value.isEmpty && !keepsSavedSecret }

    /// Shell variable names: a letter or underscore, then letters, digits or underscores.
    var hasValidKey: Bool {
        guard let first = trimmedKey.unicodeScalars.first else { return false }
        let head = CharacterSet.letters.union(CharacterSet(charactersIn: "_"))
        let tail = head.union(.decimalDigits)
        return trimmedKey.unicodeScalars.allSatisfy(\.isASCII)
            && head.contains(first)
            && trimmedKey.unicodeScalars.allSatisfy { tail.contains($0) }
    }
}

/// What the service editor holds while the user types. A plain value, so every rule is
/// testable without SwiftData, the Keychain or a view.
struct ServiceDraft: Equatable {
    var name: String = ""
    var command: String = ""
    /// As typed. Empty means the workspace folder.
    var workingDirectory: String = ""
    var portText: String = ""
    var environment: [EnvironmentEntry] = []

    /// Another service in the same workspace, for the rules that are about the workspace as
    /// a whole: names and expected ports must not repeat.
    struct Sibling: Equatable {
        let name: String
        let port: Int?
    }

    enum Problem: Equatable {
        case missingName
        case nameInUse
        case missingCommand
        case multilineCommand
        case workingDirectoryNotFound
        case workingDirectoryNotAFolder
        case portNotANumber
        case portOutOfRange
        case portNeedsRoot
        case portInUse(by: String)
        case missingKey
        case invalidKey(String)
        case duplicateKey(String)
        case secretNeedsValue(String)

        var message: String {
            switch self {
            case .missingName: "Give the service a name."
            case .nameInUse: "Another service in this workspace has that name."
            case .missingCommand: "Enter the command that starts it."
            case .multilineCommand: "The command must be one line. Put a longer script in a file and run that."
            case .workingDirectoryNotFound: "That working directory does not exist."
            case .workingDirectoryNotAFolder: "That working directory is a file, not a folder."
            case .portNotANumber: "The port must be a number."
            case .portOutOfRange: "The port must be between 1024 and 65535."
            case .portNeedsRoot: "Ports below 1024 need root, which Overture never uses."
            case .portInUse(let name): "\(name) already expects this port."
            case .missingKey: "A variable has a value but no name."
            case .invalidKey(let key): "\(key) is not a valid variable name. Use letters, digits and underscores, not starting with a digit."
            case .duplicateKey(let key): "\(key) is set more than once."
            case .secretNeedsValue(let key): "Enter a value for the secret \(key)."
            }
        }

        /// Still-empty required fields are described quietly; everything else is an error.
        var isMissingField: Bool {
            self == .missingName || self == .missingCommand
        }
    }

    init() {}

    /// Loads a saved service. Secret values stay in the Keychain.
    init(editing service: WorkspaceService) {
        name = service.name
        command = service.command
        workingDirectory = service.workingDirectory
        portText = service.expectedPort.map(String.init) ?? ""

        let plain = service.environmentValues
            .sorted { $0.key < $1.key }
            .map { EnvironmentEntry(key: $0.key, value: $0.value) }
        let secret = service.secretEnvironmentKeys
            .sorted()
            .map { EnvironmentEntry(key: $0, isSecret: true, keepsSavedSecret: true) }
        environment = plain + secret
    }

    init(suggestion: ServiceSuggestion) {
        name = suggestion.name
        command = suggestion.command
        portText = suggestion.port.map(String.init) ?? ""
    }

    var trimmedName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }
    var trimmedCommand: String { command.trimmingCharacters(in: .whitespaces) }
    var trimmedWorkingDirectory: String { workingDirectory.trimmingCharacters(in: .whitespaces) }

    /// Nil when blank or not a valid port.
    var expectedPort: Int? {
        let text = portText.trimmingCharacters(in: .whitespaces)
        guard let port = Int(text), (1024...65535).contains(port) else { return nil }
        return port
    }

    /// The rows that will be saved: blank ones dropped, names trimmed.
    var savedEnvironment: [EnvironmentEntry] {
        environment.filter { !$0.isBlank }.map { entry in
            var entry = entry
            entry.key = entry.trimmedKey
            return entry
        }
    }

    /// Where the command will run: the workspace folder, or the typed path resolved against it.
    func resolvedWorkingDirectory(in workspaceDirectory: String) -> String {
        Self.resolveWorkingDirectory(trimmedWorkingDirectory, in: workspaceDirectory)
    }

    /// Shared with the runner, so a service starts exactly where the editor said it would.
    static func resolveWorkingDirectory(_ typed: String, in workspaceDirectory: String) -> String {
        let typed = typed.trimmingCharacters(in: .whitespaces)
        guard !typed.isEmpty else { return workspaceDirectory }
        let expanded = (typed as NSString).expandingTildeInPath
        let absolute = expanded.hasPrefix("/") ? expanded : (workspaceDirectory as NSString).appendingPathComponent(expanded)
        return (absolute as NSString).standardizingPath
    }

    /// Every reason the draft cannot be saved, in the order the form shows its fields.
    func problems(
        workspaceDirectory: String,
        siblings: [Sibling],
        fileManager: FileManager = .default
    ) -> [Problem] {
        var problems: [Problem] = []

        if trimmedName.isEmpty {
            problems.append(.missingName)
        } else if siblings.contains(where: { $0.name.caseInsensitiveCompare(trimmedName) == .orderedSame }) {
            problems.append(.nameInUse)
        }

        if trimmedCommand.isEmpty {
            problems.append(.missingCommand)
        } else if command.contains(where: \.isNewline) {
            problems.append(.multilineCommand)
        }

        // An empty working directory is the workspace folder, whose own problems the
        // workspace row already reports.
        if !trimmedWorkingDirectory.isEmpty {
            var isDirectory: ObjCBool = false
            let path = resolvedWorkingDirectory(in: workspaceDirectory)
            if !fileManager.fileExists(atPath: path, isDirectory: &isDirectory) {
                problems.append(.workingDirectoryNotFound)
            } else if !isDirectory.boolValue {
                problems.append(.workingDirectoryNotAFolder)
            }
        }

        problems += portProblems(siblings: siblings)
        problems += environmentProblems()
        return problems
    }

    // MARK: Private

    private func portProblems(siblings: [Sibling]) -> [Problem] {
        let text = portText.trimmingCharacters(in: .whitespaces)
        guard !text.isEmpty else { return [] }
        guard let port = Int(text) else { return [.portNotANumber] }
        if (1..<1024).contains(port) { return [.portNeedsRoot] }
        guard (1024...65535).contains(port) else { return [.portOutOfRange] }
        if let owner = siblings.first(where: { $0.port == port }) { return [.portInUse(by: owner.name)] }
        return []
    }

    private func environmentProblems() -> [Problem] {
        var problems: [Problem] = []
        var seen = Set<String>()

        for entry in savedEnvironment {
            if entry.key.isEmpty {
                problems.append(.missingKey)
            } else if !entry.hasValidKey {
                problems.append(.invalidKey(entry.key))
            } else if !seen.insert(entry.key).inserted {
                problems.append(.duplicateKey(entry.key))
            } else if entry.isSecret, !entry.keepsSavedSecret, entry.value.isEmpty {
                problems.append(.secretNeedsValue(entry.key))
            }
        }

        return problems
    }
}
