import Foundation

/// How Overture asks a running workspace service whether it is actually working, beyond
/// its process being alive.
///
/// A URL, when the service has one, is the stronger check: the server answered a request.
/// Otherwise a TCP connection to its expected port proves something accepts connections.
/// A service with neither has no health check.
enum HealthCheck: Equatable, Sendable {
    case http(URL)
    case tcp(port: Int)

    /// Why typed health check text cannot be used.
    enum URLProblem: Error, Equatable {
        case notAURL
        /// Probes never leave the machine, so only loopback hosts are accepted.
        case notLocal
    }

    /// A saved URL that no longer parses falls back to the port rather than leaving the
    /// service unchecked. The editor refuses such a URL, so this is only a safety net.
    init?(urlText: String?, port: Int?) {
        if let urlText, case .success(let url) = Self.parseURL(urlText) {
            self = .http(url)
        } else if let port {
            self = .tcp(port: port)
        } else {
            return nil
        }
    }

    init?(service: WorkspaceService) {
        self.init(urlText: service.healthCheckURL, port: service.expectedPort)
    }

    var summary: String {
        switch self {
        case .http(let url): url.absoluteString
        case .tcp(let port): "port \(port)"
        }
    }

    /// An http or https URL on this machine: `localhost`, a `.localhost` name, `127.x.x.x` or `::1`.
    static func parseURL(_ text: String) -> Result<URL, URLProblem> {
        let trimmed = text.trimmingCharacters(in: .whitespaces)
        guard let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https",
              let host = url.host, !host.isEmpty
        else { return .failure(.notAURL) }
        return isLoopback(host) ? .success(url) : .failure(.notLocal)
    }

    static func isLoopback(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        if host == "localhost" || host.hasSuffix(".localhost") || host == "::1" { return true }
        let octets = host.split(separator: ".", omittingEmptySubsequences: false)
        return octets.count == 4
            && octets.first == "127"
            && octets.allSatisfy { UInt8($0) != nil }
    }
}

/// What the last health check of a service found.
enum HealthStatus: Equatable, Sendable {
    /// With what answered, for example "HTTP 200 in 12 ms".
    case healthy(String)
    /// With why, for example "HTTP 503" or "Connection refused".
    case unhealthy(String)

    var isHealthy: Bool {
        if case .healthy = self { true } else { false }
    }

    var detail: String {
        switch self {
        case .healthy(let detail), .unhealthy(let detail): detail
        }
    }
}
