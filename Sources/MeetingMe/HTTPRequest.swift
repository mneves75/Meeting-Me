import Foundation

/// The strict subset of HTTP/1.1 the companion accepts. Anything ambiguous is an error, never a guess.
struct HTTPRequest {
    enum Parse {
        case incomplete
        case complete(HTTPRequest)
        case error(status: Int, reason: String)
    }
    static let maxHeaderBytes = 8192
    static let maxBodyBytes = 65536
    private static let singleHeaders: Set = [
        "content-length", "transfer-encoding", "host", "origin", "authorization", "cookie",
    ]

    let method: String
    let path: String
    let headers: [String: String]
    let body: Data

    static func parse(_ data: Data) -> Parse {
        let end = data.range(of: Data("\r\n\r\n".utf8))
        guard (end?.lowerBound ?? data.count) <= maxHeaderBytes else {
            return .error(status: 431, reason: "headers_too_large")
        }
        guard let end else { return .incomplete }
        guard let head = String(data: data[..<end.lowerBound], encoding: .utf8) else {
            return .error(status: 400, reason: "invalid_encoding")
        }
        let lines = head.components(separatedBy: "\r\n")
        let requestLine = lines[0].split(separator: " ", maxSplits: 2)
        guard requestLine.count >= 2 else { return .error(status: 400, reason: "bad_request_line") }

        var headers = [String: String]()
        for line in lines.dropFirst() {
            let name = line.prefix { $0 != ":" }
            guard name.endIndex < line.endIndex, !name.isEmpty, !name.contains(where: \.isWhitespace) else {
                return .error(status: 400, reason: "bad_header")
            }
            let key = name.lowercased()
            guard headers[key] == nil || !singleHeaders.contains(key) else {
                return .error(status: 400, reason: "duplicate_header")
            }
            headers[key] = line[name.endIndex...].dropFirst().trimmingCharacters(in: .whitespaces)
        }
        guard headers["transfer-encoding", default: ""].isEmpty else {
            return .error(status: 501, reason: "transfer_encoding_not_supported")
        }
        let digits = headers["content-length"] ?? "0"
        guard digits.utf8.allSatisfy((48...57).contains), let length = Int(digits) else {
            return .error(status: 400, reason: "invalid_content_length")
        }
        guard length <= maxBodyBytes else { return .error(status: 413, reason: "payload_too_large") }
        guard data.count - end.upperBound >= length else { return .incomplete }
        return .complete(
            HTTPRequest(
                method: requestLine[0].uppercased(), path: String(requestLine[1].prefix { $0 != "?" }),
                headers: headers, body: Data(data[end.upperBound..<(end.upperBound + length)])))
    }

    func json<T: Decodable>(_ type: T.Type) -> T? { try? JSONDecoder().decode(type, from: body) }

    var acceptsGzip: Bool { Self.acceptsGzip(headers["accept-encoding"]) }

    static func acceptsGzip(_ header: String?) -> Bool {
        (header ?? "").lowercased().split(separator: ",").contains { token in
            let parts = token.split(separator: ";").map { $0.trimmingCharacters(in: .whitespaces) }
            guard parts.first == "gzip" || parts.first == "x-gzip" else { return false }
            guard let quality = parts.dropFirst().first(where: { $0.hasPrefix("q=") }) else { return true }
            return (Double(quality.dropFirst(2)) ?? 1) > 0
        }
    }

    static func matchesETag(_ header: String?, current: String) -> Bool {
        (header ?? "").split(separator: ",").contains { token in
            let tag = token.trimmingCharacters(in: .whitespaces)
            return tag == "*" || tag == current || tag == "W/" + current
        }
    }

    /// Browsers send `Origin` with every POST. Anything but this server's own origin is a cross-site request.
    var hasAllowedOrigin: Bool {
        guard let origin = headers["origin"], !origin.isEmpty else { return true }
        guard let url = URL(string: origin), url.scheme?.lowercased() == "http", let host = url.host?.lowercased() else {
            return false
        }
        let own = headers["host", default: ""].lowercased().split(separator: ":", maxSplits: 1)
        guard let ownHost = own.first else { return false }
        return host == ownHost && (url.port ?? 80) == (own.count == 2 ? Int(own[1]) : 80)
    }

    var hostName: String {
        let host = headers["host", default: ""].lowercased()
        if host.hasPrefix("[") { return String(host.dropFirst().prefix { $0 != "]" }) }
        return String(host.prefix { $0 != ":" })
    }

    /// The bearer token and the session cookie, whichever were sent.
    func credentials(cookie name: String) -> [String] {
        var found = [String]()
        if let value = headers["authorization"], value.lowercased().hasPrefix("bearer ") {
            found.append(value.dropFirst(7).trimmingCharacters(in: .whitespaces))
        }
        for pair in headers["cookie", default: ""].split(separator: ";") {
            let parts = pair.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            if parts.count == 2, parts[0] == name { found.append(parts[1]) }
        }
        return found
    }
}
