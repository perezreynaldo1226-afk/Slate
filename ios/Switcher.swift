import AVFoundation
import MediaPlayer
import Network
import UIKit

/// Your picks: up to 4 streams that all keep playing (muted) so flipping between them is instant.
/// Only the one on screen has sound. Low Power Mode, a hot phone, or data saver on cellular keep only the one on screen running.
final class Slot {
    let channel: Channel
    var game: Game?
    let player = AVPlayer()
    private var stallTimer: Timer?
    private var retryTask: DispatchWorkItem?
    private var generation = 0
    private var retryGeneration = 0
    private var healthyTimer: Timer?
    private var wantsPlayback = false
    private var observers: [NSObjectProtocol] = []
    private var statusObs: NSKeyValueObservation?
    var failed = false

    init(_ c: Channel, game: Game?) {
        channel = c; self.game = game
        player.isMuted = true
        player.automaticallyWaitsToMinimizeStalling = true
    }
    deinit { stop() }

    func load() {
        retryTask?.cancel(); retryTask = nil
        stallTimer?.invalidate(); healthyTimer?.invalidate()
        generation += 1
        let epoch = generation
        guard wantsPlayback else { return }
        guard let u = URL(string: channel.url) else { failed = true; return }
        let asset = AVURLAsset(url: u, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": Playlist.ua]])
        let item = AVPlayerItem(asset: asset)
        item.preferredForwardBufferDuration = 4
        if Switcher.lowData { item.preferredPeakBitRate = 1_800_000 }
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = [
            NotificationCenter.default.addObserver(forName: .AVPlayerItemFailedToPlayToEndTime, object: item, queue: .main) { [weak self] _ in self?.retry() },
            NotificationCenter.default.addObserver(forName: .AVPlayerItemPlaybackStalled, object: item, queue: .main) { [weak self] _ in
                self?.stallTimer?.invalidate()
                self?.stallTimer = Timer.scheduledTimer(withTimeInterval: 8, repeats: false) { _ in
                    if self?.player.timeControlStatus != .playing { self?.retry() }
                }
            }]
        statusObs = item.observe(\.status) { [weak self] it, _ in
            DispatchQueue.main.async {
                guard let self, self.generation == epoch, self.player.currentItem === it else { return }
                if it.status == .failed { self.retry() }
                if it.status == .readyToPlay {
                    self.failed = false
                    self.healthyTimer?.invalidate()
                    self.healthyTimer = Timer.scheduledTimer(withTimeInterval: 30, repeats: false) { [weak self] _ in
                        guard let self, self.generation == epoch, self.player.timeControlStatus == .playing else { return }
                        self.retries = 0
                    }
                    NotificationCenter.default.post(name: Switcher.changed, object: nil)
                }
            }
        }
        player.replaceCurrentItem(with: item)
        player.play()
    }

    private var retries = 0
    /// Bad signal: keep the last frame up and reconnect quietly.
    func retry() {
        guard wantsPlayback, retryTask == nil, !failed else { return }
        healthyTimer?.invalidate()
        retries += 1
        if retries > 6 { failed = true; NotificationCenter.default.post(name: Switcher.changed, object: nil); return }
        let epoch = generation
        retryGeneration += 1
        let ticket = retryGeneration
        let wait = min(30.0, pow(2.0, Double(retries - 1)))
        let task = DispatchWorkItem { [weak self] in
            guard let self, self.generation == epoch, self.retryGeneration == ticket, self.wantsPlayback else { return }
            self.retryTask = nil
            self.load()
        }
        retryTask = task
        DispatchQueue.main.asyncAfter(deadline: .now() + wait, execute: task)
    }

    var running: Bool { player.currentItem != nil }
    var diagnosticState: String {
        if failed { return "Recovery exhausted" }
        if retryTask != nil { return "Reconnecting" }
        if !running { return "Disconnected" }
        if !wantsPlayback { return "Paused" }
        switch player.timeControlStatus {
        case .playing: return "Playing"
        case .waitingToPlayAtSpecifiedRate: return "Buffering"
        case .paused: return "Waiting"
        @unknown default: return "Unknown"
        }
    }
    var diagnosticSummary: String {
        let rate = player.currentItem?.accessLog()?.events.last?.observedBitrate ?? 0
        let mbps = rate.isFinite && rate > 0 ? String(format: "%.1f Mbps observed", rate / 1_000_000) : "Bitrate unavailable"
        return "\(diagnosticState) · \(mbps) · retries \(min(retries, 6))/6"
    }
    func retryManually() {
        stop(); retries = 0; failed = false; resume()
    }
    func suspendPlayback() {
        wantsPlayback = false; retryGeneration += 1
        retryTask?.cancel(); retryTask = nil; stallTimer?.invalidate(); healthyTimer?.invalidate()
        player.pause()
    }
    func pause() { stop() }
    func resume() {
        wantsPlayback = true
        if !running { retries = 0; failed = false; load() }
        else if !failed && player.currentItem?.status == .failed { retry() }
        else if !failed && retryTask == nil { player.play() }
    }
    func stop() {
        wantsPlayback = false; generation += 1
        retryTask?.cancel(); retryTask = nil
        stallTimer?.invalidate(); healthyTimer?.invalidate(); statusObs?.invalidate(); statusObs = nil
        observers.forEach(NotificationCenter.default.removeObserver); observers.removeAll()
        player.pause(); player.replaceCurrentItem(with: nil)
    }

    /// Jump to the live edge.
    func goLive() {
        guard wantsPlayback, let item = player.currentItem else { return }
        guard let r = item.seekableTimeRanges.last?.timeRangeValue else { player.play(); return }
        let start = CMTimeGetSeconds(r.start), end = CMTimeGetSeconds(CMTimeRangeGetEnd(r))
        guard start.isFinite, end.isFinite, end > start else { return }
        let epoch = generation
        player.seek(to: CMTime(seconds: max(start, end - 3), preferredTimescale: 600)) { [weak self] ok in
            DispatchQueue.main.async {
                guard let self, ok, self.generation == epoch, self.wantsPlayback else { return }
                self.player.play()
            }
        }
    }
    @discardableResult func skip(_ s: Double, completion: @escaping (Bool) -> Void = { _ in }) -> Bool {
        guard let item = player.currentItem, let range = item.seekableTimeRanges.last?.timeRangeValue else { completion(false); return false }
        let start = CMTimeGetSeconds(range.start), end = CMTimeGetSeconds(CMTimeRangeGetEnd(range))
        let now = CMTimeGetSeconds(player.currentTime())
        guard start.isFinite, end.isFinite, now.isFinite, end > start else { completion(false); return false }
        let target = max(start, min(end, now + s))
        guard abs(target - now) > 0.1 else { completion(false); return false }
        let epoch = generation
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: CMTime(seconds: 0.5, preferredTimescale: 600)) { [weak self] ok in
            DispatchQueue.main.async { completion(ok && self?.generation == epoch) }
        }
        return true
    }
}

enum Switcher {
    static let changed = Notification.Name("switcher.changed")
    static let max = 4
    private(set) static var slots: [Slot] = []
    private(set) static var active = 0
    static var current: Slot? { slots.indices.contains(active) ? slots[active] : nil }
    static var paused = false

    private static let path = NWPathMonitor()
    private(set) static var cellular = false
    private(set) static var wifi = false
    static var lowData: Bool { cellular && Prefs.dataSaver }
    /// Only the stream on screen runs: Low Power Mode, a hot phone, or data saver on cellular.
    static var lean: Bool {
        ProcessInfo.processInfo.isLowPowerModeEnabled || ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue || lowData
    }

    static func setup() {
        path.pathUpdateHandler = { p in
            DispatchQueue.main.async {
                cellular = p.usesInterfaceType(.cellular) && !p.usesInterfaceType(.wifi)
                wifi = p.usesInterfaceType(.wifi) || p.usesInterfaceType(.wiredEthernet)
                rebalance(); post()
            }
        }
        path.start(queue: .global(qos: .utility))
        let nc = NotificationCenter.default
        nc.addObserver(forName: .NSProcessInfoPowerStateDidChange, object: nil, queue: .main) { _ in rebalance() }
        nc.addObserver(forName: ProcessInfo.thermalStateDidChangeNotification, object: nil, queue: .main) { _ in rebalance() }
        nc.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { n in
            guard let raw = n.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt, let t = AVAudioSession.InterruptionType(rawValue: raw) else { return }
            if t == .ended { try? AVAudioSession.sharedInstance().setActive(true); if !paused { current?.goLive() } }
        }
        nc.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil, queue: .main) { n in
            guard let raw = n.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
            setPaused(true)   // headphones out: pause
        }
        remote()
    }

    static var diagnosticReport: String {
        let network = wifi ? "Wi-Fi / Ethernet" : cellular ? "Cellular" : "Other / unavailable"
        let connected = slots.filter { $0.running }.count
        let lines = slots.enumerated().map { i, slot in
            "Pick \(i + 1)\(i == active ? " (selected)" : ""): \(slot.diagnosticSummary)"
        }
        return (["Network: \(network)", "Connected picks: \(connected)/\(Prefs.connectionLimit)", "Resource saving: \(lean ? "On" : "Off")"] + lines).joined(separator: "\n")
    }
    static func retryCurrent() {
        guard let current else { return }
        paused = false; current.retryManually(); rebalance(); post()
    }
    static func post() { NotificationCenter.default.post(name: changed, object: nil); nowPlaying() }

    /// Open a channel: already a pick → flip to it; otherwise it takes the place of the one on screen (or becomes the first pick).
    static func play(_ c: Channel, game: Game?) {
        if let i = slots.firstIndex(where: { $0.channel == c }) { select(i); return }
        let s = Slot(c, game: game ?? Library.games.first { $0.live(nowMs()) && $0.channels.contains(c) })
        if slots.isEmpty { slots = [s]; active = 0 } else { slots[active].stop(); slots[active] = s }
        paused = false
        rebalance(); save(); post()
    }

    /// Add another pick (stays muted and warm); with 4 already, it replaces the oldest one that isn't on screen.
    @discardableResult static func add(_ c: Channel, game: Game?) -> Int {
        if let i = slots.firstIndex(where: { $0.channel == c }) { return i }
        let s = Slot(c, game: game ?? Library.games.first { $0.live(nowMs()) && $0.channels.contains(c) })
        if slots.count >= max, let drop = slots.indices.first(where: { $0 != active }) {
            slots[drop].stop(); slots[drop] = s; rebalance(); save(); post(); return drop
        }
        slots.append(s); rebalance(); save(); post()
        return slots.count - 1
    }

    static func replace(_ i: Int, with c: Channel, game: Game?) {
        guard slots.indices.contains(i) else { add(c, game: game); return }
        slots[i].stop(); slots[i] = Slot(c, game: game ?? Library.games.first { $0.live(nowMs()) && $0.channels.contains(c) })
        rebalance(); save(); post()
    }

    static func remove(_ i: Int) {
        guard slots.indices.contains(i) else { return }
        slots[i].stop(); slots.remove(at: i)
        if active >= slots.count { active = Swift.max(0, slots.count - 1) } else if i < active { active -= 1 }
        rebalance(); save(); post()
    }

    static func select(_ i: Int) {
        guard slots.indices.contains(i), i != active || paused || slots[i].failed else { return }
        active = i; paused = false
        if slots[i].failed { slots[i].retryManually() }
        Haptic.tick()
        rebalance(); post()
    }

    static func flip(_ by: Int) {
        guard slots.count > 1 else { return }
        select((active + by + slots.count) % slots.count)
    }

    static func setPaused(_ p: Bool) {
        paused = p
        if p { current?.suspendPlayback() } else { current?.resume() }
        post()
    }

    static func closeAll() { slots.forEach { $0.stop() }; slots = []; active = 0; paused = false; save(); post() }

    /// Keep the selected stream available for PiP or background audio; release other picks immediately.
    private static var backgrounded = false
    static func enteredBackground(pip: Bool) {
        backgrounded = true; rebalance(); post()
    }
    static func enteredForeground() { backgrounded = false; rebalance(); post() }

    /// Sound only on the picked stream; background ones paused when the phone should save power.
    static func rebalance() {
        let limit = lean || backgrounded || UIApplication.shared.applicationState == .background ? 1 : Prefs.connectionLimit
        let allowed = PlaybackPolicy.allowed(count: slots.count, selected: active, limit: limit)
        for (i, s) in slots.enumerated() where !allowed.contains(i) { s.pause() }
        for (i, s) in slots.enumerated() {
            let on = i == active
            s.player.isMuted = !on
            s.player.currentItem?.preferredPeakBitRate = on ? (lowData ? 1_800_000 : 0) : 900_000
            if on { if paused { s.suspendPlayback() } else { s.resume(); s.player.currentItem?.preferredPeakBitRate = lowData ? 1_800_000 : 0 } }
            else if !allowed.contains(i) { continue }
            else { s.resume(); s.player.currentItem?.preferredPeakBitRate = 900_000 }
        }
    }

    private static func save() { Prefs.lastWatched = slots.map(\.channel.url) }

    // MARK: lock screen / AirPods / Control Center

    private static func remote() {
        let r = MPRemoteCommandCenter.shared()
        r.nextTrackCommand.addTarget { _ in flip(1); return .success }
        r.previousTrackCommand.addTarget { _ in flip(-1); return .success }
        r.playCommand.addTarget { _ in setPaused(false); return .success }
        r.pauseCommand.addTarget { _ in setPaused(true); return .success }
        r.togglePlayPauseCommand.addTarget { _ in setPaused(!paused); return .success }
        r.skipForwardCommand.isEnabled = false; r.skipBackwardCommand.isEnabled = false
    }

    static func nowPlaying() {
        guard let s = current else { MPNowPlayingInfoCenter.default().nowPlayingInfo = nil; return }
        var info: [String: Any] = [MPMediaItemPropertyTitle: s.game?.matchup ?? s.channel.name,
                                   MPNowPlayingInfoPropertyIsLiveStream: true,
                                   MPNowPlayingInfoPropertyPlaybackRate: paused ? 0.0 : 1.0]
        info[MPMediaItemPropertyArtist] = [s.game?.scoreLine, s.game?.statusText, s.channel.name].compactMap { $0 }.joined(separator: " · ")
        if slots.count > 1 { info[MPMediaItemPropertyAlbumTitle] = "Pick \(active + 1) of \(slots.count)" }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }
}
