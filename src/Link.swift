import AppKit
import Network

/// Lets Slate on an iPhone (and later the Onn) find this Mac on the home Wi-Fi and talk to it.
/// Plain HTTP + JSON on port 8790, advertised over Bonjour as _slate._tcp. Anything beyond /hello needs a token
/// the phone gets by typing the 4-digit code this Mac shows. HTTP is not encrypted; use only on trusted networks.
///
///   GET  /hello                   {app, kind, v, open}
///   POST /pair      {}            shows a code on this Mac for 2 minutes
///   POST /pair      {code}        → {token}
///   GET  /setup                   {playlist, epg, devig}            (token)
///   GET  /now                     {open, focus, playing:[{name,url}]} (token)
///   POST /play      {url, name}   plays it on the big tile          (token)
///   POST /remote    {cmd, n?}     next | prev | focus | mute | pause | close (token)
enum Link {
    static let port: NWEndpoint.Port = 8790
    private static var listener: NWListener?
    private static weak var root: Root?
    private static var tokens: Set<String> = {
        if let saved = Secrets.get("link_tokens") {
            UserDefaults.standard.removeObject(forKey: "link_tokens")
            guard let data = saved.data(using: .utf8), let values = try? JSONDecoder().decode([String].self, from: data) else { return [] }
            return Set(values)
        }
        let legacy = Set(UserDefaults.standard.stringArray(forKey: "link_tokens") ?? [])
        if persistTokens(legacy) { UserDefaults.standard.removeObject(forKey: "link_tokens") }
        return legacy
    }()
    private static func persistTokens(_ values: Set<String>) -> Bool {
        guard let data = try? JSONEncoder().encode(Array(values)), let value = String(data: data, encoding: .utf8) else { return false }
        guard Secrets.set("link_tokens", value) else { return false }
        UserDefaults.standard.removeObject(forKey: "link_tokens")
        return true
    }
    static func revokeAll() -> Bool {
        guard persistTokens([]) else { return false }
        tokens.removeAll(); code = nil
        UserDefaults.standard.removeObject(forKey: "link_tokens")
        return true
    }
    private static var connections: [ObjectIdentifier: NWConnection] = [:]
    private static var pairingFailures = 0
    private static var pairingLockedUntil = Date.distantPast
    private static var code: (value: String, until: Date)?

    static func start(_ r: Root) {
        root = r
        let p = NWParameters.tcp
        p.allowLocalEndpointReuse = true
        guard let l = try? NWListener(using: p, on: port) else { NSLog("SlateLink: no listener"); return }
        l.service = NWListener.Service(name: "Slate", type: "_slate._tcp")
        l.newConnectionHandler = { c in
            guard connections.count < 16 else { c.cancel(); return }
            let id = ObjectIdentifier(c)
            connections[id] = c
            c.stateUpdateHandler = { state in
                switch state {
                case .cancelled: connections.removeValue(forKey: id)
                case .failed: connections.removeValue(forKey: id); c.cancel()
                default: break
                }
            }
            c.start(queue: .main)
            DispatchQueue.main.asyncAfter(deadline: .now() + 10) { c.cancel(); connections.removeValue(forKey: id) }
            read(c, Data())
        }
        l.stateUpdateHandler = { s in NSLog("SlateLink listener \(s)"); if case .failed = s { l.cancel(); DispatchQueue.main.asyncAfter(deadline: .now() + 5) { start(r) } } }
        l.start(queue: .main)
        listener = l
    }

    // MARK: tiny HTTP

    private static func read(_ c: NWConnection, _ buf: Data) {
        c.receive(minimumIncompleteLength: 1, maximumLength: 65536) { data, _, done, err in
            var buf = buf
            if let data { buf.append(data) }
            if let req = parse(buf) { respond(c, handle(req)); return }
            if done || err != nil || buf.count > 81_920 { c.cancel(); return }
            read(c, buf)
        }
    }

    struct Request { let method: String; let path: String; let headers: [String: String]; let body: [String: Any] }

    private static func parse(_ d: Data) -> Request? {
        guard let end = d.range(of: Data("\r\n\r\n".utf8)), let head = String(data: d[..<end.lowerBound], encoding: .utf8) else { return nil }
        let lines = head.components(separatedBy: "\r\n")
        let first = lines[0].split(separator: " ")
        guard end.lowerBound <= 16_384, first.count == 3, ["GET", "POST"].contains(String(first[0])), first[1].first == "/", first[2] == "HTTP/1.1" || first[2] == "HTTP/1.0" else { return nil }
        var h: [String: String] = [:]
        for l in lines.dropFirst() { if let i = l.firstIndex(of: ":") { h[l[..<i].lowercased()] = l[l.index(after: i)...].trimmingCharacters(in: .whitespaces) } }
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

    private static func respond(_ c: NWConnection, _ r: (Int, [String: Any])) {
        let body = (try? JSONSerialization.data(withJSONObject: r.1)) ?? Data("{}".utf8)
        let status = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 429: "Too Many Requests", 500: "Internal Server Error"][r.0] ?? "OK"
        var out = Data("HTTP/1.1 \(r.0) \(status)\r\nContent-Type: application/json\r\nCache-Control: no-store\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8)
        out.append(body)
        c.send(content: out, completion: .contentProcessed { _ in c.cancel() })
    }

    // MARK: routes

    private static func handle(_ r: Request) -> (Int, [String: Any]) {
        guard let root else { return (404, [:]) }
        let player = root.player
        let open = !player.isHidden
        if r.method == "GET" && r.path == "/hello" { return (200, ["app": "slate", "kind": "mac", "v": 1, "open": open]) }
        if r.method == "POST" && r.path == "/pair" { return pair(r.body["code"] as? String) }
        guard let t = r.headers["x-slate-token"], tokens.contains(t) else { return (401, ["error": "pair first"]) }

        switch (r.method, r.path) {
        case ("POST", "/unlink"):
            var next = tokens; next.remove(t)
            guard persistTokens(next) else { return (500, ["error": "storage unavailable"]) }
            tokens = next
            return (200, ["ok": true])
        case ("GET", "/setup"):
            return (200, ["playlist": Playlist.link ?? "", "epg": Secrets.get("epg_url") ?? "", "devig": DeVig.code])
        case ("GET", "/now"):
            let list = open ? player.channels.map { ["name": $0.name, "url": $0.url] } : []
            return (200, ["open": open, "focus": player.focus, "playing": list, "connections": Pool.open, "connectionLimit": Pool.limit])
        case ("POST", "/play"):
            guard let url = r.body["url"] as? String, let parsed = URL(string: url), let scheme = parsed.scheme?.lowercased(), ["http", "https"].contains(scheme), parsed.host != nil else { return (400, [:]) }
            let c = Playlist.channels.first { $0.url == url }
                ?? Channel(name: r.body["name"] as? String ?? "From iPhone", group: "", url: url, logo: nil, tvgId: nil, index: Int.max)
            if open { player.playInFocused(c) } else { root.watchAlone(c, zap: Playlist.channels) }
            player.show("From iPhone · \(c.name)")
            return (200, ["ok": true])
        case ("POST", "/remote"):
            let cmd = r.body["cmd"] as? String ?? ""
            switch cmd {
            case "next": player.setFocus(player.focus + 1)
            case "prev": player.setFocus(player.focus - 1)
            case "focus": if let n = r.body["n"] as? Int { player.setFocus(n) }
            case "mute": player.toggleMute()
            case "pause": player.togglePause()
            case "close": root.closePlayer()
            case "handoff": root.closePlayer(); MiniPlayer.shared.stop(); Pool.drain()
            default: return (400, [:])
            }
            return (200, ["ok": true, "open": !player.isHidden, "focus": player.focus])
        default:
            return (404, [:])
        }
    }

    private static func pair(_ typed: String?) -> (Int, [String: Any]) {
        guard Date() >= pairingLockedUntil else { return (429, ["error": "pairing temporarily locked"]) }
        guard let typed else {
            if let existing = code, existing.until > Date() { return (200, ["ok": true]) }
            pairingFailures = 0
            let v = String(format: "%04d", Int.random(in: 0...9999))
            code = (v, Date().addingTimeInterval(120))
            let msg = "iPhone pairing code: \(v)"
            if let root {
                if !root.player.isHidden { root.player.show(msg, secs: 30) }
                else { root.sheet.open("Link your iPhone", "Type \(v) on your iPhone · good for 2 minutes", [.init(title: "Done") { root.sheet.close() }]) }
            }
            NSSound(named: "Glass")?.play()
            return (200, ["ok": true])
        }
        guard let c = code, c.until > Date() else { return (401, ["error": "expired code"]) }
        guard c.value == typed else {
            pairingFailures += 1
            if pairingFailures >= 5 { code = nil; pairingLockedUntil = Date().addingTimeInterval(120) }
            return (401, ["error": "wrong code"])
        }
        pairingFailures = 0
        code = nil
        let t = UUID().uuidString
        var next = tokens; next.insert(t)
        guard persistTokens(next) else { return (500, ["error": "storage unavailable"]) }
        tokens = next
        if root?.sheet.isHidden == false { root?.sheet.close() }
        root?.toast("iPhone linked")
        return (200, ["token": t])
    }
}
