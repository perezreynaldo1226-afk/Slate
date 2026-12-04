import AppKit
import AVFoundation

/// Keeps streams connected after you leave them (and before you open them) so switching is instant.
/// Every stream in the playlist is HLS, which AVPlayer plays natively with hardware decode — no VLC.
/// A parked stream plays muted at low quality; adopting it bumps it back to full quality.
enum Pool {
    static let poolChanged = Notification.Name("PoolChanged")
    private struct Warm { let url: String; let player: AVPlayer; let at: Date }
    private static var parked: [Warm] = []

    /// How many streams may stay connected off screen. Providers cap simultaneous connections,
    /// so this is a setting (Settings ▸ Warm streams), default 2.
    static var capacity: Int {
        get { UserDefaults.standard.object(forKey: "warm_count") as? Int ?? 2 }
        set { UserDefaults.standard.set(max(0, min(6, newValue)), forKey: "warm_count"); trim() }
    }

    /// No cap in normal use (you decide what you open). Only --shots sets one, so a test never crowds the TV.
    static var testLimit: Int?
    static var providerLimit: Int {
        get { max(1, min(8, UserDefaults.standard.object(forKey: "provider_connections") as? Int ?? 6)) }
        set { UserDefaults.standard.set(max(1, min(8, newValue)), forKey: "provider_connections"); trim() }
    }
    static var limit: Int { testLimit ?? providerLimit }
    /// Streams Slate has open right now: on screen, in the mini player, and warm.
    static var activeCount: () -> Int = { inUse().count }
    static var open: Int { activeCount() + parked.count }
    /// Free a warm stream so a screen about to connect stays under the limit.
    static func makeRoom(for url: String) {
        while !parked.isEmpty, activeCount() + 1 + parked.count > limit {
            let i = parked.firstIndex { $0.url != pinned } ?? 0
            stop(parked.remove(at: i).player)
        }
        NotificationCenter.default.post(name: poolChanged, object: nil)
    }

    static func make(_ url: String) -> AVPlayer? {
        guard open < limit, let u = URL(string: url) else { return nil }
        let asset = AVURLAsset(url: u, options: ["AVURLAssetHTTPUserAgentKey": Playlist.ua])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 2
        Frames.tap(item)
        let p = AVPlayer(playerItem: item)
        p.automaticallyWaitsToMinimizeStalling = true
        p.preventsDisplaySleepDuringVideoPlayback = true
        return p
    }

    /// Take a warm player for this stream, if one is parked.
    static func take(_ url: String) -> AVPlayer? {
        guard let i = parked.firstIndex(where: { $0.url == url }) else { return nil }
        let w = parked.remove(at: i)
        NotificationCenter.default.post(name: poolChanged, object: nil)
        if w.player.currentItem == nil || w.player.currentItem?.status == .failed { stop(w.player); return nil }
        w.player.currentItem?.preferredPeakBitRate = 0
        return w.player
    }

    /// Hand a player back when a tile switches away or closes: it keeps playing muted and small.
    static func park(_ url: String, _ p: AVPlayer) {
        guard capacity > 0, p.currentItem != nil, p.currentItem?.status != .failed else { stop(p); return }
        parked.removeAll { if $0.url == url { stop($0.player); return true }; return false }
        p.isMuted = true
        p.preventsDisplaySleepDuringVideoPlayback = false
        p.currentItem?.preferredPeakBitRate = 900_000
        p.play()
        parked.append(Warm(url: url, player: p, at: Date()))
        trim()
    }

    /// Start a stream in the background ahead of time (the game you're pointing at, the next channel).
    static func warm(_ url: String, inUse: Set<String> = []) {
        guard capacity > 0, !inUse.contains(url), !parked.contains(where: { $0.url == url }),
              open < limit, let p = make(url) else { return }
        park(url, p)
    }

    static func isWarm(_ url: String) -> Bool { parked.contains { $0.url == url } }
    /// Look at a parked player without taking it (for a muted preview).
    static func peek(_ url: String) -> AVPlayer? { parked.first { $0.url == url }?.player }
    static var warmCount: Int { parked.count }
    /// The stream Tonight is previewing: kept over others when the pool is full, and a bit sharper.
    static var pinned: String? {
        didSet {
            if let old = oldValue, old != pinned { peek(old)?.currentItem?.preferredPeakBitRate = 900_000 }
            if let u = pinned { peek(u)?.currentItem?.preferredPeakBitRate = 2_500_000 }
        }
    }
    static func warmPinned(_ url: String) {
        pinned = url
        warm(url, inUse: inUse())
        peek(url)?.currentItem?.preferredPeakBitRate = 2_500_000
    }

    /// Streams on screen right now (set by the player) so we never open a second copy.
    static var inUse: () -> Set<String> = { [] }
    private static var pending: DispatchWorkItem?
    private static var lastAsked = ""

    /// Warm a stream once you've rested on it for a moment, so arrowing past things doesn't burn connections.
    static func warmSoon(_ url: String, after: Double = 0.7) {
        guard url != lastAsked else { return }
        lastAsked = url
        pending?.cancel()
        let w = DispatchWorkItem { warm(url, inUse: inUse()) }
        pending = w
        DispatchQueue.main.asyncAfter(deadline: .now() + after, execute: w)
    }

    private static func trim() {
        let room = max(0, limit - activeCount())
        while parked.count > min(room, max(capacity, pinned == nil ? 0 : 1)) {
            let i = parked.firstIndex { $0.url != pinned } ?? 0
            stop(parked.remove(at: i).player)
        }
        NotificationCenter.default.post(name: poolChanged, object: nil)
    }

    static func stop(_ p: AVPlayer) {
        p.pause()
        p.replaceCurrentItem(with: nil)
    }

    static func drain() { pending?.cancel(); pending = nil; lastAsked = ""; parked.forEach { stop($0.player) }; parked = []; NotificationCenter.default.post(name: poolChanged, object: nil) }
}

/// The label on a tile: the game's score (or the channel) on dark glass, stream health under it when asked,
/// and the number key that makes it big.
final class ChipView: NSView {
    var name = "", sub = "", dot = S.green, number = 0, detailed = false
    override var isFlipped: Bool { true }
    /// The score just changed: the label lights amber and fades back.
    func pulse() {
        wantsLayer = true
        layer?.cornerRadius = 8
        let a = CABasicAnimation(keyPath: "backgroundColor")
        a.fromValue = S.amber.withAlphaComponent(0.95).cgColor
        a.toValue = NSColor.clear.cgColor
        a.duration = 2.2
        a.timingFunction = CAMediaTimingFunction(name: .easeIn)
        layer?.add(a, forKey: "pulse")
        let b = CAKeyframeAnimation(keyPath: "transform.scale")
        b.values = [1, 1.08, 1]; b.keyTimes = [0, 0.25, 1]; b.duration = 0.45
        layer?.add(b, forKey: "pop")
    }
    var wanted: NSSize {
        let w1 = textWidth(name, S.f(13, .semibold)) + 40 + (number > 0 ? 26 : 0)
        let w2 = detailed && !sub.isEmpty ? textWidth(sub, S.f(11)) + 32 : 0
        return NSSize(width: max(w1, w2), height: detailed && !sub.isEmpty ? 46 : 28)
    }
    override func draw(_ d: NSRect) {
        rr(bounds, 8, NSColor.black.withAlphaComponent(0.62))
        dot.setFill()
        NSBezierPath(ovalIn: NSRect(x: 11, y: 10.5, width: 7, height: 7)).fill()
        let nw = number > 0 ? 26.0 : 0
        text(name, S.num(13, .semibold), .white, NSRect(x: 25, y: 6, width: bounds.width - 32 - nw, height: 17))
        if number > 0 {
            let r = NSRect(x: bounds.width - 25, y: 5, width: 18, height: 18)
            rrStroke(r, 4, NSColor.white.withAlphaComponent(0.35), 1)
            text("\(number)", S.num(11, .bold), NSColor.white.withAlphaComponent(0.8), NSRect(x: r.minX, y: r.minY + 2.5, width: r.width, height: 14), align: .center)
        }
        if detailed && !sub.isEmpty {
            text(sub, S.f(11), NSColor.white.withAlphaComponent(0.6), NSRect(x: 12, y: 26, width: bounds.width - 20, height: 15))
        }
    }
}

extension Library {
    /// The live game a channel is showing right now, if the guide knows it.
    static func liveGame(on c: Channel?) -> Game? {
        guard let c else { return nil }
        let now = nowMs()
        let l = games.filter { $0.live(now) && !$0.replay && $0.channels.contains(c) }
        return l.first { $0.match?.live == true } ?? l.first
    }
    /// "LAL 104 – 108 GSW · Q4 1:12", or the matchup, or nil.
    static func scoreLine(on c: Channel?) -> String? {
        guard let g = liveGame(on: c) else { return nil }
        if let m = g.match, m.live || m.done, !m.away.score.isEmpty {
            let a = m.away.abbr.isEmpty ? initials(m.away.name) : m.away.abbr, h = m.home.abbr.isEmpty ? initials(m.home.name) : m.home.abbr
            return "\(a) \(m.away.score) – \(m.home.score) \(h)  ·  \(m.detail)"
        }
        return g.matchup
    }
}

/// A screen that plays one channel on its own. Changing its channel or losing its feed never touches the others.
final class Tile: NSView {
    private(set) var player: AVPlayer?
    private let video = NSView()
    private let playerLayer = AVPlayerLayer()
    let chip = ChipView()
    private let status = NSTextField(labelWithString: "")
    private let still = NSImageView()          // the channel's last picture until the video arrives
    private let barView = NSView()             // loading line along the top edge
    private var bar: CALayer { barView.layer! }
    private var loadP: CGFloat = 0
    private var loadTimer: Timer?
    private var fadeTimer: Timer?
    private var lastSave = Date.distantPast
    private var lastScore = ""
    private(set) var paused = false
    private var pausedAt = Date()
    static var muteAll = false
    var glow = false { didSet { if glow != oldValue { applyGlow() } } }
    private(set) var channel: Channel?
    var heard = false { didSet { if heard != oldValue { fadeAudio() } } }
    /// Smart volume's level for this screen (1 = as broadcast). Only ever turns things down.
    var gain: Float = 1 { didSet { if fadeTimer == nil, let p = player, !p.isMuted { p.volume = gain } } }
    private let livePill = LivePill()
    var focused = false { didSet { restyle() } }
    var quiet = false { didSet { restyle() } }   // full screen: the info bar shows the name instead
    var ring = false { didSet { restyle() } }    // amber outline: the one you're on, when that isn't obvious from size
    var pinnedChip = false                        // small tiles beside the big one keep their score showing
    var number = 0
    private var retryAt: Date?
    private var recoveryAttempts = 0
    private var healthySince: Date?
    private var waitingSince: Date?
    private var chipHideAt = Date.distantPast
    private var startedAt = Date()
    private var lastDropped = 0, lastStalls = 0, lastEvents = 0
    private(set) var fps = 0, lostPct = 0, res = "", mbps = 0.0
    private(set) var health = "Loading"
    /// Seconds from pressing play to the first picture (nil until it shows). 0 = it was already warm.
    private(set) var firstFrame: Double?
    /// The big / full-screen tile: the only one Enhance works on.
    var big = false { didSet { if big != oldValue { updateEnhance() } } }
    private var enhancer: AnyObject?
    private var loggedFeed = ""

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor(argb: 0xFF07080A).cgColor
        layer?.cornerRadius = 10
        layer?.masksToBounds = true
        playerLayer.videoGravity = .resizeAspect
        playerLayer.backgroundColor = NSColor.clear.cgColor
        video.layer = playerLayer      // layer-hosting: the video draws straight to the GPU
        video.wantsLayer = true
        video.autoresizingMask = [.width, .height]
        still.imageScaling = .scaleProportionallyUpOrDown
        still.wantsLayer = true
        still.isHidden = true
        addSubview(still)
        addSubview(video)
        barView.wantsLayer = true
        barView.layer?.backgroundColor = S.amber.cgColor
        barView.layer?.opacity = 0
        status.shadow = { let s = NSShadow(); s.shadowColor = .black; s.shadowBlurRadius = 4; return s }()
        status.textColor = S.dim
        status.font = S.f(14, .medium)
        status.alignment = .center
        status.stringValue = "Press C to pick a channel"
        addSubview(status)
        addSubview(chip)
        addSubview(barView)
        livePill.isHidden = true
        livePill.onClick = { [weak self] in self?.goLive() }
        addSubview(livePill)
        NotificationCenter.default.addObserver(forName: Enhance.changed, object: nil, queue: .main) { [weak self] _ in self?.updateEnhance() }
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        video.frame = bounds
        if #available(macOS 26.0, *), let e = enhancer as? Enhancer { e.view.frame = bounds }
        still.frame = bounds
        barView.frame = NSRect(x: 0, y: bounds.height - 3, width: bounds.width * loadP, height: 3)
        status.frame = NSRect(x: 10, y: bounds.midY - 12, width: bounds.width - 20, height: 24)
        let sz = chip.wanted
        let w = min(sz.width, bounds.width - 20)
        chip.frame = NSRect(x: 10, y: 10, width: w, height: sz.height)   // bottom-left (the tile isn't flipped)
        let pw = livePill.wanted
        livePill.frame = NSRect(x: bounds.width - pw - 12, y: 12, width: pw, height: 28)
        fitQuality()
    }

    func play(_ ch: Channel) {
        if let old = channel, old.url == ch.url, player != nil, recoveryAttempts < 6 { showChip(4); return }
        if recoveryAttempts >= 6, let p = player { Pool.stop(p); playerLayer.player = nil; player = nil }
        parkCurrent()
        channel = ch
        lastScore = ""
        retryAt = nil; recoveryAttempts = 0; healthySince = nil; waitingSince = nil
        start()
        showChip(4)
    }

    private func start() {
        guard let ch = channel else { return }
        startedAt = Date()
        firstFrame = nil
        lastDropped = 0; lastStalls = 0; lastEvents = 0; fps = 0; res = ""; mbps = 0
        health = "Loading"
        gain = Loudness.startGain(ch.name)
        livePill.isHidden = true
        if let warm = Pool.take(ch.url) {
            player = warm
            if Tile.behind(warm) > 8 { Tile.seekLive(warm) }     // a preview you skimmed back through opens live
            if warm.currentItem?.status == .readyToPlay { firstFrame = 0; NSLog("first-frame warm %@", ch.name) }
        } else {
            Pool.makeRoom(for: ch.url)
            player = Pool.make(ch.url)
        }
        guard player != nil else {
            health = "Unavailable"; status.stringValue = "Connection limit or invalid stream"; status.isHidden = false; restyle(); return
        }
        player?.preventsDisplaySleepDuringVideoPlayback = true
        playerLayer.player = player
        player?.play()
        fitQuality()
        updateEnhance()
        status.stringValue = "Loading \(ch.name)…"
        status.isHidden = firstFrame != nil
        paused = false
        still.image = Frames.load(ch.url)
        still.alphaValue = 1
        still.isHidden = firstFrame != nil || still.image == nil
        if !still.isHidden { status.isHidden = true }      // the picture and the line say "loading" already
        startLoadingLine()
        applyAudio()
        restyle()
    }

    // MARK: loading line: honest stages (connecting, playlist ready, buffer filling), then it fills and fades

    private func startLoadingLine() {
        loadTimer?.invalidate()
        if firstFrame != nil { loadP = 0; bar.opacity = 0; return }
        loadP = 0.04
        bar.removeAllAnimations()
        bar.opacity = 1
        loadTimer = Timer.scheduledTimer(withTimeInterval: 0.05, repeats: true) { [weak self] _ in self?.stepLoading() }
    }
    private func stepLoading() {
        guard let p = player, let item = p.currentItem else { return }
        if firstFrame != nil || p.timeControlStatus == .playing {
            loadTimer?.invalidate(); loadTimer = nil
            setBar(1)
            let a = CABasicAnimation(keyPath: "opacity"); a.fromValue = 1; a.toValue = 0; a.duration = 0.35; a.beginTime = CACurrentMediaTime() + 0.15
            a.fillMode = .backwards
            bar.add(a, forKey: "out"); bar.opacity = 0
            return
        }
        let t = CGFloat(Date().timeIntervalSince(startedAt))
        var target: CGFloat
        if item.status == .readyToPlay {
            let buffered = item.loadedTimeRanges.last.map { CGFloat(CMTimeGetSeconds($0.timeRangeValue.duration)) } ?? 0
            target = 0.55 + 0.4 * min(1, buffered / 2)
        } else {
            target = 0.45 * (1 - exp(-t / 2.5))          // still connecting: creeps, never pretends
        }
        setBar(max(loadP, loadP + (target - loadP) * 0.25))
    }
    private func setBar(_ v: CGFloat) {
        loadP = min(1, v)
        barView.frame = NSRect(x: 0, y: bounds.height - 3, width: bounds.width * loadP, height: 3)
    }

    // MARK: sound: fades across instead of cutting

    private func fadeAudio() {
        fadeTimer?.invalidate()
        guard let p = player else { return }
        let want = heard && !Tile.muteAll
        if want == !p.isMuted && p.volume == (want ? gain : p.volume) { return }
        if want { p.volume = 0; p.isMuted = false }
        let from = p.volume, to: Float = want ? gain : 0
        var i = 0
        fadeTimer = Timer.scheduledTimer(withTimeInterval: 0.02, repeats: true) { [weak self] t in
            i += 1
            let k = Float(i) / 18
            p.volume = from + (to - from) * k * k * (3 - 2 * k)
            if i >= 18 {
                t.invalidate(); self?.fadeTimer = nil
                if !want { p.isMuted = true; p.volume = 1 }
            }
        }
    }

    // MARK: pause (live: coming back after a while jumps to live)

    func setPaused(_ on: Bool) {
        guard let p = player, on != paused else { return }
        paused = on
        if on { pausedAt = Date(); p.pause(); status.stringValue = "Paused"; status.isHidden = false }
        else {
            if Date().timeIntervalSince(pausedAt) > 10, let r = p.currentItem?.seekableTimeRanges.last?.timeRangeValue {
                p.seek(to: CMTimeSubtract(CMTimeRangeGetEnd(r), CMTime(seconds: 4, preferredTimescale: 600)))
            }
            p.play(); status.isHidden = true
        }
        restyle()
    }

    // MARK: rewind and back to live

    /// How far a live stream naturally sits behind the newest segment (AVPlayer keeps a safety margin).
    static func margin(_ i: AVPlayerItem) -> Double {
        let m = i.recommendedTimeOffsetFromLive.seconds
        return m.isFinite && m > 0 ? m : 3
    }
    /// Seconds behind where live playback would normally be (0 when you're watching live).
    static func behind(_ p: AVPlayer) -> Double {
        guard let i = p.currentItem, let r = i.seekableTimeRanges.last?.timeRangeValue else { return 0 }
        return max(0, CMTimeRangeGetEnd(r).seconds - p.currentTime().seconds - margin(i))
    }
    static func seekLive(_ p: AVPlayer) {
        guard let i = p.currentItem, let r = i.seekableTimeRanges.last?.timeRangeValue else { return }
        let t = CMTimeRangeGetEnd(r).seconds - margin(i)
        p.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: CMTime(seconds: 1, preferredTimescale: 600), toleranceAfter: CMTime(seconds: 1, preferredTimescale: 600))
    }
    var behindLive: Double { player.map(Tile.behind) ?? 0 }
    /// Seconds back (J). Returns false when the channel keeps too little to rewind.
    @discardableResult func skip(_ secs: Double) -> Bool {
        guard let p = player, let i = p.currentItem, let r = i.seekableTimeRanges.last?.timeRangeValue,
              r.duration.seconds - Tile.margin(i) > 8 else { return false }   // most live channels keep only a few seconds
        let t = min(max(r.start.seconds + 1, p.currentTime().seconds + secs), CMTimeRangeGetEnd(r).seconds - Tile.margin(p.currentItem!))
        p.seek(to: CMTime(seconds: t, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600))
        if paused { setPaused(false) }
        livePill.isHidden = t > CMTimeRangeGetEnd(r).seconds - Tile.margin(p.currentItem!) - 7
        return true
    }
    func goLive() {
        guard let p = player else { return }
        if paused { paused = false; p.play(); status.isHidden = true }
        Tile.seekLive(p)
        livePill.isHidden = true
        restyle()
    }
    private func updatePill() {
        let want = !paused && firstFrame != nil && behindLive > 7
        guard livePill.isHidden == want else { return }
        livePill.alphaValue = want ? 0 : 1
        livePill.isHidden = false
        NSAnimationContext.runAnimationGroup({ $0.duration = 0.2; livePill.animator().alphaValue = want ? 1 : 0 }) { [weak self] in
            if !want { self?.livePill.isHidden = true }
        }
    }

    private func applyGlow() {
        guard let l = layer else { return }
        l.removeAnimation(forKey: "glow")
        if glow {
            let a = CABasicAnimation(keyPath: "borderColor")
            a.fromValue = S.amber.withAlphaComponent(0.25).cgColor
            a.toValue = S.amber.cgColor
            a.duration = 1.1; a.autoreverses = true; a.repeatCount = .infinity
            a.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            l.add(a, forKey: "glow")
        }
        restyle()
    }

    /// Big tile gets full quality; small tiles ask for no more than their size so the Mac isn't decoding pixels nobody sees.
    private func fitQuality() {
        guard let item = player?.currentItem else { return }
        item.preferredPeakBitRate = 0
        let scale = window?.backingScaleFactor ?? 2
        let px = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        item.preferredMaximumResolution = px.height >= 900 || px.width < 10 ? .zero : px
    }

    private func parkCurrent() {
        guard let p = player, let ch = channel else { return }
        Frames.save(p, ch.url)
        fadeTimer?.invalidate(); fadeTimer = nil
        p.volume = 1
        if #available(macOS 26.0, *) { (enhancer as? Enhancer)?.stop() }
        playerLayer.player = nil
        player = nil
        Pool.park(ch.url, p)
    }

    func stop() {
        parkCurrent()
        channel = nil
        status.stringValue = "Press C to pick a channel"
        status.isHidden = false
        restyle()
    }

    /// The tile is going away: its stream stays warm in the pool so coming back is instant.
    func release() { parkCurrent() }

    private func applyAudio() {
        guard fadeTimer == nil, let p = player else { return }
        p.isMuted = !heard || Tile.muteAll
        p.volume = gain
    }

    func showChip(_ secs: Double) {
        chipHideAt = max(chipHideAt, Date().addingTimeInterval(secs))
        restyle()
    }

    var dotColor: NSColor {
        switch health {
        case "Smooth": return S.green
        case "Loading", "Buffering": return S.amber
        default: return S.live
        }
    }
    var statsLine: String {
        let rate = mbps > 0 ? String(format: "%.1f Mbps", mbps) : ""
        return ([health] + [res, fps > 0 ? "\(fps) fps" : "", rate, enhanceText].filter { !$0.isEmpty }).joined(separator: "  ·  ")
    }

    private func restyle() {
        let fresh = Date() < chipHideAt
        chip.name = Library.scoreLine(on: channel) ?? channel?.name ?? "Empty"
        chip.dot = dotColor
        chip.number = pinnedChip || (fresh && number > 0) ? number : 0
        chip.detailed = fresh && focused
        chip.sub = channel == nil ? "" : (channel!.name + "  ·  " + statsLine)
        chip.isHidden = quiet || channel == nil || !(pinnedChip || fresh)
        chip.needsDisplay = true
        layer?.borderWidth = ring ? 2 : glow ? 3 : 0
        layer?.borderColor = S.amber.cgColor
        let sc = Library.scoreLine(on: channel) ?? ""
        let num = sc.components(separatedBy: "  ·  ").first ?? ""
        if !lastScore.isEmpty && num != lastScore && !num.isEmpty && Scores.ticked(Library.liveGame(on: channel)) { chip.pulse(); showChip(4) }
        lastScore = num
        needsLayout = true
    }

    /// Called every second: measures stream health and retries only this tile when its feed dies.
    func tick() {
        guard channel != nil, let p = player else { return }
        applyAudio()
        let item = p.currentItem
        if paused { healthySince = nil; waitingSince = nil; health = "Paused"; restyle(); return }
        if p.timeControlStatus == .waitingToPlayAtSpecifiedRate {
            if waitingSince == nil { waitingSince = Date() }
        } else { waitingSince = nil }
        let stalled = waitingSince.map { Date().timeIntervalSince($0) > 20 } ?? false
        if item == nil || item?.status == .failed || item?.error != nil || stalled {
            healthySince = nil
            guard recoveryAttempts < 6 else {
                health = "Failed"; status.stringValue = "Feed unavailable · choose channel to retry"; status.isHidden = false; restyle(); return
            }
            health = "Reconnecting"
            if retryAt == nil {
                retryAt = Date().addingTimeInterval(min(30, pow(2.0, Double(recoveryAttempts + 1))))
                status.stringValue = "Feed dropped · reconnecting…"
                status.isHidden = false
            } else if Date() > retryAt! {
                retryAt = nil; recoveryAttempts += 1; waitingSince = nil
                Pool.stop(p)
                player = nil
                start()
            }
        } else if p.timeControlStatus == .playing {
            retryAt = nil
            if healthySince == nil { healthySince = Date() }
            if let since = healthySince, Date().timeIntervalSince(since) >= 30 { recoveryAttempts = 0 }
            if firstFrame == nil && playerLayer.isReadyForDisplay {
                firstFrame = Date().timeIntervalSince(startedAt)
                NSLog("first-frame %.1fs %@", firstFrame!, channel?.name ?? "")
            }
            if !still.isHidden && still.alphaValue == 1 && playerLayer.isReadyForDisplay {
                NSAnimationContext.runAnimationGroup({ $0.duration = 0.3; still.animator().alphaValue = 0 }) { [weak self] in self?.still.isHidden = true }
            }
            if Date().timeIntervalSince(lastSave) > 45, let ch = channel { lastSave = Date(); Frames.save(p, ch.url) }
            status.isHidden = true
            measure(p)
            updatePill()
            updateEnhance()
        } else if p.timeControlStatus == .waitingToPlayAtSpecifiedRate && firstFrame != nil {
            healthySince = nil
            health = "Buffering"
        } else if p.timeControlStatus == .paused && !paused {
            p.play()
        }
        if paused { health = "Paused" }
        restyle()
    }

    /// "✦ 720p→1080p · 30→60 fps" while Enhance is working on this tile.
    var enhanceText: String {
        if #available(macOS 26.0, *), let e = enhancer as? Enhancer, e.active {
            let m = e.mode
            return m.isEmpty ? "✦ Enhance: already full quality" : "✦ " + m + String(format: " (%.0f ms)", e.stats.avg)
        }
        return ""
    }

    /// Turns Enhance on for this tile only when it's the big one, a stream is playing and the switch is on.
    /// Upscaling only when the tile shows more pixels than the feed has.
    func updateEnhance() {
        guard #available(macOS 26.0, *) else { return }
        let want = Enhance.on && Enhance.supported && big && player?.currentItem != nil
        if !want { (enhancer as? Enhancer)?.stop(); return }
        let e: Enhancer
        if let x = enhancer as? Enhancer { e = x } else {
            e = Enhancer()
            enhancer = e
            addSubview(e.view, positioned: .above, relativeTo: video)
            e.view.frame = bounds
        }
        let scale = window?.backingScaleFactor ?? 2
        let srcH = player?.currentItem?.presentationSize.height ?? 0
        e.wantScale = srcH > 0 && bounds.height * scale > srcH * 1.15
        e.wantSmooth = Enhance.smooth
        e.start(player?.currentItem)
    }

    private func measure(_ p: AVPlayer) {
        guard let item = p.currentItem else { return }
        let sz = item.presentationSize
        if sz.height > 0 { res = sz.height >= 1000 ? "1080p" : sz.height >= 700 ? "720p" : "\(Int(sz.height))p" }
        if fps == 0, let r = item.tracks.compactMap({ $0.assetTrack?.nominalFrameRate }).first(where: { $0 > 0 }) { fps = Int(r.rounded()) }
        if let ch = channel, sz.height > 0, fps > 0, !SelfTest.shots {
            let key = "\(ch.url)|\(Int(sz.height))|\(fps)"
            if key != loggedFeed { loggedFeed = key; FeedLog.note(ch.name, Int(sz.width), Int(sz.height), fps) }
        }
        if let evs = item.accessLog()?.events, let ev = evs.last {
            // the stream's own bitrate, not how fast it downloaded
            let rate = ev.indicatedBitrate > 0 ? ev.indicatedBitrate : ev.averageVideoBitrate
            mbps = rate > 0 ? rate / 1_000_000 : 0
            let dropped = max(0, ev.numberOfDroppedVideoFrames), stalls = max(0, ev.numberOfStalls)
            // a new log entry = a quality switch; its counters start over, so don't judge on that tick
            let fresh = evs.count != lastEvents
            let bad = !fresh && ((dropped - lastDropped > 5) || (stalls > lastStalls))
            lastDropped = dropped; lastStalls = stalls; lastEvents = evs.count
            health = bad ? "Poor stream" : "Smooth"
        } else {
            health = "Smooth"
        }
    }
}
