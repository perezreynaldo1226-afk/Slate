import UIKit
import CryptoKit
import Compression

// Pieces the shared Slate files (Playlist, Epg, Games, Scores, Library) expect, for iPhone.

func nowMs() -> Int64 { Int64(Date().timeIntervalSince1970 * 1000) }

enum Spoilers {
    static var delay: Double {
        get { UserDefaults.standard.object(forKey: "spoiler_delay") as? Double ?? 30 }
        set { UserDefaults.standard.set(newValue, forKey: "spoiler_delay") }
    }
    static let choices: [Double] = [0, 15, 30, 45, 60]
    static func next() { delay = choices[((choices.firstIndex(of: delay) ?? 2) + 1) % choices.count] }
    static var label: String { delay == 0 ? "Off" : "\(Int(delay)) s" }
}

/// Links and the DeVig code, kept in the iPhone's Keychain (entered on the setup screen, never printed).
enum Secrets {
    private static var cache: [String: String] = [:]
    private static let service = "Slate"
    private static func base(_ k: String) -> [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: k]
    }
    static func get(_ k: String) -> String? {
        if let v = cache[k] { return v.isEmpty ? nil : v }
        var q = base(k)
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: CFTypeRef?
        var v: String?
        if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data { v = String(data: d, encoding: .utf8) }
        cache[k] = v ?? ""
        return (v?.isEmpty ?? true) ? nil : v
    }
    static func set(_ k: String, _ v: String?) { let v = v ?? ""; cache[k] = v; save(k, v) }
    // Update atomically where possible; do not delete the previous value on failure.
    static func storeVerified(_ k: String, _ v: String) -> Bool {
        let q = base(k)
        let attrs = [kSecValueData as String: Data(v.utf8)]
        var status = SecItemUpdate(q as CFDictionary, attrs as CFDictionary)
        if status == errSecItemNotFound {
            var a = q
            a[kSecValueData as String] = Data(v.utf8)
            a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            status = SecItemAdd(a as CFDictionary, nil)
        }
        guard status == errSecSuccess else { return false }
        cache[k] = v
        return true
    }
    @discardableResult private static func save(_ k: String, _ v: String) -> Bool {
        SecItemDelete(base(k) as CFDictionary)
        if v.isEmpty { return true }
        var a = base(k)
        a[kSecValueData as String] = Data(v.utf8)
        a[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        return SecItemAdd(a as CFDictionary, nil) == errSecSuccess
    }
}

/// gzip → file, streamed (guides are big). iOS has no gunzip tool, so: skip the gzip header, inflate raw deflate.
enum Gunzip {
    static func file(_ src: URL, to dst: URL) {
        guard let inH = try? FileHandle(forReadingFrom: src), let outH = try? FileHandle(forWritingTo: dst) else { return }
        defer { try? inH.close(); try? outH.close() }
        guard let head = try? inH.read(upToCount: 10), head.count == 10, head[0] == 0x1f, head[1] == 0x8b else { return }
        let flags = head[3]
        var skip = 0
        var pending = Data()
        func byte() -> UInt8? {
            if pending.isEmpty { pending = (try? inH.read(upToCount: 65536)) ?? Data() }
            guard let b = pending.first else { return nil }
            pending.removeFirst(); return b
        }
        if flags & 4 != 0, let a = byte(), let b = byte() { skip = Int(a) | Int(b) << 8; for _ in 0..<skip { _ = byte() } }
        if flags & 8 != 0 { while let b = byte(), b != 0 {} }
        if flags & 16 != 0 { while let b = byte(), b != 0 {} }
        if flags & 2 != 0 { _ = byte(); _ = byte() }
        pending = Data(pending)   // re-base indices

        let size = 1 << 16
        let dstBuf = UnsafeMutablePointer<UInt8>.allocate(capacity: size)
        defer { dstBuf.deallocate() }
        var s = compression_stream(dst_ptr: dstBuf, dst_size: size, src_ptr: UnsafePointer(dstBuf), src_size: 0, state: nil)
        guard compression_stream_init(&s, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else { return }
        defer { compression_stream_destroy(&s) }
        var chunk = pending
        var eof = false
        while true {
            if chunk.isEmpty && !eof {
                chunk = (try? inH.read(upToCount: size)) ?? Data()
                if chunk.isEmpty { eof = true }
            }
            let status: compression_status = chunk.withUnsafeBytes { raw in
                let p = raw.bindMemory(to: UInt8.self)
                s.src_ptr = p.baseAddress ?? UnsafePointer(dstBuf)
                s.src_size = p.count
                s.dst_ptr = dstBuf; s.dst_size = size
                let st = compression_stream_process(&s, eof ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
                let used = p.count - s.src_size
                chunk = used >= chunk.count ? Data() : Data(chunk.dropFirst(used))
                return st
            }
            let produced = size - s.dst_size
            if produced > 0 { outH.write(Data(bytes: dstBuf, count: produced)) }
            if status == COMPRESSION_STATUS_END || status == COMPRESSION_STATUS_ERROR { break }
            if eof && chunk.isEmpty && produced == 0 { break }
        }
    }
}

/// Logos, cached in memory and on disk. `Images.loaded` asks screens to redraw.
enum Images {
    static let loaded = Notification.Name("ImagesLoaded")
    private static var mem: [String: UIImage] = [:]
    private static var pending = Set<String>(), failed = Set<String>()
    private static var posted = false
    private static let dir: URL = {
        let d = Playlist.dir.appendingPathComponent("img", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static func get(_ url: String?) -> UIImage? {
        guard Logos.on, let url, url.hasPrefix("http") else { return nil }
        if let i = mem[url] { return i }
        if failed.contains(url) || pending.contains(url) { return nil }
        let key = SHA256.hash(data: Data(url.utf8)).map { String(format: "%02x", $0) }.joined().prefix(24)
        let file = dir.appendingPathComponent(String(key))
        if let i = UIImage(contentsOfFile: file.path) { mem[url] = i; return i }
        guard let u = URL(string: url) else { failed.insert(url); return nil }
        pending.insert(url)
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { data, _, _ in
            let img = data.flatMap { UIImage(data: $0) }
            if let data, img != nil { try? data.write(to: file) }
            DispatchQueue.main.async {
                pending.remove(url)
                if let img { mem[url] = img } else { failed.insert(url) }
                if !posted {
                    posted = true
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { posted = false; NotificationCenter.default.post(name: loaded, object: nil) }
                }
            }
        }.resume()
        return nil
    }
}

extension UIColor {
    convenience init(argb: UInt32) {
        self.init(red: CGFloat((argb >> 16) & 255) / 255, green: CGFloat((argb >> 8) & 255) / 255,
                  blue: CGFloat(argb & 255) / 255, alpha: CGFloat((argb >> 24) & 255) / 255)
    }
}

/// Slate's colours (same as the Mac).
enum S {
    static let bg = UIColor(argb: 0xFF0B0C0F)
    static let card = UIColor(argb: 0xFF15171C)
    static let cardHi = UIColor(argb: 0xFF1C1F25)
    static let well = UIColor(argb: 0xFF1E2127)
    static let line = UIColor(argb: 0x14FFFFFF)
    static let ink = UIColor(argb: 0xFFF3F4F6)
    static let ink2 = UIColor(argb: 0xFFC9CDD4)
    static let dim = UIColor(argb: 0xFF9AA3B2)
    static let faint = UIColor(argb: 0xFF5A6377)
    static let live = UIColor(argb: 0xFFFF453A)
    static let green = UIColor(argb: 0xFF3DDC84)
    static let amber = UIColor(argb: 0xFFFFB547)
    static let accent = UIColor(argb: 0xFF0A84FF)
    static func font(_ size: CGFloat, _ w: UIFont.Weight = .regular) -> UIFont { .systemFont(ofSize: size, weight: w) }
    static func mono(_ size: CGFloat, _ w: UIFont.Weight = .semibold) -> UIFont { .monospacedDigitSystemFont(ofSize: size, weight: w) }
}

func timeText(_ ms: Int64) -> String {
    let f = DateFormatter(); f.dateFormat = "h:mm a"
    return f.string(from: Date(timeIntervalSince1970: Double(ms) / 1000))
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
