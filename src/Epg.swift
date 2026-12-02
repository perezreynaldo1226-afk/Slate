import Foundation

struct Show: Codable {
    let start, stop: Int64
    let title: String
    let sub, desc: String?
    var rerun = false
}

/// XMLTV guide, read as a stream. Only the next 12 h for channels in the playlist are kept.
final class Epg: NSObject, XMLParserDelegate {
    static let keepAhead: Int64 = 12 * 3600_000
    private(set) var byChannel: [String: [Show]] = [:]
    private(set) var loadedAt: Int64 = 0
    var isEmpty: Bool { byChannel.isEmpty }
    private var file: URL { Playlist.dir.appendingPathComponent("guide.json") }

    func shows(_ c: Channel?) -> [Show]? { c?.guideId.flatMap { byChannel[$0] } }

    func nowNext(_ c: Channel?) -> (now: Show?, next: Show?)? {
        guard let l = shows(c) else { return nil }
        let now = nowMs()
        for (i, s) in l.enumerated() {
            if s.stop > now && s.start <= now { return (s, i + 1 < l.count ? l[i + 1] : nil) }
            if s.start > now { return (nil, s) }
        }
        return nil
    }
    func nowTitle(_ c: Channel) -> String? { nowNext(c)?.now?.title }

    // MARK: disk copy

    private struct Disk: Codable { let at: Int64; let shows: [String: [Show]] }

    func restore() -> Bool {
        guard byChannel.isEmpty, let d = try? Data(contentsOf: file),
              let disk = try? JSONDecoder().decode(Disk.self, from: d), nowMs() - disk.at < Epg.keepAhead else { return false }
        let now = nowMs()
        byChannel = disk.shows.mapValues { $0.filter { $0.stop > now } }.filter { !$0.value.isEmpty }
        loadedAt = disk.at
        return !byChannel.isEmpty
    }

    private func save() {
        if let d = try? JSONEncoder().encode(Disk(at: loadedAt, shows: byChannel)) { try? d.write(to: file, options: .atomic) }
    }

    // MARK: download + parse (background)

    /// Downloads and parses the guide. Calls done(true) on the main thread when it filled.
    func load(url: String, wanted: Set<String>, done: @escaping (Bool) -> Void) {
        guard let u = URL(string: url) else { done(false); return }
        var req = URLRequest(url: u, timeoutInterval: 120)
        req.setValue(Playlist.ua, forHTTPHeaderField: "User-Agent")
        URLSession.shared.downloadTask(with: req) { tmp, _, _ in
            guard let tmp else { DispatchQueue.main.async { done(false) }; return }
            let raw = Playlist.dir.appendingPathComponent("guide.download")
            try? FileManager.default.removeItem(at: raw)
            try? FileManager.default.moveItem(at: tmp, to: raw)
            DispatchQueue.global(qos: .utility).async {
                var xml = raw
                if let h = try? FileHandle(forReadingFrom: raw), let b = try? h.read(upToCount: 2), b.count == 2, b[0] == 0x1f, b[1] == 0x8b {
                    let out = Playlist.dir.appendingPathComponent("guide.xml")
                    FileManager.default.createFile(atPath: out.path, contents: nil)
                    #if os(macOS)
                    let p = Process()
                    p.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
                    p.arguments = ["-c", raw.path]
                    p.standardOutput = try? FileHandle(forWritingTo: out)
                    try? p.run(); p.waitUntilExit()
                    #else
                    Gunzip.file(raw, to: out)
                    #endif
                    xml = out
                }
                let ok = self.parse(xml, wanted: wanted)
                try? FileManager.default.removeItem(at: raw)
                try? FileManager.default.removeItem(at: Playlist.dir.appendingPathComponent("guide.xml"))
                DispatchQueue.main.async { done(ok) }
            }
        }.resume()
    }

    private var wanted = Set<String>()
    private var out: [String: [Show]] = [:]
    private var ch: String?, start: Int64 = 0, stop: Int64 = 0, keep = false
    private var title: String?, sub: String?, desc: String?, rerun = false
    private var field: String?, buf = ""
    private var until: Int64 = 0, now: Int64 = 0
    private let df: DateFormatter = { let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMddHHmmss Z"; return f }()

    private func parse(_ f: URL, wanted w: Set<String>) -> Bool {
        guard let s = InputStream(url: f) else { return false }
        wanted = w; out = [:]; now = nowMs(); until = now + Epg.keepAhead
        let x = XMLParser(stream: s)
        x.delegate = self
        x.parse()
        var result = out
        out = [:]
        for k in result.keys { result[k]!.sort { $0.start < $1.start } }
        guard !result.isEmpty else { return false }
        DispatchQueue.main.sync { self.byChannel = result; self.loadedAt = nowMs() }
        save()
        return true
    }

    private func time(_ v: String?) -> Int64 {
        guard var v = v?.trimmingCharacters(in: .whitespaces) else { return 0 }
        if v.count == 14 { v += " +0000" }
        return df.date(from: v).map { Int64($0.timeIntervalSince1970 * 1000) } ?? 0
    }

    func parser(_ p: XMLParser, didStartElement n: String, namespaceURI: String?, qualifiedName: String?, attributes a: [String: String] = [:]) {
        if n == "programme" {
            ch = a["channel"]?.lowercased()
            start = time(a["start"]); stop = time(a["stop"])
            keep = ch != nil && wanted.contains(ch!) && stop > now && start < until
            title = nil; sub = nil; desc = nil; rerun = false
        } else if keep {
            switch n {
            case "previously-shown": rerun = true
            case "title" where title == nil, "sub-title" where sub == nil, "desc" where desc == nil: field = n; buf = ""
            default: break
            }
        }
    }

    func parser(_ p: XMLParser, foundCharacters s: String) { if field != nil { buf += s } }

    func parser(_ p: XMLParser, didEndElement n: String, namespaceURI: String?, qualifiedName: String?) {
        if let f = field, f == n {
            let v = buf.trimmingCharacters(in: .whitespacesAndNewlines)
            switch f {
            case "title": title = v
            case "sub-title": sub = v.isEmpty ? nil : v
            default: desc = v.isEmpty ? nil : (v.count > 240 ? String(v.prefix(237)) + "…" : v)
            }
            field = nil
        } else if n == "programme", keep, let t = title, let c = ch {
            out[c, default: []].append(Show(start: start, stop: stop, title: t, sub: sub, desc: desc, rerun: rerun))
            keep = false
        }
    }
}
