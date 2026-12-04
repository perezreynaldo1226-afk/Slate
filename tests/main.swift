import Foundation

for count in 0...4 {
    for selected in -1...4 {
        for limit in 0...5 {
            let actual = PlaybackPolicy.allowed(count: count, selected: selected, limit: limit)
            if count == 0 || selected < 0 || selected >= count || limit == 0 {
                precondition(actual.isEmpty)
            } else {
                precondition(actual.count == min(count, limit))
                precondition(actual.contains(selected))
                precondition(actual.allSatisfy { (0..<count).contains($0) })
            }
        }
    }
}
print("Playback allocation: 180 cases passed")

func request(_ head: String, _ body: String = "") -> LinkHTTP.Request? {
    LinkHTTP.parse(Data((head + "\r\n\r\n" + body).utf8))
}
precondition(request("GET /hello HTTP/1.1")?.path == "/hello")
precondition(request("GET /now?x=1 HTTP/1.1")?.path == "/now")
precondition(request("POST /pair HTTP/1.1\r\nContent-Length: 2", "{}") != nil)
for invalid in [
    "PUT /hello HTTP/1.1",
    "GET /hello HTTP/2",
    "GET hello HTTP/1.1",
    "POST /pair HTTP/1.1\r\nContent-Length: -1",
    "POST /pair HTTP/1.1\r\nContent-Length: abc",
    "POST /pair HTTP/1.1\r\nContent-Length: 65537",
    "POST /pair HTTP/1.1\r\nContent-Length: 2\r\ncontent-length: 2",
    "POST /pair HTTP/1.1\r\nTransfer-Encoding: chunked",
    "GET /hello HTTP/1.1\r\nMalformed",
    "GET /hello HTTP/1.1\r\nX-Test: " + String(repeating: "a", count: 16384)
] { precondition(request(invalid) == nil) }
precondition(request("POST /pair HTTP/1.1\r\nContent-Length: 2", "xx") == nil)
precondition(request("POST /pair HTTP/1.1\r\nContent-Length: 2", "{") == nil)
print("HTTP parser: 15 cases passed")
