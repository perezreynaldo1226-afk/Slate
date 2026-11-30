import AppKit

/// One libvlc instance shared by all tiles; VLC decodes each tile with VideoToolbox (hardware).
enum VLC {
    static let inst: OpaquePointer = {
        setenv("VLC_PLUGIN_PATH", "/Applications/VLC.app/Contents/MacOS/plugins", 1)
        let args = ["--no-video-title-show", "--no-osd", "--no-snapshot-preview", ProcessInfo.processInfo.environment["VLC_VERBOSE"] != nil ? "-vv" : "--quiet",
                    "--no-stats", "--avcodec-hw=any"]
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        guard let i = libvlc_new(Int32(cargs.count), &cargs) else { fatalError("libvlc failed to start") }
        return i
    }()
}

/// A screen that plays one channel on its own. Changing its channel or losing its feed never touches the others.
final class Tile: NSView {
    private let mp: OpaquePointer
    private let video = NSView()
    private let chip = NSTextField(labelWithString: "")
    private let status = NSTextField(labelWithString: "")
    private(set) var channel: Channel?
    var heard = false { didSet { applyAudio(); restyle() } }
    var focused = false { didSet { restyle() } }
    private var retryAt: Date?
    private var playingSince: Date?
    private var chipHideAt = Date.distantPast

    override init(frame: NSRect) {
        mp = libvlc_media_player_new(VLC.inst)
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        layer?.cornerRadius = 6
        layer?.masksToBounds = true
        video.wantsLayer = true
        video.autoresizingMask = [.width, .height]
        addSubview(video)
        libvlc_media_player_set_nsobject(mp, Unmanaged.passUnretained(video).toOpaque())
        libvlc_video_set_key_input(mp, 0)
        libvlc_video_set_mouse_input(mp, 0)

        for l in [chip, status] {
            l.wantsLayer = true
            l.layer?.cornerRadius = 6
            l.drawsBackground = true
            l.isBezeled = false
            l.textColor = .white
            l.font = .systemFont(ofSize: 15, weight: .semibold)
            l.lineBreakMode = .byTruncatingTail
            addSubview(l)
        }
        chip.backgroundColor = NSColor.black.withAlphaComponent(0.6)
        status.backgroundColor = .clear
        status.alignment = .center
        status.font = .systemFont(ofSize: 18, weight: .medium)
        status.textColor = NSColor.white.withAlphaComponent(0.75)
        status.stringValue = "Press C to pick a channel"
    }
    required init?(coder: NSCoder) { fatalError() }

    override func layout() {
        super.layout()
        video.frame = bounds
        chip.sizeToFit()
        let cw = min(chip.frame.width + 16, bounds.width - 20)
        chip.frame = NSRect(x: 10, y: bounds.height - 34, width: cw, height: 24)
        status.frame = NSRect(x: 10, y: bounds.midY - 14, width: bounds.width - 20, height: 28)
    }

    func play(_ ch: Channel) {
        channel = ch
        retryAt = nil
        start()
        showChip(4)
    }

    private func start() {
        guard let ch = channel, let m = libvlc_media_new_location(VLC.inst, ch.url) else { return }
        libvlc_media_add_option(m, ":network-caching=1200")
        libvlc_media_add_option(m, ":http-reconnect")
        libvlc_media_player_set_media(mp, m)
        libvlc_media_release(m)
        libvlc_media_player_play(mp)
        playingSince = nil
        status.stringValue = "Loading \(ch.name)…"
        status.isHidden = false
        applyAudio()
    }

    func stop() {
        libvlc_media_player_stop(mp)
        channel = nil
        status.stringValue = "Press C to pick a channel"
        status.isHidden = false
        restyle()
    }

    func release() {
        libvlc_media_player_stop(mp)
        libvlc_media_player_release(mp)
    }

    private func applyAudio() {
        libvlc_audio_set_mute(mp, heard ? 0 : 1)
    }

    func showChip(_ secs: Double) {
        chipHideAt = max(chipHideAt, Date().addingTimeInterval(secs))
        restyle()
    }

    private func restyle() {
        let name = channel?.name ?? "Empty"
        chip.stringValue = (heard ? "🔊 " : "") + name
        chip.textColor = focused ? .black : .white
        chip.backgroundColor = focused ? NSColor.white.withAlphaComponent(0.92) : NSColor.black.withAlphaComponent(0.6)
        chip.isHidden = !(focused || Date() < chipHideAt) || channel == nil
        layer?.borderWidth = focused ? 3 : 0
        layer?.borderColor = NSColor.white.cgColor
        needsLayout = true
    }

    /// Called every second: re-applies mute (VLC forgets it when audio restarts), hides the chip,
    /// and retries only this tile when its feed dies.
    func tick() {
        guard channel != nil else { return }
        applyAudio()
        if !focused && Date() > chipHideAt && !chip.isHidden { restyle() }
        let st = libvlc_media_player_get_state(mp)
        if st == libvlc_Playing {
            if playingSince == nil { playingSince = Date() }
            status.isHidden = true
        } else if st == libvlc_Error || st == libvlc_Ended {
            if retryAt == nil {
                retryAt = Date().addingTimeInterval(2)
                status.stringValue = "Feed dropped · reconnecting…"
                status.isHidden = false
            } else if Date() > retryAt! {
                retryAt = nil
                start()
            }
        }
    }
}
