import Foundation

struct Channel: Equatable {
    let name: String
    let group: String
    let url: String
}

/// M3U playlist. The link and the cached file stay on this Mac; links are never printed.
enum Playlist {
    static var channels: [Channel] = []
    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("DeVigTV", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static var cacheFile: URL { dir.appendingPathComponent("playlist.m3u") }

    static var link: String? {
        get { UserDefaults.standard.string(forKey: "playlist_url") }
        set { UserDefaults.standard.set(newValue, forKey: "playlist_url") }
    }

    static func parse(_ text: String) -> [Channel] {
        var out: [Channel] = []
        var name = "", group = ""
        for raw in text.split(whereSeparator: \.isNewline) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.hasPrefix("#EXTINF") {
                name = line.split(separator: ",", maxSplits: 1, omittingEmptySubsequences: false).last.map(String.init)?
                    .trimmingCharacters(in: .whitespaces) ?? ""
                group = attr("group-title", in: line) ?? ""
            } else if !line.isEmpty && !line.hasPrefix("#") {
                out.append(Channel(name: name.isEmpty ? "Channel \(out.count + 1)" : name, group: group, url: line))
                name = ""; group = ""
            }
        }
        return out
    }

    private static func attr(_ key: String, in line: String) -> String? {
        guard let r = line.range(of: key + "=\"") else { return nil }
        let rest = line[r.upperBound...]
        guard let end = rest.firstIndex(of: "\"") else { return nil }
        return String(rest[..<end])
    }

    /// Loads the cached copy right away, then refreshes from the link in the background.
    static func load(file: String? = nil, done: @escaping () -> Void) {
        if let file, let t = try? String(contentsOfFile: file, encoding: .utf8) {
            channels = parse(t); done(); return
        }
        if let t = try? String(contentsOf: cacheFile, encoding: .utf8) {
            channels = parse(t); done()
        }
        guard let link, let u = URL(string: link) else { return }
        URLSession.shared.dataTask(with: u) { data, _, _ in
            guard let data, let t = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return }
            let list = parse(t)
            guard !list.isEmpty else { return }
            try? data.write(to: cacheFile, options: .atomic)
            DispatchQueue.main.async { channels = list; done() }
        }.resume()
    }

    static func search(_ q: String) -> [Channel] {
        let q = q.trimmingCharacters(in: .whitespaces).lowercased()
        if q.isEmpty { return channels }
        let words = q.split(separator: " ").map(String.init)
        return channels.filter { c in
            let hay = (c.name + " " + c.group).lowercased()
            return words.allSatisfy { hay.contains($0) }
        }
    }
}
