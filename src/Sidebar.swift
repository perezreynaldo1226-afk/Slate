import AppKit

/// Left column: the Sports | TV switch, where to go, leagues with live counts, and what's warm.
final class Sidebar: NSView {
    weak var root: Root!
    private struct Row { let id: String; let title: String; let icon: String; let badge: String; let live: Bool }
    private var rows: [(NSRect, Row)] = []
    private var seg: [NSRect] = []
    private var settingsRect = NSRect.zero
    private var hover: String?

    override var isFlipped: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        for n in [Library.changed, Pool.poolChanged, Images.loaded] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.needsDisplay = true }
        }
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    static func sportIcon(_ sp: String) -> String {
        switch sp {
        case "NFL", "College Football", "Football": return "football"
        case "NBA", "College Basketball", "Basketball": return "basketball"
        case "NHL": return "hockey.puck"
        case "MLB": return "baseball"
        case "Soccer": return "soccerball"
        case "Fights": return "figure.boxing"
        case "Tennis": return "tennis.racket"
        case "Rugby": return "figure.rugby"
        case "Cricket": return "cricket.ball"
        default: return "sportscourt"
        }
    }
    static func sportName(_ sp: String) -> String { ["College Basketball": "College hoops", "Fights": "UFC · Boxing"][sp] ?? sp }

    private var items: [Row] {
        let now = nowMs(), g = Library.games.filter { !$0.replay }
        let slots = root.slots.compactMap { $0 }.count
        var watch = slots > 0 ? [Row(id: "watch", title: "Multiview", icon: "rectangle.split.2x2", badge: "\(slots)", live: false)] : []
        // only there while a bet is open, so it never clutters a quiet night
        if !DeVig.open.isEmpty { watch.append(Row(id: "bets", title: "My bets", icon: "dollarsign.circle", badge: "\(DeVig.open.count)", live: DeVig.anyLive)) }
        if root.mode == .tv {
            return [Row(id: "channels", title: "Channels", icon: "tv", badge: Playlist.channels.isEmpty ? "" : "\(Playlist.channels.count)", live: false),
                    Row(id: "guide", title: "Guide", icon: "list.bullet.rectangle", badge: "", live: false)] + watch
        }
        let live = g.filter { $0.live(now) }.count
        let later = g.filter { $0.start > now }.count
        var out = [Row(id: "tonight", title: "Tonight", icon: "dot.radiowaves.left.and.right", badge: live > 0 ? "\(live) LIVE" : "", live: live > 0),
                   Row(id: "upcoming", title: "Upcoming", icon: "calendar", badge: later > 0 ? "\(later)" : "", live: false)] + watch
        let sports = Games.sports(g, now)
        if !sports.isEmpty {
            out.append(Row(id: "-", title: "LEAGUES", icon: "", badge: "", live: false))
            for sp in sports {
                let n = g.filter { $0.sport == sp && ($0.live(now) || $0.start > now) }.count
                let l = g.filter { $0.sport == sp && $0.live(now) }.count
                if n > 0 { out.append(Row(id: "sport:" + sp, title: Sidebar.sportName(sp), icon: Sidebar.sportIcon(sp), badge: "\(n)", live: l > 0)) }
            }
        }
        return out
    }

    private func selected(_ id: String) -> Bool {
        if root.betsView.isOpen { return id == "bets" }
        switch root.screen {
        case .tonight: return root.sport == nil ? id == "tonight" : id == "sport:" + root.sport!
        case .upcoming: return id == "upcoming"
        case .channels: return id == "channels"
        case .guide: return id == "guide"
        }
    }

    override func draw(_ d: NSRect) {
        S.side.setFill(); bounds.fill()
        S.line.setFill(); NSRect(x: bounds.width - 1, y: 0, width: 1, height: bounds.height).fill()
        let W = bounds.width

        // Sports | TV
        let sr = NSRect(x: 14, y: 52, width: W - 28, height: 30)
        rr(sr, 8, S.bg)
        seg = [NSRect(x: sr.minX + 2, y: sr.minY + 2, width: sr.width / 2 - 2, height: 26),
               NSRect(x: sr.midX, y: sr.minY + 2, width: sr.width / 2 - 2, height: 26)]
        for (i, t) in ["Sports", "TV"].enumerated() {
            let on = (i == 0) == (root.mode == .sports)
            if on { rr(seg[i], 6, NSColor(argb: 0xFF2A2D35)) }
            text(t, S.f(13, .semibold), on ? S.ink : S.dim, NSRect(x: seg[i].minX, y: seg[i].minY + 5, width: seg[i].width, height: 17), align: .center)
        }

        rows = []
        var y: CGFloat = 98
        for r in items {
            if r.id == "-" {
                y += 12
                text(r.title, S.f(11, .bold), S.faint, NSRect(x: 22, y: y, width: W - 44, height: 14), kern: 0.8)
                y += 22
                continue
            }
            let box = NSRect(x: 10, y: y, width: W - 20, height: 30)
            rows.append((box, r))
            let on = selected(r.id)
            if on { rr(box, 9, S.accent.withAlphaComponent(0.18)); rr(NSRect(x: box.minX, y: box.minY + 6, width: 3, height: box.height - 12), 1.5, S.accent) } else if hover == r.id { rr(box, 7, NSColor.white.withAlphaComponent(0.05)) }
            if !r.icon.isEmpty { sym(r.icon, 13, on ? S.accent : S.dim, NSRect(x: box.minX + 10, y: box.minY + 7, width: 16, height: 16)) }
            var right = box.maxX - 10
            if !r.badge.isEmpty {
                let f = S.num(11, r.live ? .bold : .medium)
                let w = textWidth(r.badge, f)
                if r.live && r.id == "tonight" {
                    rr(NSRect(x: right - w - 12, y: box.minY + 7, width: w + 12, height: 17), 8.5, S.live.withAlphaComponent(0.16))
                    text(r.badge, f, S.live, NSRect(x: right - w - 6, y: box.minY + 9, width: w + 2, height: 14))
                    right -= w + 18
                } else {
                    if r.live { S.live.setFill(); NSBezierPath(ovalIn: NSRect(x: right - w - 11, y: box.midY - 3, width: 6, height: 6)).fill() }
                    text(r.badge, f, S.faint, NSRect(x: right - w, y: box.minY + 8, width: w + 2, height: 14))
                    right -= w + (r.live ? 18 : 8)
                }
            }
            text(r.title, S.f(13, on ? .semibold : .medium), on ? S.ink : S.ink2, NSRect(x: box.minX + 34, y: box.minY + 7, width: right - box.minX - 38, height: 17))
            y += 32
        }

        // bottom: what's warm, then Settings
        let H = bounds.height
        settingsRect = NSRect(x: 10, y: H - 44, width: W - 20, height: 30)
        if hover == "settings" { rr(settingsRect, 7, NSColor.white.withAlphaComponent(0.05)) }
        sym("gearshape", 13, S.dim, NSRect(x: 20, y: H - 37, width: 16, height: 16))
        text("Settings", S.f(13, .medium), S.ink2, NSRect(x: 44, y: H - 37, width: 100, height: 17))
        text("⌘,", S.f(11), S.faint, NSRect(x: W - 50, y: H - 36, width: 30, height: 15), align: .right)
        let cap = Pool.capacity, warm = Pool.warmCount
        if cap > 0, y < H - 110 {
            let top = H - 96
            text("ON DECK", S.f(11, .bold), S.faint, NSRect(x: 22, y: top, width: 120, height: 14), kern: 0.8)
            for i in 0..<max(cap, warm) {
                let r = NSRect(x: 22 + CGFloat(i) * 14, y: top + 22, width: 8, height: 8)
                if i < warm { S.amber.setFill(); NSBezierPath(ovalIn: r).fill() }
                else { S.faint.setStroke(); let p = NSBezierPath(ovalIn: r.insetBy(dx: 0.5, dy: 0.5)); p.lineWidth = 1; p.stroke() }
            }
            let msg = (warm == 0 ? "Nothing warm yet" : "\(warm) ready instantly") + "  ·  \(Pool.open) open"
            text(msg, S.f(11), S.dim, NSRect(x: 22, y: top + 36, width: W - 44, height: 15))
        }
    }

    private func at(_ e: NSEvent) -> NSPoint { convert(e.locationInWindow, from: nil) }

    override func mouseDown(with e: NSEvent) {
        let p = at(e)
        if seg.indices.contains(where: { seg[$0].contains(p) }), let i = seg.firstIndex(where: { $0.contains(p) }) {
            root.setMode(i == 0 ? .sports : .tv); return
        }
        if settingsRect.contains(p) {
            if let on = Logos.tap() { root.sheet.close(); root.toast(on ? "Logos on" : "Logos off"); return }
            root.settings(); return
        }
        guard let r = rows.first(where: { $0.0.contains(p) })?.1 else { return }
        switch r.id {
        case "tonight": root.sport = nil; root.show(.tonight)
        case "upcoming": root.show(.upcoming)
        case "channels": root.show(.channels)
        case "guide": root.show(.guide)
        case "watch": root.watchSlots()
        case "bets": root.showBets()
        default: if r.id.hasPrefix("sport:") { root.sport = String(r.id.dropFirst(6)); root.show(.tonight) }
        }
    }

    override func mouseMoved(with e: NSEvent) {
        let p = at(e)
        let h = settingsRect.contains(p) ? "settings" : rows.first(where: { $0.0.contains(p) })?.1.id
        if h != hover { hover = h; needsDisplay = true }
    }
    override func mouseExited(with e: NSEvent) { if hover != nil { hover = nil; needsDisplay = true } }
}
