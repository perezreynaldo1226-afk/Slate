import AppKit

/// A screen drawn on a virtual canvas at least 1280×720 points (the TV app's dp size), scaled to the window
/// like a TV picture. Subclasses draw in `paint` and get events in canvas points.
class Canvas: NSView {
    weak var root: Root!
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    /// Mac screens draw 1:1 in points; the TV-style screens still scale up like a TV picture.
    var native: Bool { false }
    var s: CGFloat { native ? 1 : max(0.5, min(bounds.width / 1280, bounds.height / 720)) }
    var VW: CGFloat { bounds.width / s }
    var VH: CGFloat { bounds.height / s }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        NotificationCenter.default.addObserver(forName: Images.loaded, object: nil, queue: .main) { [weak self] _ in self?.needsDisplay = true }
        NotificationCenter.default.addObserver(forName: Library.changed, object: nil, queue: .main) { [weak self] _ in self?.dataChanged() }
    }
    required init?(coder: NSCoder) { fatalError() }

    func dataChanged() { needsDisplay = true }
    func shown() {}
    func hidden() {}

    override func draw(_ dirty: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState()
        ctx.scaleBy(x: s, y: s)
        buttons = []
        paint(VW, VH)
        if press.active { rr(press.rect, press.radius, NSColor.black.withAlphaComponent(0.28)) }
        ctx.restoreGState()
    }

    /// Drawn buttons register here while painting; a click on one dips it for a moment.
    private var buttons: [(NSRect, CGFloat)] = []
    private var press = Press()
    func pressable(_ r: NSRect, _ radius: CGFloat = 8) { buttons.append((r, radius)) }
    private func pressAt(_ p: NSPoint) {
        guard let b = buttons.last(where: { $0.0.contains(p) }) else { return }
        press = Press(rect: b.0, radius: b.1, until: Date().addingTimeInterval(0.14))
        display()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.needsDisplay = true }
    }
    func paint(_ W: CGFloat, _ H: CGFloat) {}

    func pt(_ e: NSEvent) -> NSPoint { let p = convert(e.locationInWindow, from: nil); return NSPoint(x: p.x / s, y: p.y / s) }
    /// Canvas rect → view rect (for real controls such as the search field).
    func real(_ r: NSRect) -> NSRect { NSRect(x: r.minX * s, y: r.minY * s, width: r.width * s, height: r.height * s) }

    override func mouseDown(with e: NSEvent) { window?.makeFirstResponder(self); pressAt(pt(e)); click(pt(e), count: e.clickCount) }
    override func rightMouseDown(with e: NSEvent) { window?.makeFirstResponder(self); rightClick(pt(e)) }
    func click(_ p: NSPoint, count: Int) {}
    func rightClick(_ p: NSPoint) {}

    // shared pieces

    /// A pill button like the TV's top bar (white when focused). Returns its rect.
    @discardableResult
    func pill(_ title: String, right: CGFloat, y: CGFloat, focused: Bool, h: CGFloat = 34, size: CGFloat = 15, bg: NSColor = T.card) -> NSRect {
        let w = textWidth(title, T.f(size, .medium)) + 36
        let r = NSRect(x: right - w, y: y, width: w, height: h)
        let rr0 = focused ? r.insetBy(dx: -w * 0.03, dy: -h * 0.03) : r
        rr(rr0, rr0.height / 2, focused ? .white : bg)
        text(title, T.f(size, .medium), focused ? T.onFocus : T.ink, NSRect(x: r.minX, y: r.midY - size * 0.62, width: w, height: size * 1.4), align: .center)
        return r
    }

    func clock(right: CGFloat, y: CGFloat, size: CGFloat = 18) -> CGFloat {
        let c = Fmt.clock()
        let w = textWidth(c, T.f(size, .medium))
        text(c, T.f(size, .medium), T.ink, NSRect(x: right - w, y: y, width: w + 2, height: size * 1.4))
        return w
    }
}

/// Settings / options sheet: dark rounded dialog in the middle, white focused button (same as the TV's Sheet).
final class SheetView: NSView {
    struct Item { let title: String; let run: () -> Void }
    private var title = "", sub = ""
    private var items: [Item] = []
    private var focus = 0
    var onClose: (() -> Void)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private var s: CGFloat { max(0.5, min(bounds.width / 1280, bounds.height / 720)) }

    func open(_ t: String, _ sb: String, _ its: [Item]) {
        title = t; sub = sb; items = its; focus = 0
        isHidden = false
        needsDisplay = true
        window?.makeFirstResponder(self)
    }
    func close() { isHidden = true; onClose?() }

    private var box: NSRect {
        let W = bounds.width / s, H = bounds.height / s
        let h = 120 + CGFloat(items.count) * rowH
        return NSRect(x: (W - 600) / 2, y: max(20, (H - h) / 2), width: 600, height: h)
    }

    override func draw(_ d: NSRect) {
        NSColor.black.withAlphaComponent(0.62).setFill(); bounds.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.saveGState(); ctx.scaleBy(x: s, y: s)
        let b = box
        rr(b, 28, NSColor(argb: 0xF2161B26))
        rrStroke(b, 28, T.glass, 1)
        text(title, T.f(26, .bold), T.ink, NSRect(x: b.minX + 32, y: b.minY + 28, width: b.width - 64, height: 34))
        text(sub, T.f(15), T.dim, NSRect(x: b.minX + 32, y: b.minY + 64, width: b.width - 64, height: 22))
        for (i, it) in items.enumerated() {
            let r = row(i)
            rr(r, 16, i == focus ? .white : T.glass)
            let fs: CGFloat = items.count > 8 ? 16 : 18
            text(it.title, T.f(fs, .medium), i == focus ? T.onFocus : T.ink, NSRect(x: r.minX + 22, y: r.midY - fs * 0.68, width: r.width - 44, height: fs * 1.45))
        }
        ctx.restoreGState()
    }
    private var rowH: CGFloat { items.count > 8 ? 46 : 60 }
    private func row(_ i: Int) -> NSRect { NSRect(x: box.minX + 24, y: box.minY + 104 + CGFloat(i) * rowH, width: box.width - 48, height: rowH - 10) }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 125: focus = min(items.count - 1, focus + 1); needsDisplay = true
        case 126: focus = max(0, focus - 1); needsDisplay = true
        case 36, 76: pick(focus)
        case 53, 51: close()
        default: break
        }
    }
    private func pick(_ i: Int) {
        guard i >= 0, i < items.count else { return }
        let it = items[i]
        close()
        it.run()
    }
    override func mouseDown(with e: NSEvent) {
        let p0 = convert(e.locationInWindow, from: nil), p = NSPoint(x: p0.x / s, y: p0.y / s)
        if let i = items.indices.first(where: { row($0).contains(p) }) { pick(i) }
        else if !box.contains(p) { close() }
    }
    override func mouseMoved(with e: NSEvent) {
        let p0 = convert(e.locationInWindow, from: nil), p = NSPoint(x: p0.x / s, y: p0.y / s)
        if let i = items.indices.first(where: { row($0).contains(p) }), i != focus { focus = i; needsDisplay = true }
    }
}
