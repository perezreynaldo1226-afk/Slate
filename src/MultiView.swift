import AppKit

/// Up to 4 tiles. Default: 1 big + the rest stacked on the right (same as DeVig TV on the Onn);
/// the big one is the one you hear, and moving to another makes it big. E toggles even 2×2.
final class MultiView: NSView {
    private(set) var tiles: [Tile] = []
    private(set) var focus = 0
    private var zoomed = false
    var even = UserDefaults.standard.bool(forKey: "multi_even") {
        didSet { UserDefaults.standard.set(even, forKey: "multi_even"); relayout(animated: true) }
    }
    let picker = Picker()
    private let note = NSTextField(labelWithString: "")
    private var noteHide: DispatchWorkItem?

    override var acceptsFirstResponder: Bool { true }
    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = NSColor.black.cgColor
        note.wantsLayer = true
        note.drawsBackground = true
        note.backgroundColor = NSColor.black.withAlphaComponent(0.75)
        note.textColor = .white
        note.font = .systemFont(ofSize: 17, weight: .medium)
        note.alignment = .center
        note.isHidden = true
        note.layer?.cornerRadius = 8
        picker.isHidden = true
        picker.onPick = { [weak self] ch in self?.playInFocused(ch) }
        picker.onClose = { [weak self] in self?.window?.makeFirstResponder(self) }
        addSubview(note)
        addSubview(picker)
        Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
            self?.tiles.forEach { $0.tick() }
        }
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: tiles

    func restore() {
        let saved = UserDefaults.standard.stringArray(forKey: "tiles") ?? []
        let chans = saved.compactMap { u in Playlist.channels.first { $0.url == u } }
        if tiles.isEmpty {
            for ch in chans.prefix(4) { addTile().play(ch) }
            if tiles.isEmpty { _ = addTile() }
            focus = min(UserDefaults.standard.integer(forKey: "focus"), tiles.count - 1)
            applyFocus()
        }
    }

    @discardableResult
    func addTile() -> Tile {
        let t = Tile(frame: .zero)
        addSubview(t, positioned: .below, relativeTo: note)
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

    func removeFocused() {
        guard tiles.count > 1 else { tiles.first?.stop(); save(); return }
        let t = tiles.remove(at: focus)
        t.release()
        t.removeFromSuperview()
        focus = min(focus, tiles.count - 1)
        zoomed = false
        applyFocus()
        save()
    }

    private func playInFocused(_ ch: Channel) {
        if tiles.isEmpty { _ = addTile() }
        tiles[focus].play(ch)
        applyFocus()
        save()
        window?.makeFirstResponder(self)
    }

    func save() {
        UserDefaults.standard.set(tiles.compactMap { $0.channel?.url }, forKey: "tiles")
        UserDefaults.standard.set(focus, forKey: "focus")
    }

    // MARK: focus & layout

    private var bigMode: Bool { tiles.count >= 3 && !zoomed && !even }

    func setFocus(_ i: Int) {
        guard !tiles.isEmpty else { return }
        focus = (i % tiles.count + tiles.count) % tiles.count
        applyFocus()
        save()
    }

    private func applyFocus() {
        for (i, t) in tiles.enumerated() {
            t.focused = i == focus && tiles.count > 1 && !zoomed
            t.heard = i == focus // sound follows where you move
            t.isHidden = zoomed && i != focus
            if tiles.count > 1 { t.showChip(i == focus ? 4 : 2.5) }
        }
        relayout(animated: true)
    }

    override func layout() {
        super.layout()
        relayout(animated: false)
    }

    private func relayout(animated: Bool) {
        let W = bounds.width, H = bounds.height, n = tiles.count
        guard W > 0, H > 0 else { return }
        var frames: [NSRect] = []
        for i in 0..<n {
            var r: NSRect
            if zoomed || n == 1 {
                r = bounds
            } else if bigMode {
                let g: CGFloat = 6, smalls = CGFloat(n - 1)
                let bw = n == 3 ? W * 2 / 3 : W * 3 / 4
                if i == focus { r = NSRect(x: 0, y: 0, width: bw, height: H) }
                else {
                    let k = CGFloat(((i - focus) % n + n) % n - 1) // the next one is on top
                    let sh = (H - (smalls - 1) * g) / smalls
                    r = NSRect(x: bw + g, y: k * (sh + g), width: W - bw - g, height: sh)
                }
            } else if n == 2 {
                let g: CGFloat = 12, w = (W - 3 * g) / 2, h = w * 9 / 16
                r = NSRect(x: g + CGFloat(i) * (w + g), y: (H - h) / 2, width: w, height: h)
            } else {
                let g: CGFloat = 8, w = (W - 3 * g) / 2, h = (H - 3 * g) / 2
                r = NSRect(x: g + CGFloat(i % 2) * (w + g), y: g + CGFloat(i / 2) * (h + g), width: w, height: h)
            }
            frames.append(r)
        }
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
        note.sizeToFit()
        let nw = note.frame.width + 40
        note.frame = NSRect(x: (W - nw) / 2, y: H - 70, width: nw, height: 34)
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

    func toggleEven() {
        even.toggle()
        show(even ? "Even 2×2  ·  E for 1 big + 3" : "1 big + 3  ·  E for even 2×2")
    }

    func toggleZoom() {
        guard tiles.count > 1 else { return }
        zoomed.toggle()
        applyFocus()
    }

    func openPicker() {
        picker.open(title: tiles.count > 1 ? "Screen \(focus + 1)" : "Pick a channel")
    }

    // MARK: input (keyboard, Moonlight remote arrows/OK/Back, mouse)

    override func keyDown(with e: NSEvent) {
        let chars = e.charactersIgnoringModifiers?.lowercased() ?? ""
        switch e.keyCode {
        case 123, 126: move(-1, vertical: e.keyCode == 126); return   // left / up
        case 124, 125: move(1, vertical: e.keyCode == 125); return    // right / down
        case 36, 76: toggleZoom(); return                              // return = OK
        case 53: if zoomed { toggleZoom() } else if window?.styleMask.contains(.fullScreen) == true { window?.toggleFullScreen(nil) }; return
        case 49: openPicker(); return                                  // space
        default: break
        }
        switch chars {
        case "c": openPicker()
        case "e": toggleEven()
        case "a": addScreen()
        case "x": removeFocused()
        case "f": window?.toggleFullScreen(nil)
        case "1", "2", "3", "4": if let i = Int(chars), i <= tiles.count { setFocus(i - 1) }
        default: super.keyDown(with: e)
        }
    }

    private func move(_ d: Int, vertical: Bool) {
        let n = tiles.count
        guard n > 1 else { return }
        if zoomed { setFocus(focus + d); return }          // flip through games full screen
        if bigMode || n < 3 { setFocus(focus + d); return } // next game becomes big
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
            else if i != focus { setFocus(i) }
        }
        window?.makeFirstResponder(self)
    }
}
