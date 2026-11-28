import Foundation

/// One rule for recognizing a framework. Rules are data, not code branches, so adding a
/// framework is a row in the table below rather than a change to the matching logic.
struct FrameworkSignature: Sendable, Hashable {
    let framework: DetectedFramework
    /// Matched against the executable file name, case insensitively.
    let executableNames: Set<String>
    /// Matched as substrings of the full command line, case insensitively.
    /// When this is non-empty, at least one token must match or the rule does not apply.
    let argumentTokens: [String]
    /// Ports the framework uses by default. A port alone never identifies anything.
    let defaultPorts: Set<Int>

    init(
        _ framework: DetectedFramework,
        executableNames: Set<String> = [],
        argumentTokens: [String] = [],
        defaultPorts: Set<Int> = []
    ) {
        self.framework = framework
        self.executableNames = executableNames
        self.argumentTokens = argumentTokens
        self.defaultPorts = defaultPorts
    }
}

extension FrameworkSignature {
    /// Ordered loosely from most specific to least. Scoring, not order, picks the winner.
    static let builtIn: [FrameworkSignature] = [
        FrameworkSignature(
            .vite,
            argumentTokens: ["vite"],
            defaultPorts: [5173, 4173]
        ),
        FrameworkSignature(
            .nextjs,
            argumentTokens: ["next-server", "next dev", "next start", "/next/dist"],
            defaultPorts: [3000]
        ),
        FrameworkSignature(
            .react,
            argumentTokens: ["react-scripts", "react-native"],
            defaultPorts: [3000, 8081]
        ),
        FrameworkSignature(
            .angular,
            argumentTokens: ["ng serve", "@angular/cli", "angular-cli"],
            defaultPorts: [4200]
        ),
        FrameworkSignature(
            .vue,
            argumentTokens: ["vue-cli-service", "nuxt"],
            defaultPorts: [8080, 3000]
        ),
        FrameworkSignature(
            .fastapi,
            executableNames: ["uvicorn", "hypercorn"],
            argumentTokens: ["uvicorn", "fastapi", "hypercorn"],
            defaultPorts: [8000]
        ),
        FrameworkSignature(
            .django,
            argumentTokens: ["manage.py runserver", "django", "asgi:application"],
            defaultPorts: [8000]
        ),
        FrameworkSignature(
            .flask,
            executableNames: ["flask"],
            argumentTokens: ["flask run", "flask_app", "werkzeug", "flask"],
            defaultPorts: [5000]
        ),
        FrameworkSignature(
            .springBoot,
            executableNames: ["java"],
            argumentTokens: ["spring-boot", "springframework", "springapplication", "bootrun"],
            defaultPorts: [8080]
        ),
        FrameworkSignature(
            .express,
            argumentTokens: ["express"],
            defaultPorts: [3000]
        ),
        FrameworkSignature(
            .docker,
            executableNames: ["com.docker.backend", "docker-proxy", "vpnkit-bridge", "colima"],
            defaultPorts: []
        ),
        FrameworkSignature(
            .postgres,
            executableNames: ["postgres", "postmaster", "pg_ctl"],
            defaultPorts: [5432]
        ),
        FrameworkSignature(
            .mysql,
            executableNames: ["mysqld", "mariadbd"],
            defaultPorts: [3306]
        ),
        FrameworkSignature(
            .redis,
            executableNames: ["redis-server"],
            defaultPorts: [6379]
        ),
        FrameworkSignature(
            .node,
            executableNames: ["node", "bun", "deno", "nodemon", "ts-node"],
            defaultPorts: []
        ),
    ]
}
