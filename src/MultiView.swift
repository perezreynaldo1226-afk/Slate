import AppKit

/// The player. Up to 4 tiles: 1 big + the rest stacked on the right (same as DeVig TV on the Onn);
/// the big one is the one you hear, and moving to another makes it big. E toggles even 2×2.
final class MultiView: NSView {
    weak var root: Root!
    private(set) var tiles: [Tile] = []
    private(set) var focus = 0
    private var zoomed = false
    var zap: [Channel] = []               // single screen: ↑/↓ flips through these (a game's channels, the list you came from)
    var even = UserDefaults.standard.bool(forKey: "multi_even") {
        didSet { UserDefaults.standard.set(even, forKey: "multi_even"); relayout(animated: true) }
    }
    let picker = Picker()
    let info = InfoBar()
    private let note = NSTextField(labelWithString: "")
    private let controls = NSStackView()
    private let gameStrip = NSStackView()
    private var gameButtons: [NSButton] = []
    private var controlsHide: DispatchWorkItem?
    private var controlButtons: [NSButton] = []
    private var noteHide: DispatchWorkItem?
    private var infoHide: DispatchWorkItem?

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = S.bg.cgColor
        note.wantsLayer = true
        note.drawsBackground = true
        note.backgroundColor = NSColor(argb: 0xE01C1F25)
        note.textColor = .white
        note.font = S.f(13, .medium)
        note.alignment = .center
        note.isHidden = true
        note.layer?.cornerRadius = 9
        picker.isHidden = true
        picker.onPick = { [weak self] ch in self?.playInFocused(ch) }
        picker.onClose = { [weak self] in self?.window?.makeFirstResponder(self) }
        info.isHidden = true
        addSubview(info)
        addSubview(note)
        addSubview(picker)
        configureControls()
        configureGameStrip()
        Pool.inUse = { [weak self] in Set(self?.tiles.compactMap { $0.channel?.url } ?? []).union(MiniPlayer.shared.channel.map { [$0.url] } ?? []) }
        Pool.activeCount = { [weak self] in (self?.tiles.filter { $0.player?.currentItem != nil }.count ?? 0) + (MiniPlayer.shared.hasStream ? 1 : 0) }
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            guard let self, !self.isHidden else { return }
            self.tiles.forEach { $0.tick() }
            if !self.info.isHidden { self.updateInfo() }
            self.refreshGameStrip()
            self.nudge()
            self.nowPlaying()
        }
        let ta = NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self)
        addTrackingArea(ta)
    }
    required init?(coder: NSCoder) { fatalError() }

    private func configureGameStrip() {
        gameStrip.orientation = .horizontal; gameStrip.spacing = 8
        gameStrip.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        gameStrip.distribution = .fillEqually
        gameStrip.wantsLayer = true; gameStrip.layer?.backgroundColor = S.card.cgColor; gameStrip.layer?.cornerRadius = 12
        for i in 0..<4 {
            let b = NSButton(title: "", target: self, action: #selector(selectGame(_:)))
            b.tag = i; b.bezelStyle = .rounded; b.font = S.f(12, .semibold)
            b.cell?.truncatesLastVisibleLine = true
            gameButtons.append(b); gameStrip.addArrangedSubview(b)
        }
        addSubview(gameStrip, positioned: .below, relativeTo: picker)
        gameStrip.isHidden = true
    }
    @objc private func selectGame(_ sender: NSButton) { setFocus(sender.tag); window?.makeFirstResponder(self) }
    private var showsGameStrip: Bool { tiles.count > 1 && !zoomed && bounds.height >= 300 }
    private func refreshGameStrip() {
        gameStrip.isHidden = !showsGameStrip || !picker.isHidden
        for (i, b) in gameButtons.enumerated() {
            b.isHidden = !tiles.indices.contains(i)
            guard tiles.indices.contains(i) else { continue }
            let ch = tiles[i].channel
            let title = "\(i + 1) · " + (Library.scoreLine(on: ch) ?? ch?.name ?? "Empty screen")
            if b.title != title { b.title = title; b.toolTip = title }
            b.contentTintColor = i == focus ? S.accent : S.ink
            b.setAccessibilityLabel(title + (i == focus ? ", selected" : ""))
        }
    }

    private func configureControls() {
        controls.orientation = .horizontal; controls.spacing = 8
        controls.edgeInsets = NSEdgeInsets(top: 6, left: 8, bottom: 6, right: 8)
        controls.wantsLayer = true; controls.layer?.backgroundColor = NSColor.black.withAlphaComponent(0.82).cgColor
        controls.layer?.cornerRadius = 12
        let actions: [(String, String, Selector)] = [("Back", "chevron.left", #selector(controlBack)), ("Pause", "pause.fill", #selector(controlPause)), ("Sound", "speaker.wave.2.fill", #selector(controlSound)), ("Channel", "tv", #selector(controlChannel)), ("Add screen", "plus.rectangle", #selector(controlAdd)), ("Remove screen", "minus.rectangle", #selector(controlRemove)), ("Layout", "square.grid.2x2", #selector(controlLayout)), ("Full screen", "arrow.up.left.and.arrow.down.right", #selector(controlFull))]
        for (title, symbol, action) in actions {
            let button = NSButton(title: title, target: self, action: action)
            button.bezelStyle = .rounded; button.controlSize = .regular
            button.image = NSImage(systemSymbolName: symbol, accessibilityDescription: title)
            button.imagePosition = .imageOnly; button.toolTip = title; button.setAccessibilityLabel(title)
            button.widthAnchor.constraint(equalToConstant: 34).isActive = true
            controlButtons.append(button); controls.addArrangedSubview(button)
        }
        addSubview(controls, positioned: .below, relativeTo: picker)
        controls.isHidden = true
    }
    @objc private func controlBack() { root.closePlayer() }
    @objc private func controlPause() { togglePause(); revealControls() }
    @objc private func controlSound() { toggleMute(); revealControls() }
    @objc private func controlChannel() { openPicker() }
    @objc private func controlRemove() { if tiles.count > 1 { removeFocused(); revealControls() } }
    @objc private func controlAdd() { addScreen() }
    @objc private func controlLayout() { toggleEven(); revealControls() }
    @objc private func controlFull() { window?.toggleFullScreen(nil) }
    private func revealControls() {
        guard !tiles.isEmpty, picker.isHidden else { return }
        let paused = tiles.indices.contains(focus) && tiles[focus].paused
        if controlButtons.count == 8 {
            controlButtons[1].image = NSImage(systemSymbolName: paused ? "play.fill" : "pause.fill", accessibilityDescription: paused ? "Play" : "Pause")
            controlButtons[1].toolTip = paused ? "Play" : "Pause"; controlButtons[1].setAccessibilityLabel(paused ? "Play" : "Pause")
            controlButtons[2].image = NSImage(systemSymbolName: Tile.muteAll ? "speaker.slash.fill" : "speaker.wave.2.fill", accessibilityDescription: "Sound")
            controlButtons[4].isEnabled = tiles.count < 4
            controlButtons[5].isEnabled = tiles.count > 1
            controlButtons[6].isEnabled = tiles.count > 2
        }
        controls.isHidden = false
        controlsHide?.cancel()
        let task = DispatchWorkItem { [weak self] in self?.controls.isHidden = true }
        controlsHide = task
        DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: task)
    }

    // MARK: tiles

    var channels: [Channel] { tiles.compactMap(\.channel) }

    func load(_ chans: [Channel], focus f: Int = 0) {
        stopAll()
        for ch in chans.prefix(4) { addTile().play(ch) }
        if tiles.isEmpty { _ = addTile() }
        focus = min(max(0, f), tiles.count - 1)
        zoomed = false
        applyFocus()
        if tiles.count == 1 { flashInfo() }
        revealControls()
    }

    func stopAll() {
        MediaKeys.update(title: nil, channel: nil, paused: false)
        nudgedFor = ""
        for t in tiles { t.release(); t.removeFromSuperview() }
        tiles = []
        picker.isHidden = true
        info.isHidden = true
        controlsHide?.cancel(); controls.isHidden = true; gameStrip.isHidden = true
    }

    @discardableResult
    func addTile() -> Tile {
        let t = Tile(frame: .zero)
        addSubview(t, positioned: .below, relativeTo: info)
        tiles.append(t)
        relayout(animated: false)
        return t
    }

    func addScreen() {
        guard tiles.count < 4 else { show("4 screens is the most"); return }
        _ = addTile()
        focus = tiles.count - 1
        zoomed = false
        applyFocus()
        openPicker()
    }

    /// Pop the focused screen out into the floating mini player; the rest keep playing here.
    func popOut() {
        guard tiles.indices.contains(focus), let ch = tiles[focus].channel else { show("Nothing playing on this screen"); return }
        if tiles.count == 1 { root.closePlayer() } else { removeFocused() }
        MiniPlayer.shared.start(ch, root: root)
    }

    func removeFocused() {
        guard tiles.count > 1 else { root.closePlayer(); return }
        let t = tiles.remove(at: focus)
        t.release()
        t.removeFromSuperview()
        focus = min(focus, tiles.count - 1)
        zoomed = false
        applyFocus()
    }

    func playInFocused(_ ch: Channel) {
        if tiles.isEmpty { _ = addTile() }
        tiles[focus].play(ch)
        applyFocus()
        window?.makeFirstResponder(self)
        flashInfo()
    }

    // MARK: focus & layout

    private var bigMode: Bool { tiles.count >= 3 && !zoomed && !even }
    private var full: Bool { zoomed || tiles.count == 1 }

    func setFocus(_ i: Int) {
        guard !tiles.isEmpty else { return }
        focus = (i % tiles.count + tiles.count) % tiles.count
        applyFocus()
        if full { flashInfo() }
    }

    private func applyFocus() {
        for (i, t) in tiles.enumerated() {
            t.focused = i == focus && tiles.count > 1 && !zoomed
            t.ring = t.focused && !bigMode
            t.pinnedChip = bigMode && i != focus
            t.number = tiles.count > 1 ? i + 1 : 0
            t.heard = i == focus // sound follows where you move
            t.isHidden = zoomed && i != focus
            t.quiet = zoomed || tiles.count == 1
            t.big = i == focus && (full || bigMode)
            if tiles.count > 1 { t.showChip(i == focus ? 3 : 2) }
        }
        relayout(animated: true)
    }

    override func layout() {
        super.layout()
        relayout(animated: false)
    }

    private func relayout(animated: Bool) {
        let W = bounds.width, H = bounds.height - (showsGameStrip ? 48 : 0), n = tiles.count
        guard W > 0, H > 0 else { return }
        var frames: [NSRect] = []
        for i in 0..<n {
            var r: NSRect
            if zoomed || n == 1 {
                r = bounds
            } else if bigMode {
                let g: CGFloat = 12, smalls = CGFloat(n - 1)
                let bw = (W - 3 * g) * (n == 3 ? 0.66 : 0.72)
                if i == focus { r = NSRect(x: g, y: g, width: bw, height: max(0, H - 2 * g)) }
                else {
                    let k = CGFloat(((i - focus) % n + n) % n - 1) // the next one is on top
                    let sh = max(0, (H - (smalls + 1) * g) / smalls)
                    r = NSRect(x: bw + 2 * g, y: g + k * (sh + g), width: max(0, W - bw - 3 * g), height: sh)
                }
            } else if n == 2 {
                let g: CGFloat = 12, w = max(0, (W - 3 * g) / 2), h = min(w * 9 / 16, max(0, H - 2 * g))
                r = NSRect(x: g + CGFloat(i) * (w + g), y: (H - h) / 2, width: w, height: h)
            } else {
                let g: CGFloat = 12, w = (W - 3 * g) / 2, h = (H - 3 * g) / 2
                r = NSRect(x: g + CGFloat(i % 2) * (w + g), y: g + CGFloat(i / 2) * (h + g), width: w, height: h)
            }
            frames.append(r)
        }
        for t in tiles { t.layer?.cornerRadius = full ? 0 : 14 }
        if animated {
            NSAnimationContext.runAnimationGroup { ctx in
                ctx.duration = 0.18
                for (t, r) in zip(tiles, frames) { t.animator().frame = r }
            }
        } else {
            for (t, r) in zip(tiles, frames) { t.frame = r }
        }
        let pw = min(520, W * 0.45)
        picker.frame = NSRect(x: W - pw - 20, y: 20, width: pw, height: H - 40)
        info.frame = bounds
        gameStrip.frame = NSRect(x: 12, y: H + 4, width: max(0, W - 24), height: 36)
        refreshGameStrip()
        let cs = controls.fittingSize
        controls.frame = NSRect(x: max(0, (W - cs.width) / 2), y: 16, width: cs.width, height: cs.height)
        note.sizeToFit()
        let nw = note.frame.width + 48
        note.frame = NSRect(x: (W - nw) / 2, y: 40, width: nw, height: 30)
    }

    func show(_ text: String, secs: Double = 2.5) {
        note.stringValue = text
        note.isHidden = false
        relayout(animated: false)
        noteHide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.note.isHidden = true }
        noteHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    // MARK: sound, pause, media keys

    func toggleMute() {
        Tile.muteAll.toggle()
        for t in tiles where t.heard { t.heard = false; t.heard = true }
        show(Tile.muteAll ? "Muted  ·  M for sound" : "Sound on")
    }
    func togglePause() { setPaused(!(tiles.indices.contains(focus) && tiles[focus].paused)) }
    func setPaused(_ on: Bool) {
        guard tiles.indices.contains(focus) else { return }
        tiles[focus].setPaused(on)
        show(on ? "Paused  ·  P to resume" : "Playing")
        nowPlaying()
    }
    /// Next/previous media keys: next screen in a multiview, next channel on a single one.
    func mediaStep(_ d: Int) { if tiles.count > 1 { setFocus(focus + d) } else { zapStep(d) } }

    private func nowPlaying() {
        guard !isHidden, tiles.indices.contains(focus), let c = tiles[focus].channel else { return }
        MediaKeys.update(title: Library.scoreLine(on: c) ?? c.name, channel: c.name, paused: tiles[focus].paused)
    }

    // MARK: halftime nudge: your game stops, the best other one glows (it never switches for you)

    private var nudgedFor = ""
    private func nudge() {
        guard tiles.indices.contains(focus) else { return }
        let g = Library.liveGame(on: tiles[focus].channel)
        guard Breaks.on(g), let m = g?.match else {
            tiles.forEach { $0.glow = false }
            nudgedFor = ""
            return
        }
        let key = Scores.key(m) + Breaks.detail(m)
        if tiles.count > 1 {
            let others = tiles.indices.filter { $0 != focus }.compactMap { i in Library.liveGame(on: tiles[i].channel).map { (i, $0) } }
            let best = Breaks.best(others.map(\.1))
            for (i, og) in others { tiles[i].glow = best != nil && og === best }
            if let best, key != nudgedFor, let i = others.first(where: { $0.1 === best })?.0 {
                nudgedFor = key
                show("\(Breaks.detail(m)) here  ·  press \(i + 1) for \(Library.scoreLine(on: tiles[i].channel)?.components(separatedBy: "  ·  ").first ?? best.matchup)")
            }
        } else if key != nudgedFor {
            nudgedFor = key
            let now = nowMs()
            let live = Library.games.filter { $0.live(now) && !$0.replay && $0 !== g }
            if let b = Breaks.best(live), let c = b.channels.first {
                let line = Library.scoreLine(on: c)?.components(separatedBy: "  ·  ").first ?? b.matchup
                show("\(Breaks.detail(m)) here  ·  \(line) is on \(c.name)  ·  ⌘K", secs: 6)
            }
        }
    }

    // MARK: info bar (full screen)

    private func updateInfo() {
        guard full, focus < tiles.count else { info.isHidden = true; return }
        let t = tiles[focus]
        info.channel = t.channel
        info.matchup = Library.scoreLine(on: t.channel)
        info.game = Library.liveGame(on: t.channel)
        info.stats = t.channel == nil ? "" : t.statsLine
        info.dot = t.dotColor
        info.hint = tiles.count > 1 ? "⏎ back to all \(tiles.count)    C pick a channel" : (zap.count > 1 ? "↑ ↓ change channel    C pick a channel    Esc back" : "C pick a channel    Esc back")
        info.needsDisplay = true
    }

    func flashInfo(_ secs: Double = 5) {
        guard full else { info.isHidden = true; return }
        updateInfo()
        info.isHidden = false
        infoHide?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.info.isHidden = true }
        infoHide = w
        DispatchQueue.main.asyncAfter(deadline: .now() + secs, execute: w)
    }

    func toggleEven() {
        even.toggle()
        show(even ? "Even 2×2  ·  E for 1 big + 3" : "1 big + 3  ·  E for even 2×2")
    }

    func toggleZoom() {
        guard tiles.count > 1 else { flashInfo(); return }
        zoomed.toggle()
        applyFocus()
        if zoomed { flashInfo() } else { info.isHidden = true }
    }

    func openPicker() {
        controls.isHidden = true; controlsHide?.cancel(); gameStrip.isHidden = true
        picker.open(title: tiles.count > 1 ? "Screen \(focus + 1)" : "Pick a channel")
    }

    private func zapStep(_ d: Int) {
        guard focus < tiles.count, let cur = tiles[focus].channel, zap.count > 1 else { return }
        let i = zap.firstIndex(of: cur) ?? 0
        let n = (i + d + zap.count) % zap.count
        tiles[focus].play(zap[n])
        flashInfo()
        Pool.warmSoon(zap[(n + d + zap.count) % zap.count].url, after: 1.5)   // the next one in the same direction
    }

    // MARK: input (keyboard, Moonlight remote arrows/OK/Back, mouse)

    override func keyDown(with e: NSEvent) {
        let chars = e.charactersIgnoringModifiers?.lowercased() ?? ""
        switch e.keyCode {
        case 123, 126: if tiles.count == 1 { if e.keyCode == 126 { zapStep(-1) } else { flashInfo() } } else { move(-1, vertical: e.keyCode == 126) }; return
        case 124, 125: if tiles.count == 1 { if e.keyCode == 125 { zapStep(1) } else { flashInfo() } } else { move(1, vertical: e.keyCode == 125) }; return
        case 36, 76: toggleZoom(); return
        case 53, 51: if zoomed { toggleZoom() } else { root.closePlayer() }; return
        case 49: openPicker(); return
        default: break
        }
        switch chars {
        case "c": openPicker()
        case "e": toggleEven()
        case "a": addScreen()
        case "x": removeFocused()
        case "i": flashInfo()
        case "f": window?.toggleFullScreen(nil)
        case "m": toggleMute()
        case "v":
            guard Enhance.supported else { show("Enhance needs macOS 26"); break }
            Enhance.next()
            show(Enhance.state)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) { [weak self] in
                guard let self, self.tiles.indices.contains(self.focus) else { return }
                if self.full { self.flashInfo() } else { self.tiles[self.focus].showChip(5) }
            }
        case "p", "k": togglePause()
        case "j": if tiles.indices.contains(focus), !tiles[focus].skip(-10) { show("This channel doesn't keep anything to rewind") }
        case "l": if tiles.indices.contains(focus) { if tiles[focus].behindLive > 7 { tiles[focus].goLive() } }
        case "1", "2", "3", "4": if let i = Int(chars), i <= tiles.count { setFocus(i - 1) }
        default: super.keyDown(with: e)
        }
    }

    private func move(_ d: Int, vertical: Bool) {
        let n = tiles.count
        guard n > 1 else { return }
        if zoomed || bigMode || n < 3 { setFocus(focus + d); return } // next game becomes big
        // even 2×2: move on the grid
        var i = focus
        if vertical { i = focus + d * 2; if i < 0 || i >= n { return } }
        else { if (focus % 2 == 0 && d < 0) || (focus % 2 == 1 && d > 0) || focus + d >= n { return }; i = focus + d }
        setFocus(i)
    }

    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let i = tiles.firstIndex(where: { !$0.isHidden && $0.frame.contains(p) }) {
            if e.clickCount == 2 { if i != focus { setFocus(i) }; toggleZoom() }
            else if i != focus { setFocus(i) } else if full { flashInfo() }
        }
        window?.makeFirstResponder(self)
    }

    override func mouseMoved(with e: NSEvent) {
        if full { flashInfo(3) } else { tiles.forEach { $0.showChip(2.5) } }
        revealControls()
        wake()
    }

    // MARK: chrome fades: window buttons and cursor go away 2.5 s after the mouse stops, then it's just the game

    private var idle: DispatchWorkItem?
    private var chromeButtons: NSView? { window?.standardWindowButton(.closeButton)?.superview }
    func wake() {
        if chromeButtons?.alphaValue != 1 { NSAnimationContext.runAnimationGroup { $0.duration = 0.15; chromeButtons?.animator().alphaValue = 1 } }
        idle?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.isHidden else { return }
            NSAnimationContext.runAnimationGroup { $0.duration = 0.4; self.chromeButtons?.animator().alphaValue = 0 }
            if NSApp.isActive { NSCursor.setHiddenUntilMouseMoves(true) }
        }
        idle = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: w)
    }
    func restoreChrome() { idle?.cancel(); chromeButtons?.alphaValue = 1 }
}

/// Bottom info bar on a full-screen game, like the TV: logo, channel, LIVE + show, progress, up next; stats pill top-right.
final class InfoBar: NSView {
    var channel: Channel?
    var matchup: String?
    var game: Game?
    var stats = "", hint = "", dot = T.green
    override var isFlipped: Bool { true }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    override func draw(_ d: NSRect) {
        let s = max(0.6, min(bounds.width / 1280, bounds.height / 720))
        guard let ctx = NSGraphicsContext.current?.cgContext, let c = channel else { return }
        ctx.saveGState(); ctx.scaleBy(x: s, y: s)
        let W = bounds.width / s, H = bounds.height / s
        NSGradient(colors: [NSColor.black.withAlphaComponent(0), NSColor.black.withAlphaComponent(0.55), NSColor.black.withAlphaComponent(0.92)],
                   atLocations: [0, 0.45, 1], colorSpace: .deviceRGB)?
            .draw(from: NSPoint(x: 0, y: H - 320), to: NSPoint(x: 0, y: H), options: [.drawsAfterEndingLocation])
        if !stats.isEmpty {
            let w = textWidth(stats, T.f(17, .medium)) + 52
            let r = NSRect(x: W - w - 36, y: 32, width: w, height: 44)
            rr(r, 22, NSColor.black.withAlphaComponent(0.7))
            dot.setFill(); NSBezierPath(ovalIn: NSRect(x: r.minX + 18, y: r.midY - 4, width: 8, height: 8)).fill()
            text(stats, T.f(17, .medium), .white, NSRect(x: r.minX + 34, y: r.midY - 11, width: w - 40, height: 22))
        }
        let x0: CGFloat = 64, lw: CGFloat = 180, lh: CGFloat = 104
        if let g = game {
            let r = NSRect(x: x0, y: H - 48 - lh, width: lw, height: lh)
            rr(r, 18, S.card)
            teamMark(g.awayLogo, g.away, NSRect(x: r.minX + 12, y: r.midY - 28, width: 56, height: 56))
            teamMark(g.homeLogo, g.home, NSRect(x: r.maxX - 68, y: r.midY - 28, width: 56, height: 56))
            text("VS", T.f(13, .bold), T.dim, NSRect(x: r.midX - 20, y: r.midY - 9, width: 40, height: 18), align: .center)
        } else { logoBox(c, NSRect(x: x0, y: H - 48 - lh, width: lw, height: lh), radius: 22) }
        let x = x0 + lw + 30, w = max(100, W - x - 64)
        let now = nowMs()
        let nn = Library.epg.nowNext(c)
        var y = H - 190
        text(matchup ?? c.name, T.f(34, .bold), .white, NSRect(x: x, y: y, width: w, height: 44)); y += 50
        if let sh = nn?.now {
            rr(NSRect(x: x, y: y, width: 52, height: 26), 7, T.live)
            text("LIVE", T.f(14, .bold), .white, NSRect(x: x, y: y + 4, width: 52, height: 18), align: .center)
            text(game.map { $0.statusText + "  ·  " + c.name } ?? sh.title, T.f(22, .medium), .white, NSRect(x: x + 64, y: y, width: w - 64, height: 28)); y += 42
            let bw = min(400, w * 0.45)
            let p = CGFloat(now - sh.start) / CGFloat(max(1, sh.stop - sh.start))
            rr(NSRect(x: x, y: y + 6, width: bw, height: 5), 2.5, NSColor.white.withAlphaComponent(0.3))
            rr(NSRect(x: x, y: y + 6, width: bw * min(1, max(0, p)), height: 5), 2.5, S.accent)
            text(Fmt.range(sh.start, sh.stop) + "  ·  " + Fmt.left(sh.stop, now), T.f(17), T.ink.withAlphaComponent(0.85), NSRect(x: x + bw + 18, y: y - 4, width: w - bw - 18, height: 24))
            y += 28
        } else {
            text(c.group, T.f(18), T.dim, NSRect(x: x, y: y, width: w, height: 24)); y += 36
        }
        if let n = nn?.next {
            text("Up next  ·  " + Fmt.ampm(n.start) + "   " + n.title, T.f(17), T.ink.withAlphaComponent(0.75), NSRect(x: x, y: y, width: w, height: 22))
        }
        text(hint, T.f(13), T.ink.withAlphaComponent(0.7), NSRect(x: 64, y: H - 28, width: max(0, W - 128), height: 20), align: .right)
        ctx.restoreGState()
    }
}
