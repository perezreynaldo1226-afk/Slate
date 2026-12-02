import AppKit
import CryptoKit

/// Logos (channel tvg-logo, ESPN team logos), cached in memory and on disk. Redraws are asked for
/// with the `Images.loaded` notification when one arrives.
enum Images {
    static let loaded = Notification.Name("ImagesLoaded")
    private static var mem: [String: NSImage] = [:]
    private static var pending = Set<String>()
    private static var failed = Set<String>()
    private static let dir: URL = {
        let d = Playlist.dir.appendingPathComponent("img", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static var posted = false

    static func get(_ url: String?) -> NSImage? {
        guard Logos.on, let url, !url.isEmpty, url.hasPrefix("http") else { return nil }
        if let i = mem[url] { return i }
        if failed.contains(url) || pending.contains(url) { return nil }
        let key = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        let file = dir.appendingPathComponent(String(key))
        if let i = NSImage(contentsOf: file) { mem[url] = i; return i }
        guard let u = URL(string: url) else { failed.insert(url); return nil }
        pending.insert(url)
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let img = data.flatMap { NSImage(data: $0) }
            if let data, img != nil { try? data.write(to: file) }
            DispatchQueue.main.async {
                pending.remove(url)
                if let img { mem[url] = img } else { failed.insert(url) }
                if !posted { // batch redraws
                    posted = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) {
                        posted = false
                        NotificationCenter.default.post(name: loaded, object: nil)
                    }
                }
            }
        }.resume()
        return nil
    }
}

/// Team and channel logos are off unless someone turns them on on purpose: 5 quick taps/clicks on a hidden spot
/// (iPhone: the version line at the bottom of More; Mac: the Settings row in the sidebar).
enum Logos {
    static var on: Bool { UserDefaults.standard.bool(forKey: "showLogos") }
    private static var taps: [Date] = []
    /// Call on each tap. Returns the new state on the 5th quick tap, nil otherwise.
    static func tap() -> Bool? {
        let now = Date()
        taps = taps.filter { now.timeIntervalSince($0) < 3 } + [now]
        guard taps.count >= 5 else { return nil }
        taps = []
        UserDefaults.standard.set(!on, forKey: "showLogos")
        NotificationCenter.default.post(name: Images.loaded, object: nil)
        return on
    }
}
