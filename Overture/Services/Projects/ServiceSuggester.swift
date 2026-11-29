import Foundation

/// A first service to offer for a folder, read from the files that say how it is run.
struct ServiceSuggestion: Equatable, Sendable {
    let name: String
    let command: String
    let port: Int?
    /// Where the suggestion came from, so the editor can say so rather than present a guess
    /// as if it were the user's own.
    let source: String
}

/// Reads a project folder and suggests the command that starts it.
///
/// Read only and bounded: it opens at most two small files and never runs anything. No
/// suggestion is a normal answer, not an error, since many projects are not web apps.
struct ServiceSuggester: Sendable {
    /// A dev script mentioning one of these tokens gets the matching name and port.
    /// First match wins, so more specific tokens come first.
    private static let devServers: [(token: String, name: String, port: Int)] = [
        ("next", "Next.js", 3000),
        ("nuxt", "Nuxt", 3000),
        ("astro", "Astro", 4321),
        ("ng serve", "Angular", 4200),
        ("react-scripts", "React", 3000),
        ("vue-cli-service", "Vue", 8080),
        ("vite", "Vite", 5173),
    ]

    /// A package.json larger than this is not one a person wrote, and is not worth parsing.
    private static let maximumManifestBytes = 1_000_000

    func suggestion(forFolder folder: String, fileManager: FileManager = .default) -> ServiceSuggestion? {
        if let node = nodeSuggestion(folder: folder, fileManager: fileManager) { return node }

        if fileManager.fileExists(atPath: (folder as NSString).appendingPathComponent("manage.py")) {
            return ServiceSuggestion(name: "Django", command: "python3 manage.py runserver", port: 8000, source: "manage.py")
        }

        return nil
    }

    // MARK: Private

    private func nodeSuggestion(folder: String, fileManager: FileManager) -> ServiceSuggestion? {
        let manifest = (folder as NSString).appendingPathComponent("package.json")
        guard
            let attributes = try? fileManager.attributesOfItem(atPath: manifest),
            let size = attributes[.size] as? Int, size <= Self.maximumManifestBytes,
            let data = fileManager.contents(atPath: manifest),
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let scripts = json["scripts"] as? [String: Any]
        else { return nil }

        // `dev` is the convention for a local server; `start` is the older one.
        guard let (scriptName, script) = ["dev", "start"].lazy
            .compactMap({ name in (scripts[name] as? String).map { (name, $0) } })
            .first
        else { return nil }

        let lowered = script.lowercased()
        let server = Self.devServers.first { lowered.contains($0.token) }
        let port = Self.explicitPort(in: script) ?? server?.port

        return ServiceSuggestion(
            name: server?.name ?? "Dev Server",
            command: runCommand(for: scriptName, folder: folder, fileManager: fileManager),
            port: port,
            source: "package.json"
        )
    }

    /// The package manager is told apart by its lockfile, so the suggested command is the
    /// one the project actually uses.
    private func runCommand(for script: String, folder: String, fileManager: FileManager) -> String {
        func has(_ file: String) -> Bool {
            fileManager.fileExists(atPath: (folder as NSString).appendingPathComponent(file))
        }

        if has("pnpm-lock.yaml") { return "pnpm \(script)" }
        if has("yarn.lock") { return "yarn \(script)" }
        if has("bun.lockb") || has("bun.lock") { return "bun run \(script)" }
        return script == "start" ? "npm start" : "npm run \(script)"
    }

    /// `--port 4000`, `--port=4000` or `-p 4000` in the script overrides the default.
    static func explicitPort(in script: String) -> Int? {
        let tokens = script.split(whereSeparator: \.isWhitespace).map(String.init)
        for (index, token) in tokens.enumerated() {
            if token.hasPrefix("--port=") {
                return Int(token.dropFirst("--port=".count))
            }
            if token == "--port" || token == "-p", index + 1 < tokens.count {
                return Int(tokens[index + 1])
            }
        }
        return nil
    }
}
