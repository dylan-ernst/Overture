import Darwin
import Foundation
import Network

/// Probes over the loopback interface only: a GET to a local URL, or a TCP connection to
/// `localhost`. Both are bounded by a short timeout, so a hung server costs one slow check
/// rather than a stuck loop.
struct HealthProber: HealthProbing {
    private let timeout: Duration

    init(timeout: Duration = .seconds(2)) {
        self.timeout = timeout
    }

    func probe(_ check: HealthCheck) async -> HealthStatus {
        switch check {
        case .http(let url): await request(url)
        case .tcp(let port): await connect(to: port)
        }
    }

    // MARK: HTTP

    /// Any 2xx or 3xx answer is healthy. Redirects are not followed, since the target could
    /// be off the machine; a redirect is already proof the server is answering.
    private func request(_ url: URL) async -> HealthStatus {
        // Re-checked here as well as in the editor, so nothing but a loopback URL is ever sent.
        guard case .success = HealthCheck.parseURL(url.absoluteString) else {
            return .unhealthy("\(url.absoluteString) is not on this machine, so it was not checked.")
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalAndRemoteCacheData)
        request.timeoutInterval = timeout.timeInterval
        let session = URLSession(configuration: Self.configuration(timeout: timeout))
        defer { session.finishTasksAndInvalidate() }

        let started = ContinuousClock.now
        do {
            let (_, response) = try await session.data(for: request, delegate: NoRedirects())
            guard let http = response as? HTTPURLResponse else {
                return .unhealthy("The answer was not HTTP.")
            }
            let elapsed = Self.milliseconds(since: started)
            guard (200..<400).contains(http.statusCode) else {
                return .unhealthy("HTTP \(http.statusCode)")
            }
            return .healthy("HTTP \(http.statusCode) in \(elapsed) ms")
        } catch {
            return .unhealthy(error.localizedDescription)
        }
    }

    /// No cookies, cache or stored credentials: a probe must not change or read anything.
    private static func configuration(timeout: Duration) -> URLSessionConfiguration {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout.timeInterval
        configuration.timeoutIntervalForResource = timeout.timeInterval
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.waitsForConnectivity = false
        return configuration
    }

    // MARK: TCP

    /// `localhost` rather than `127.0.0.1`, because a dev server bound to `localhost` may be
    /// listening on `::1` only; the connection tries both.
    private func connect(to port: Int) async -> HealthStatus {
        guard let endpointPort = NWEndpoint.Port(rawValue: UInt16(clamping: port)), (1...65535).contains(port) else {
            return .unhealthy("Port \(port) is not a valid port.")
        }

        let connection = NWConnection(host: "localhost", port: endpointPort, using: .tcp)
        let queue = DispatchQueue(label: "dev.dylanernst.Overture.health")
        let started = ContinuousClock.now
        let seconds = timeout.timeInterval

        let failure: String? = await withCheckedContinuation { continuation in
            let once = ResumeOnce(continuation)
            connection.stateUpdateHandler = { state in
                switch state {
                case .ready:
                    once.resume(nil)
                case .failed(let error), .waiting(let error):
                    // A refused connection lands in `waiting`, retrying forever, so it is a failure too.
                    once.resume(Self.describe(error))
                default:
                    break
                }
            }
            connection.start(queue: queue)
            queue.asyncAfter(deadline: .now() + seconds) {
                once.resume("No answer on port \(port) within \(Int(seconds)) seconds.")
            }
        }
        connection.cancel()

        if let failure { return .unhealthy(failure) }
        return .healthy("Port \(port) accepted a connection in \(Self.milliseconds(since: started)) ms")
    }

    private static func describe(_ error: NWError) -> String {
        if case .posix(let code) = error {
            return String(cString: strerror(code.rawValue))
        }
        return error.localizedDescription
    }

    private static func milliseconds(since start: ContinuousClock.Instant) -> Int {
        let elapsed = ContinuousClock.now - start
        return Int(elapsed.components.seconds * 1000 + elapsed.components.attoseconds / 1_000_000_000_000_000)
    }
}

/// Refuses every redirect, so the 3xx answer itself comes back.
private final class NoRedirects: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest
    ) async -> URLRequest? {
        nil
    }
}

/// A continuation the state handler and the timeout both race to resume. Only the first wins.
private final class ResumeOnce: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<String?, Never>?

    init(_ continuation: CheckedContinuation<String?, Never>) {
        self.continuation = continuation
    }

    func resume(_ value: String?) {
        lock.lock()
        let pending = continuation
        continuation = nil
        lock.unlock()
        pending?.resume(returning: value)
    }
}

private extension Duration {
    var timeInterval: TimeInterval {
        Double(components.seconds) + Double(components.attoseconds) / 1e18
    }
}
