import AppKit
import AVFoundation
import CryptoKit
import MediaPlayer
import Security
import CoreAudio

/// The last picture of each channel, so a screen opens on it instead of a black box.
/// Small JPEGs on this Mac, named by a hash of the stream (the link itself is never written anywhere).
enum Frames {
    private static let dir: URL = {
        let d = Playlist.dir.appendingPathComponent("frames", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private static let ci = CIContext(options: [.useSoftwareRenderer: false])
    private static var cache: [String: NSImage] = [:]

    static func file(_ url: String) -> URL {
        let h = SHA256.hash(data: Data(url.utf8)).prefix(10).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(h + ".jpg")
    }
    static func load(_ url: String) -> NSImage? {
        if let i = cache[url] { return i }
        let i = NSImage(contentsOf: file(url))
        if let i { cache[url] = i }
        return i
    }

    /// Every player gets a frame tap (cheap: it only copies when asked).
    static func tap(_ item: AVPlayerItem) {
        item.add(AVPlayerItemVideoOutput(pixelBufferAttributes: [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]))
    }

    static func save(_ p: AVPlayer?, _ url: String) {
        guard let item = p?.currentItem, item.status == .readyToPlay,
              let out = item.outputs.compactMap({ $0 as? AVPlayerItemVideoOutput }).first,
              let pb = out.copyPixelBuffer(forItemTime: item.currentTime(), itemTimeForDisplay: nil) else { return }
        let img = CIImage(cvPixelBuffer: pb)
        let dest = file(url)
        DispatchQueue.global(qos: .utility).async {
            let k = 640 / max(1, img.extent.width)
            let small = img.transformed(by: CGAffineTransform(scaleX: k, y: k))
            guard let cg = ci.createCGImage(small, from: small.extent) else { return }
            let rep = NSBitmapImageRep(cgImage: cg)
            guard let jpg = rep.representation(using: .jpeg, properties: [.compressionFactor: 0.7]) else { return }
            try? jpg.write(to: dest, options: .atomic)
            let im = NSImage(cgImage: cg, size: NSSize(width: cg.width, height: cg.height))
            DispatchQueue.main.async { cache[url] = im }
        }
    }
}

/// Live scores and DeVig alerts wait as long as the stream is behind, so nothing spoils a play you haven't seen.
enum Spoilers {
    static var delay: Double {
        get { UserDefaults.standard.object(forKey: "spoiler_delay") as? Double ?? 30 }
        set { UserDefaults.standard.set(newValue, forKey: "spoiler_delay") }
    }
    static let choices: [Double] = [0, 15, 30, 45, 60]
    static func next() { delay = choices[((choices.firstIndex(of: delay) ?? 2) + 1) % choices.count] }
    static var label: String { delay == 0 ? "Spoiler delay: off" : "Spoiler delay: \(Int(delay)) s (scores wait for the stream)" }
}

/// No alerts at night, except for a bet that's still going.
enum Quiet {
    static var on: Bool {
        get { UserDefaults.standard.object(forKey: "quiet_hours") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "quiet_hours") }
    }
    static let from = 23, to = 8
    static var now: Bool {
        guard on else { return false }
        let h = Calendar.current.component(.hour, from: Date())
        return h >= from || h < to
    }
    static var label: String { "Quiet hours 11 PM – 8 AM: " + (on ? "on (live bets still alert)" : "off") }
}

/// Which channel you pick for a team, so the next game of theirs opens there.
enum Picks {
    private static var map: [String: String] {
        get { UserDefaults.standard.dictionary(forKey: "team_channel") as? [String: String] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "team_channel") }
    }
    private static func keys(_ g: Game) -> [String] {
        [g.home, g.away, g.match?.home.name ?? "", g.match?.away.name ?? ""].map(Scores.norm).filter { $0.count >= 3 }
    }
    static func record(_ g: Game, _ c: Channel) {
        guard g.channels.count > 1 else { return }
        var m = map
        for k in keys(g) { m[k] = c.name }
        map = m
    }
    static func preferred(_ g: Game) -> Channel? {
        let m = map
        for k in keys(g) { if let n = m[k], let c = g.channels.first(where: { $0.name == n }) { return c } }
        return nil
    }
}

/// Halftime, intermissions, the end of a quarter: when the game you're watching stops, point at the best other one.
enum Breaks {
    private static let rx = try! NSRegularExpression(pattern: #"(halftime|^half$|^ht$|end of|^end \d|intermission|timeout|break)"#, options: .caseInsensitive)
    /// --shots only: pretend this game (Scores.key) is at halftime.
    static var fake: String?
    static func detail(_ m: Scores.Match) -> String { fake == Scores.key(m) ? "Halftime" : m.detail }
    static func on(_ g: Game?) -> Bool {
        guard let m = g?.match, m.live else { return false }
        if let f = fake, f == Scores.key(m) { return true }
        return rx.firstMatch(in: m.detail, range: NSRange(m.detail.startIndex..., in: m.detail)) != nil
    }
    private static func margin(_ g: Game) -> Int {
        guard let m = g.match, let a = Int(m.away.score), let h = Int(m.home.score) else { return 99 }
        return abs(a - h)
    }
    /// Best game to glance at: close and actually being played right now.
    static func best(_ games: [Game]) -> Game? {
        games.filter { $0.match?.live == true && !on($0) }
            .min { a, b in
                let ca = Scores.close(a), cb = Scores.close(b)
                return ca != cb ? ca : margin(a) < margin(b)
            }
    }
}

/// Play/pause and next/previous keys (and Control Centre) drive the screen you're hearing.
enum MediaKeys {
    static weak var player: MultiView?
    static func start(_ p: MultiView) {
        player = p
        let c = MPRemoteCommandCenter.shared()
        func on(_ cmd: MPRemoteCommand, _ run: @escaping (MultiView) -> Void) {
            cmd.addTarget { _ in
                guard let p = player, !p.isHidden, !p.tiles.isEmpty else { return .noActionableNowPlayingItem }
                run(p); return .success
            }
        }
        on(c.togglePlayPauseCommand) { $0.togglePause() }
        on(c.playCommand) { $0.setPaused(false) }
        on(c.pauseCommand) { $0.setPaused(true) }
        on(c.nextTrackCommand) { $0.mediaStep(1) }
        on(c.previousTrackCommand) { $0.mediaStep(-1) }
    }
    static func update(title: String?, channel: String?, paused: Bool) {
        let ic = MPNowPlayingInfoCenter.default()
        guard let title else { ic.nowPlayingInfo = nil; ic.playbackState = .stopped; return }
        ic.nowPlayingInfo = [MPMediaItemPropertyTitle: title, MPMediaItemPropertyArtist: channel ?? "Slate",
                             MPNowPlayingInfoPropertyIsLiveStream: true]
        ic.playbackState = paused ? .paused : .playing
    }
}

/// Press feel on drawn buttons: they dip for a moment under the click.
struct Press {
    var rect = NSRect.zero, radius: CGFloat = 8, until = Date.distantPast
    var active: Bool { Date() < until }
}

/// Your playlist link, guide link and DeVig code live in the Mac Keychain, not the settings file.
/// Anything left in the old settings file moves over the first time it's read.
/// Saved links and codes (playlist, guide, DeVig). Kept in a private file only your Mac user can read (0600, in
/// Application Support next to the playlist cache, which already holds the same links). Not the Keychain: for an app
/// without a paid Apple team, the Keychain ties each item to the exact build and asks for your password after every update.
enum Secrets {
    private static let file = Playlist.dir.appendingPathComponent("secrets.json")
    private static var store: [String: String] = load()

    private static func load() -> [String: String] {
        if let d = try? Data(contentsOf: file), let j = try? JSONSerialization.jsonObject(with: d) as? [String: String] { return j }
        // First run after the move: bring over anything still in the Keychain or UserDefaults, once.
        var s: [String: String] = [:]
        for k in ["playlist_url", "epg_url", "devig_code"] {
            var q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Slate",
                                    kSecAttrAccount as String: k, kSecReturnData as String: true, kSecMatchLimit as String: kSecMatchLimitOne]
            var out: CFTypeRef?
            if SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess, let d = out as? Data, let v = String(data: d, encoding: .utf8), !v.isEmpty { s[k] = v }
            else if let v = UserDefaults.standard.string(forKey: k), !v.isEmpty { s[k] = v }
            q.removeValue(forKey: kSecReturnData as String); q.removeValue(forKey: kSecMatchLimit as String)

        }
        if write(s) {
            for k in s.keys {
                let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "Slate", kSecAttrAccount as String: k]
                SecItemDelete(q as CFDictionary)
                UserDefaults.standard.removeObject(forKey: k)
            }
        }
        return s
    }

    private static func write(_ s: [String: String]) -> Bool {
        guard let d = try? JSONSerialization.data(withJSONObject: s) else { return false }
        let temp = file.deletingLastPathComponent().appendingPathComponent(".secrets-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: temp) }
        guard FileManager.default.createFile(atPath: temp.path, contents: d, attributes: [.posixPermissions: 0o600]) else { return false }
        do {
            if FileManager.default.fileExists(atPath: file.path) {
                _ = try FileManager.default.replaceItemAt(file, withItemAt: temp, options: .usingNewMetadataOnly)
            } else { try FileManager.default.moveItem(at: temp, to: file) }
            return true
        } catch { return false }
    }

    static func get(_ k: String) -> String? { store[k].flatMap { $0.isEmpty ? nil : $0 } }
    @discardableResult static func set(_ k: String, _ v: String?) -> Bool {
        var next = store
        if let v, !v.isEmpty { next[k] = v } else { next.removeValue(forKey: k) }
        guard write(next) else { return false }
        store = next
        return true
    }
}

/// Smart volume: listens to Slate's own sound (nothing else on the Mac) and turns down whatever is louder
/// than usual, so a loud ad or channel never blasts you. Each channel's level is remembered.
/// Needs macOS 14.2+ and a one-time OK for "audio recording" (it hears only Slate).
enum Loudness {
    static var on: Bool {
        get { UserDefaults.standard.bool(forKey: "smart_volume") }
        set { UserDefaults.standard.set(newValue, forKey: "smart_volume"); newValue ? start() : stop() }
    }
    static var supported: Bool { if #available(macOS 14.2, *) { return true } else { return false } }
    static var label: String {
        !supported ? "Smart volume: needs macOS 14.2" : "Smart volume: " + (on ? "on (evens out loud channels and ads)" : "off")
    }
    static let target: Float = -24            // dBFS RMS: a normal speaking level
    private static var level: Float?          // short-term level before our gain, dB
    private static var levels: [String: Float] {
        get { UserDefaults.standard.dictionary(forKey: "channel_loudness") as? [String: Float] ?? [:] }
        set { UserDefaults.standard.set(newValue, forKey: "channel_loudness") }
    }
    private static var lastStore = Date.distantPast
    private static var lastCh = ""
    weak static var player: MultiView?
    static var status = ""

    static func startGain(_ channel: String) -> Float {
        guard on, let l = levels[channel] else { return 1 }
        level = l
        return gain(for: l)
    }
    private static func gain(for l: Float) -> Float { min(1, max(0.18, powf(10, (target - l) / 20))) }

    /// Called about ten times a second with the mean square of Slate's output.
    fileprivate static func heard(_ ms: Float) {
        guard on, let mv = player, let t = mv.tiles.first(where: { $0.heard }), let ch = t.channel else { return }
        let post = 10 * log10f(max(ms, 1e-12))
        guard post > -55 else { return }                         // silence: leave things as they are
        if ch.name != lastCh { lastCh = ch.name; level = levels[ch.name] }   // you switched what you're hearing
        let pre = post - 20 * log10f(max(t.gain, 0.01))
        let l0 = level ?? pre
        let l = l0 + (pre - l0) * (pre > l0 ? 0.3 : 0.03)      // quick to notice loud, slow to trust quiet
        level = l
        let want = gain(for: l)
        t.gain += (want - t.gain) * (want < t.gain ? 0.4 : 0.05)
        if Date().timeIntervalSince(lastStore) > 10 { lastStore = Date(); var m = levels; m[ch.name] = l; levels = m }
    }
    static func reset() { level = nil }

    private static var tap: AnyObject?
    static func start() {
        guard on, tap == nil else { return }
        if #available(macOS 14.2, *) { tap = AppTap() } else { status = "needs macOS 14.2" }
    }
    static func stop() {
        if #available(macOS 14.2, *) { (tap as? AppTap)?.close() }
        tap = nil; level = nil
        player?.tiles.forEach { $0.gain = 1 }
    }
}

/// A Core Audio tap on Slate's own process only, read through a private aggregate device.
@available(macOS 14.2, *)
private final class AppTap {
    private var tapID = AudioObjectID(kAudioObjectUnknown)
    private var aggID = AudioObjectID(kAudioObjectUnknown)
    private var proc: AudioDeviceIOProcID?
    private var sum: Float = 0, count = 0
    private let q = DispatchQueue(label: "slate.loudness")
    private var retry: Timer?

    init() { open() }

    private func prop<T>(_ obj: AudioObjectID, _ sel: AudioObjectPropertySelector, _ v: inout T, qualifier: UnsafeMutableRawPointer? = nil, qsize: UInt32 = 0) -> OSStatus {
        var a = AudioObjectPropertyAddress(mSelector: sel, mScope: kAudioObjectPropertyScopeGlobal, mElement: kAudioObjectPropertyElementMain)
        var size = UInt32(MemoryLayout<T>.size)
        return AudioObjectGetPropertyData(obj, &a, qsize, qualifier, &size, &v)
    }

    private func open() {
        var pid = getpid()
        var me = AudioObjectID(kAudioObjectUnknown)
        let st = withUnsafeMutablePointer(to: &pid) { prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyTranslatePIDToProcessObject, &me, qualifier: $0, qsize: UInt32(MemoryLayout<pid_t>.size)) }
        guard st == noErr, me != kAudioObjectUnknown else {
            // Slate hasn't made a sound yet, so Core Audio doesn't know it: try again shortly
            Loudness.status = "waiting for sound"
            retry = Timer.scheduledTimer(withTimeInterval: 3, repeats: false) { [weak self] _ in self?.open() }
            return
        }
        let d = CATapDescription(stereoMixdownOfProcesses: [me])
        d.uuid = UUID()
        d.isPrivate = true
        d.muteBehavior = .unmuted
        guard AudioHardwareCreateProcessTap(d, &tapID) == noErr else { Loudness.status = "no permission"; NSLog("loudness: tap refused"); return }

        var outDev = AudioObjectID(kAudioObjectUnknown)
        _ = prop(AudioObjectID(kAudioObjectSystemObject), kAudioHardwarePropertyDefaultSystemOutputDevice, &outDev)
        var uid: CFString = "" as CFString
        _ = prop(outDev, kAudioDevicePropertyDeviceUID, &uid)
        let agg: [String: Any] = [
            kAudioAggregateDeviceNameKey: "Slate smart volume",
            kAudioAggregateDeviceUIDKey: UUID().uuidString,
            kAudioAggregateDeviceMainSubDeviceKey: uid as String,
            kAudioAggregateDeviceIsPrivateKey: true,
            kAudioAggregateDeviceIsStackedKey: false,
            kAudioAggregateDeviceTapAutoStartKey: true,
            kAudioAggregateDeviceSubDeviceListKey: [[kAudioSubDeviceUIDKey: uid as String]],
            kAudioAggregateDeviceTapListKey: [[kAudioSubTapDriftCompensationKey: true, kAudioSubTapUIDKey: d.uuid.uuidString]],
        ]
        guard AudioHardwareCreateAggregateDevice(agg as CFDictionary, &aggID) == noErr else { Loudness.status = "no device"; close(); return }
        let st2 = AudioDeviceCreateIOProcIDWithBlock(&proc, aggID, q) { [weak self] _, input, _, _, _ in
            guard let self else { return }
            for b in UnsafeMutableAudioBufferListPointer(UnsafeMutablePointer(mutating: input)) {
                guard let p = b.mData?.assumingMemoryBound(to: Float.self) else { continue }
                let n = Int(b.mDataByteSize) / 4
                for i in 0..<n { self.sum += p[i] * p[i] }
                self.count += n
            }
            if self.count >= 9600 {          // ~0.1 s of stereo at 48 kHz
                let ms = self.sum / Float(self.count)
                self.sum = 0; self.count = 0
                DispatchQueue.main.async { Loudness.heard(ms) }
            }
        }
        guard st2 == noErr, AudioDeviceStart(aggID, proc) == noErr else { Loudness.status = "can't start"; close(); return }
        Loudness.status = "listening"
        NSLog("loudness: listening")
    }

    func close() {
        retry?.invalidate()
        if aggID != kAudioObjectUnknown {
            if let proc { AudioDeviceStop(aggID, proc); AudioDeviceDestroyIOProcID(aggID, proc) }
            AudioHardwareDestroyAggregateDevice(aggID)
        }
        if tapID != kAudioObjectUnknown { AudioHardwareDestroyProcessTap(tapID) }
        aggID = AudioObjectID(kAudioObjectUnknown); tapID = AudioObjectID(kAudioObjectUnknown); proc = nil
    }
}

/// "● Back to live": shows only when you're behind live, one click jumps there.
final class LivePill: NSView {
    var onClick: (() -> Void)?
    override var isFlipped: Bool { true }
    private let title = "Back to live  ·  L"
    var wanted: CGFloat { textWidth(title, S.f(12, .semibold)) + 40 }
    override func draw(_ d: NSRect) {
        rr(bounds, bounds.height / 2, NSColor.black.withAlphaComponent(0.68))
        S.live.setFill(); NSBezierPath(ovalIn: NSRect(x: 12, y: bounds.midY - 4, width: 8, height: 8)).fill()
        text(title, S.f(12, .semibold), .white, NSRect(x: 26, y: bounds.midY - 8, width: bounds.width - 30, height: 16))
    }
    override func mouseDown(with e: NSEvent) { onClick?() }
    override func resetCursorRects() { addCursorRect(bounds, cursor: .pointingHand) }
}
