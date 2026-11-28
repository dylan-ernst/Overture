import Foundation

protocol FrameworkDetecting: Sendable {
    func detect(process: SystemProcess?, port: ListeningPort) -> DetectedFramework?
}

/// Scores every signature against one process and returns the best match, or nothing.
///
/// Returning nothing is a real answer: the interface then shows the process name, which is
/// always honest, rather than guessing a framework from a port number alone.
struct FrameworkDetector: FrameworkDetecting {
    private let signatures: [FrameworkSignature]

    init(signatures: [FrameworkSignature] = FrameworkSignature.builtIn) {
        self.signatures = signatures
    }

    private enum Score {
        static let executable = 2
        static let argument = 3
        static let port = 1
        /// A port match on its own is never enough.
        static let minimum = 2
    }

    func detect(process: SystemProcess?, port: ListeningPort) -> DetectedFramework? {
        let executableName = (process?.name ?? port.processName).lowercased()
        let commandLine = (process?.commandLine ?? "").lowercased()

        var best: (framework: DetectedFramework, score: Int)?

        for signature in signatures {
            guard let score = score(signature, executableName: executableName, commandLine: commandLine, port: port.port) else {
                continue
            }
            if score > (best?.score ?? 0) {
                best = (signature.framework, score)
            }
        }

        guard let best, best.score >= Score.minimum else { return nil }
        return best.framework
    }

    private func score(
        _ signature: FrameworkSignature,
        executableName: String,
        commandLine: String,
        port: Int
    ) -> Int? {
        let argumentMatched = signature.argumentTokens.contains { token in
            commandLine.contains(token.lowercased())
        }

        // A rule written around arguments does not apply when none of them appear.
        if !signature.argumentTokens.isEmpty && !argumentMatched {
            return nil
        }

        var total = 0
        if signature.executableNames.contains(executableName) { total += Score.executable }
        if argumentMatched { total += Score.argument }
        if signature.defaultPorts.contains(port) { total += Score.port }

        return total
    }
}
