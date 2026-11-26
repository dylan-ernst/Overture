import Foundation

/// Parses `lsof -F` field output.
///
/// Field output is a stream of one-letter-tagged lines rather than columns, so it survives
/// long process names and odd spacing that would break a column split. A `p` line opens a
/// process block, `c` and `L` describe it, and every `n` line that follows is one socket.
enum LsofFieldParser {
    static func parse(_ output: String) -> [ListeningPort] {
        var ports: [ListeningPort] = []
        var pid: Int32?
        var command = ""
        var networkProtocol: NetworkProtocolKind = .tcp

        for line in output.split(separator: "\n", omittingEmptySubsequences: true) {
            guard let tag = line.first else { continue }
            let value = String(line.dropFirst())

            switch tag {
            case "p":
                pid = Int32(value)
                command = ""
                networkProtocol = .tcp
            case "c":
                command = value
            case "P":
                networkProtocol = NetworkProtocolKind(rawValue: value.uppercased()) ?? .tcp
            case "n":
                guard let pid, let endpoint = parseEndpoint(value) else { continue }
                ports.append(
                    ListeningPort(
                        port: endpoint.port,
                        address: endpoint.address,
                        networkProtocol: networkProtocol,
                        pid: pid,
                        processName: command
                    )
                )
            default:
                continue
            }
        }

        return ports
    }

    /// Splits "127.0.0.1:5173", "*:8080" and "[::1]:3000" into address and port.
    static func parseEndpoint(_ raw: String) -> (address: String, port: Int)? {
        // A connected socket looks like "a:1->b:2". Listening sockets never do, so skip it.
        guard !raw.contains("->") else { return nil }
        guard let separator = raw.lastIndex(of: ":") else { return nil }

        let addressPart = String(raw[raw.startIndex..<separator])
        let portPart = String(raw[raw.index(after: separator)...])

        guard let port = Int(portPart), (1...65535).contains(port) else { return nil }

        var address = addressPart
        if address.hasPrefix("["), address.hasSuffix("]") {
            address = String(address.dropFirst().dropLast())
        }
        return (address.isEmpty ? "*" : address, port)
    }
}
