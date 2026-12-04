import AppKit
import AVFoundation

/// Picture in picture, Slate's own: a small floating window that stays above every app and Space,
/// keeps playing when you leave the player or switch apps, and snaps to the nearest screen corner.
/// It takes over the tile's stream (no second connection to the provider).
final class MiniPlayer: NSObject, NSWindowDelegate {
    static let shared = MiniPlayer()
    private var panel: NSPanel?
    private var player: AVPlayer?
    private(set) var channel: Channel?
    private let host = MiniView()
    private weak var root: Root?

    var hasStream: Bool { player?.currentItem != nil }
    var isOn: Bool { panel != nil }
    var windowNumber: Int? { panel?.windowNumber }

    func start(_ ch: Channel, root r: Root) {
        root = r
        stop()
        channel = ch
        let p = Pool.take(ch.url) ?? { Pool.makeRoom(for: ch.url); return Pool.make(ch.url) }()
        guard let p else { channel = nil; r.toast("Connection limit or invalid stream"); return }
        player = p
        p.isMuted = SelfTest.on
        p.currentItem?.preferredPeakBitRate = 0
        p?.currentItem?.preferredMaximumResolution = CGSize(width: 960, height: 540)
        p.play()

        let scr = NSScreen.main?.visibleFrame ?? NSRect(x: 0, y: 0, width: 1440, height: 900)
        let w: CGFloat = 400, h = w * 9 / 16
        let saved = UserDefaults.standard.string(forKey: "mini_frame").map(NSRectFromString)
        let frame = saved.flatMap { f in NSScreen.screens.contains { $0.visibleFrame.intersects(f) } ? f : nil }
            ?? NSRect(x: scr.maxX - w - 20, y: scr.minY + 20, width: w, height: h)
        let pn = NSPanel(contentRect: frame, styleMask: [.borderless, .nonactivatingPanel, .resizable], backing: .buffered, defer: false)
        pn.level = .floating
        pn.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary]
        pn.isMovableByWindowBackground = true
        pn.hasShadow = true
        pn.backgroundColor = .clear
        pn.isOpaque = false
        pn.contentAspectRatio = NSSize(width: 16, height: 9)
        pn.minSize = NSSize(width: 240, height: 135)
        pn.hidesOnDeactivate = false
        pn.delegate = self
        host.frame = NSRect(origin: .zero, size: frame.size)
        host.autoresizingMask = [.width, .height]
        host.mini = self
        host.attach(p, ch)
        pn.contentView = host
        pn.orderFrontRegardless()
        panel = pn
    }

    /// Back into Slate: the stream goes to the pool and the player picks it straight back up.
    func expand() {
        guard let ch = channel, let root else { return }
        stop()
        NSApp.activate(ignoringOtherApps: true)
        root.window?.makeKeyAndOrderFront(nil)
        root.watchAlone(ch, zap: Playlist.channels)
    }

    func stop() {
        guard let pn = panel else { return }
        UserDefaults.standard.set(NSStringFromRect(pn.frame), forKey: "mini_frame")
        host.attach(nil, nil)
        if let p = player, let ch = channel { p.isMuted = true; Pool.park(ch.url, p) }
        player = nil
        channel = nil
        pn.orderOut(nil)
        panel = nil
    }

    func toggleMute() { player?.isMuted.toggle(); host.muted = player?.isMuted ?? false }

    /// Let go of a drag: glide to the nearest corner.
    func windowDidMove(_ n: Notification) {
        NSObject.cancelPreviousPerformRequests(withTarget: self, selector: #selector(snap), object: nil)
        perform(#selector(snap), with: nil, afterDelay: 0.25)
    }
    @objc private func snap() {
        guard let pn = panel, NSEvent.pressedMouseButtons == 0, let scr = pn.screen?.visibleFrame else { return }
        let f = pn.frame, m: CGFloat = 20
        let x = f.midX < scr.midX ? scr.minX + m : scr.maxX - f.width - m
        let y = f.midY < scr.midY ? scr.minY + m : scr.maxY - f.height - m
        let to = NSRect(x: x, y: y, width: f.width, height: f.height)
        guard to != f else { return }
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.22; c.timingFunction = .init(name: .easeOut); pn.animator().setFrame(to, display: true) }
        UserDefaults.standard.set(NSStringFromRect(to), forKey: "mini_frame")
    }
}

/// The mini window's face: video, and on hover a soft scrim with close / back-to-Slate / sound and the score.
final class MiniView: NSView {
    weak var mini: MiniPlayer?
    private let video = NSView()
    private let layerV = AVPlayerLayer()
    private var hover = false { didSet { needsDisplay = true } }
    private var ch: Channel?
    var muted = false { didSet { needsDisplay = true } }
    private var timer: Timer?
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = 12
        layer?.masksToBounds = true
        layer?.backgroundColor = NSColor.black.cgColor
        layerV.videoGravity = .resizeAspect
        video.layer = layerV
        video.wantsLayer = true
        video.autoresizingMask = [.width, .height]
        addSubview(video)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    func attach(_ p: AVPlayer?, _ c: Channel?) {
        layerV.player = p
        ch = c
        muted = p?.isMuted ?? false
        timer?.invalidate()
        if p != nil { timer = Timer.scheduledTimer(withTimeInterval: 15, repeats: true) { [weak self] _ in self?.needsDisplay = true } }
    }

    override func layout() { super.layout(); video.frame = bounds }
    override func mouseEntered(with e: NSEvent) { hover = true }
    override func mouseExited(with e: NSEvent) { hover = false }

    private var closeR: NSRect { NSRect(x: 10, y: 10, width: 26, height: 26) }
    private var expandR: NSRect { NSRect(x: bounds.width - 36, y: 10, width: 26, height: 26) }
    private var muteR: NSRect { NSRect(x: bounds.width - 36, y: bounds.height - 36, width: 26, height: 26) }

    override func draw(_ d: NSRect) {
        // the score stays readable even without hovering
        let line = Library.scoreLine(on: ch)
        if hover || line != nil {
            let g = NSGradient(colors: [.clear, NSColor.black.withAlphaComponent(0.7)])
            g?.draw(in: NSRect(x: 0, y: bounds.height - 54, width: bounds.width, height: 54), angle: 90)
        }
        if let line { text(line, S.num(12, .semibold), .white, NSRect(x: 12, y: bounds.height - 26, width: bounds.width - 60, height: 16)) }
        else if hover, let ch { text(ch.name, S.f(12, .semibold), .white, NSRect(x: 12, y: bounds.height - 26, width: bounds.width - 60, height: 16)) }
        guard hover else { return }
        NSColor.black.withAlphaComponent(0.18).setFill(); NSRect(x: 0, y: 0, width: bounds.width, height: bounds.height - 54).fill()
        for (r, s) in [(closeR, "xmark"), (expandR, "arrow.up.left.and.arrow.down.right"), (muteR, muted ? "speaker.slash.fill" : "speaker.wave.2.fill")] {
            rr(r, 13, NSColor.black.withAlphaComponent(0.55))
            sym(s, 11, .white, r.insetBy(dx: 7, dy: 7), weight: .bold)
        }
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if closeR.contains(p) { mini?.stop(); return }
        if expandR.contains(p) || e.clickCount == 2 { mini?.expand(); return }
        if muteR.contains(p) { mini?.toggleMute(); return }
        window?.performDrag(with: e)
    }
}
