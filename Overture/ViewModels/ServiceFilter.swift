import Foundation

enum ServiceSortOption: String, CaseIterable, Identifiable, Sendable {
    case port
    case name
    case cpu
    case memory
    case uptime

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .port: "Port"
        case .name: "Service"
        case .cpu: "CPU"
        case .memory: "Memory"
        case .uptime: "Uptime"
        }
    }
}

/// Pure filtering and sorting, kept out of the view models so it can be tested directly.
enum ServiceFilter {
    /// Background agents that listen on a high port and are never a developer's concern.
    /// Most of these live in an app bundle and are caught by that rule anyway; these are the
    /// ones that ship as bare executables.
    static let backgroundProcessNames: Set<String> = [
        "rapportd", "sharingd", "AirPlayXPCHelper", "remoted", "identityservicesd",
        "OneDrive", "OneDrive Sync Service", "Dropbox", "DropboxMacUpdate",
        "Google Drive", "FileProvider", "steam_osx", "Spotify", "Creative Cloud",
        "AdobeIPCBroker", "CCXProcess", "node-webkit-helper",
    ]

    /// Where developer tooling actually installs itself. Anything here is the user's own
    /// toolchain, so it is shown even when it is not a framework Overture recognizes.
    static let developerPathFragments: [String] = [
        "/opt/homebrew/", "/usr/local/bin/", "/usr/local/opt/", "/opt/local/",
        "/.nvm/", "/.volta/", "/.asdf/", "/.rbenv/", "/.pyenv/", "/.cargo/", "/.local/bin/",
        "/go/bin/", "/.bun/", "/.deno/", "/node_modules/", "/.venv/", "/venv/",
    ]

    /// A GUI application is not something you manage from a developer tool. OneDrive,
    /// Control Center, Chrome and the rest all listen on high ports and none of them is
    /// ever the thing a developer came here to find.
    static func isInsideAppBundle(_ path: String) -> Bool {
        path.contains(".app/Contents/")
    }

    /// Decides whether a listening port is part of the user's development work.
    ///
    /// The order matters: a recognized framework always wins, then a resolved project, then
    /// the user's own toolchain, so a service whose binary lives inside a bundle path still
    /// shows when there is other evidence that it is development work.
    static func isDeveloperService(_ service: DevService, currentUser: String) -> Bool {
        if service.framework != nil { return true }

        // Ports below 1024 need root to bind, so nothing a developer starts lands there.
        guard service.port >= 1024 else { return false }

        // Without process details there is nothing to judge, and the unreadable ones are
        // almost always owned by macOS or another user.
        guard let process = service.process else { return false }
        guard process.user == currentUser else { return false }

        let path = process.executablePath
        if CriticalProcessGuard.protectedPathPrefixes.contains(where: { path.hasPrefix($0) }) {
            return false
        }
        if backgroundProcessNames.contains(process.name) { return false }

        // A server running inside one of the user's own projects is development work no
        // matter where its binary lives, and this is a stronger signal than the executable
        // path. It is what rescues the system python3, whose real executable is
        // `/Library/Developer/CommandLineTools/.../Python.app/Contents/MacOS/Python`:
        // the app bundle rule below would otherwise hide every `python -m http.server`,
        // Flask and Django server started with it.
        if service.project != nil { return true }

        if developerPathFragments.contains(where: { path.contains($0) }) { return true }
        if isInsideAppBundle(path) { return false }

        return true
    }

    static func matches(_ service: DevService, query: String) -> Bool {
        let trimmed = query.trimmingCharacters(in: .whitespaces).lowercased()
        guard !trimmed.isEmpty else { return true }
        return service.searchHaystack.contains(trimmed)
    }

    /// Searches and sorts a list that has already been narrowed to what should be visible.
    static func apply(
        to services: [DevService],
        query: String,
        sort: ServiceSortOption = .port,
        ascending: Bool = true
    ) -> [DevService] {
        let filtered = services.filter { matches($0, query: query) }

        let sorted = filtered.sorted { lhs, rhs in
            switch sort {
            case .port: lhs.port < rhs.port
            case .name: lhs.displayName.localizedCaseInsensitiveCompare(rhs.displayName) == .orderedAscending
            case .cpu: lhs.cpuPercent < rhs.cpuPercent
            case .memory: lhs.residentMemoryBytes < rhs.residentMemoryBytes
            case .uptime: lhs.uptime < rhs.uptime
            }
        }

        return ascending ? sorted : sorted.reversed()
    }
}
