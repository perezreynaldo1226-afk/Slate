import Foundation

final class Channel: Equatable, Hashable {
    /// Stand-in for a saved slot until the playlist loads (matched by URL).
    static func placeholder(url: String) -> Channel? { url.isEmpty ? nil : Channel(name: "Loading…", group: "", url: url, logo: nil, tvgId: nil, index: Int.max) }
    let name, group, url: String
    let logo, tvgId: String?
    let index: Int
    init(name: String, group: String, url: String, logo: String?, tvgId: String?, index: Int) {
        self.name = name; self.group = group; self.url = url; self.logo = logo; self.tvgId = tvgId; self.index = index
    }
    static func == (a: Channel, b: Channel) -> Bool { a.url == b.url }
    func hash(into h: inout Hasher) { h.combine(url) }
    var guideId: String? { tvgId?.lowercased() }
}

/// M3U playlist. The link and the cached file stay on this Mac; links are never printed.
enum Playlist {
    static var channels: [Channel] = []
    static var groups: [(name: String, channels: [Channel])] = []
    static var epgUrl: String?
    static let ua = "Mozilla/5.0 (Macintosh) Slate/1.0"

    static let dir: URL = {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let d = base.appendingPathComponent("Slate", isDirectory: true)
        // one-time move from the folder's name before Slate, so saved links and caches carry over
        let old = base.appendingPathComponent("DeVigTV", isDirectory: true)
        if FileManager.default.fileExists(atPath: old.path), !FileManager.default.fileExists(atPath: d.path) { try? FileManager.default.moveItem(at: old, to: d) }
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static var cacheFile: URL { dir.appendingPathComponent("playlist.m3u") }

    static var link: String? {
        get { Secrets.get("playlist_url") }
        set { Secrets.set("playlist_url", newValue) }
    }
    /// Guide link typed by hand; otherwise the playlist's own url-tvg.
    static var guideLink: String? {
        get { Secrets.get("epg_url") ?? epgUrl }
    }

    static func parse(_ text: String) -> (list: [Channel], epg: String?) {
        var out: [Channel] = []
        var seen = Set<String>()
        var epg: String?
        var a: [String: String] = [:]
        var name = "", extGroup = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("\u{FEFF}") { line.removeFirst() }
            if line.isEmpty { continue }
            if line.hasPrefix("#EXTM3U") {
                let h = attributes(line)
                if let e = h["url-tvg"] ?? h["x-tvg-url"] ?? h["tvg-url"], !e.isEmpty {
                    epg = e.split(separator: ",").first.map { $0.trimmingCharacters(in: .whitespaces) }
                }
            } else if line.hasPrefix("#EXTINF") {
                a = attributes(line); name = titleOf(line); extGroup = ""
            } else if line.hasPrefix("#EXTGRP:") {
                extGroup = String(line.dropFirst(8)).trimmingCharacters(in: .whitespaces)
            } else if !line.hasPrefix("#") {
                var url = line
                if let bar = url.firstIndex(of: "|") { url = String(url[..<bar]) }
                if seen.contains(url) { a = [:]; name = ""; continue }
                seen.insert(url)
                let g = [a["group-title"], extGroup].compactMap { $0 }.first { !$0.isEmpty } ?? "Other"
                let n = [name, a["tvg-name"] ?? ""].first { !$0.isEmpty } ?? "Channel \(out.count + 1)"
                out.append(Channel(name: n, group: g, url: url, logo: a["tvg-logo"].flatMap { $0.isEmpty ? nil : $0 },
                                   tvgId: a["tvg-id"].flatMap { $0.isEmpty ? nil : $0 }, index: out.count))
                a = [:]; name = ""; extGroup = ""
            }
        }
        return (out, epg)
    }

    static func attributes(_ line: String) -> [String: String] {
        var m: [String: String] = [:]
        let s = Array(line)
        var i = 0
        while i < s.count - 1 {
            guard let eq = (i..<s.count - 1).first(where: { s[$0] == "=" && s[$0 + 1] == "\"" }) else { break }
            var ks = eq - 1
            while ks >= 0 && (s[ks].isLetter || s[ks].isNumber || s[ks] == "-" || s[ks] == "_") { ks -= 1 }
            let key = String(s[(ks + 1)..<eq]).lowercased()
            guard let end = ((eq + 2)..<s.count).first(where: { s[$0] == "\"" }) else { break }
            if !key.isEmpty { m[key] = String(s[(eq + 2)..<end]).trimmingCharacters(in: .whitespaces) }
            i = end + 1
        }
        return m
    }

    static func titleOf(_ line: String) -> String {
        var q = false
        for (i, c) in line.enumerated() {
            if c == "\"" { q.toggle() }
            else if c == ",", !q { return String(line.dropFirst(i + 1)).trimmingCharacters(in: .whitespaces) }
        }
        return ""
    }

    private static func apply(_ p: (list: [Channel], epg: String?)) {
        channels = p.list
        epgUrl = p.epg
        var order: [String] = [], by: [String: [Channel]] = [:]
        for c in p.list { if by[c.group] == nil { order.append(c.group) }; by[c.group, default: []].append(c) }
        groups = order.map { ($0, by[$0]!) }
    }

    /// Loads the cached copy right away, then refreshes from the link in the background.
    static func load(file: String? = nil, done: @escaping () -> Void) {
        if let file, let t = try? String(contentsOfFile: file, encoding: .utf8) {
            apply(parse(t)); done(); return
        }
        if channels.isEmpty, let t = try? String(contentsOf: cacheFile, encoding: .utf8) {
            apply(parse(t)); done()
        }
        guard let link, let u = URL(string: link) else { return }
        var req = URLRequest(url: u, timeoutInterval: 60)
        req.setValue(ua, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            guard let data, let t = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return }
            let p = parse(t)
            guard !p.list.isEmpty else { return }
            try? data.write(to: cacheFile, options: .atomic)
            DispatchQueue.main.async { apply(p); done() }
        }.resume()
    }

    static func search(_ q: String, in list: [Channel]? = nil) -> [Channel] {
        let base = list ?? channels
        let q = q.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return base }
        let words = q.split(separator: " ").map(String.init)
        return base.filter { c in
            let hay = (c.name + " " + c.group + " " + (Library.epg.nowTitle(c) ?? "")).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}
