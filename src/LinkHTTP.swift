import Foundation

// Shared by the local server and regression tests.
enum LinkHTTP {
    struct Request { let method: String; let path: String; let headers: [String: String]; let body: [String: Any] }

    static func parse(_ d: Data) -> Request? {
        guard let end = d.range(of: Data("\r\n\r\n".utf8)), let head = String(data: d[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard end.lowerBound <= 16_384, first.count == 3, ["GET", "POST"].contains(String(first[0])), first[1].first == "/", first[2] == "HTTP/1.1" || first[2] == "HTTP/1.0" else { return nil }
        var h: [String: String] = [:]
        for l in lines.dropFirst() {
            guard let i = l.firstIndex(of: ":"), i != l.startIndex else { return nil }
            let key = l[..<i].lowercased()
            guard h[key] == nil, !key.contains(where: { $0.isWhitespace }) else { return nil }
            h[key] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces)
        }
        guard h["transfer-encoding"] == nil, let len = Int(h["content-length"] ?? "0") else { return nil }
        let bodyData = d[end.upperBound...]
        guard len >= 0, len <= 65_536, bodyData.count >= len else { return nil }
        var body: [String: Any] = [:]
        if len > 0 {
            guard let parsed = (try? JSONSerialization.jsonObject(with: Data(bodyData.prefix(len)))) as? [String: Any] else { return nil }
            body = parsed
        }
        return Request(method: String(first[0]), path: String(first[1].split(separator: "?", omittingEmptySubsequences: false)[0]), headers: h, body: body)
    }

}
