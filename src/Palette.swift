import AppKit

/// ⌘K: one box that jumps to any game, team, channel, sport or command.
/// ⏎ watches, ⌘⏎ adds to the multiview, esc closes. Empty box = live games, recent channels, commands.
final class PaletteView: NSView, NSTextFieldDelegate {
    enum Kind { case game(Game), channel(Channel), sport(String, Int), action(String, String, String?, () -> Void) }
    struct Row { let kind: Kind; let section: String }

    weak var root: Root!
    private let field = NSTextField()
    private var rows: [Row] = []
    private var sel = 0
    private var top = 0          // first visible row
    private var hover = -1
    private let rowH: CGFloat = 50, headH: CGFloat = 26, fieldH: CGFloat = 56, footH: CGFloat = 36
    private let maxVisible = 8

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        field.isBordered = false
        field.drawsBackground = false
        field.focusRingType = .none
        field.font = S.f(19)
        field.textColor = S.ink
        field.placeholderAttributedString = NSAttributedString(string: "Games, teams, channels, actions",
            attributes: [.foregroundColor: S.faint, .font: S.f(19)])
        field.delegate = self
        field.cell?.usesSingleLineMode = true
        field.cell?.isScrollable = true
        addSubview(field)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: open / close

    var isOpen: Bool { !isHidden }

    func open() {
        field.stringValue = ""
        rebuild()
        isHidden = false
        alphaValue = 0
        needsLayout = true
        layoutSubtreeIfNeeded()
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.12; animator().alphaValue = 1 }
        window?.makeFirstResponder(field)
    }

    func close(refocus: Bool = true) {
        guard !isHidden else { return }
        isHidden = true
        if refocus { root.refocus() }
    }

    // MARK: layout

    private var visible: Int { min(maxVisible, rows.count) }
    private var listH: CGFloat {
        guard !rows.isEmpty else { return 76 }
        var h: CGFloat = 8
        for i in top..<(top + visible) { h += rowH; if i == top || rows[i].section != rows[i - 1].section { h += headH } }
        return h + 6
    }
    private var card: NSRect {
        let w = min(660, bounds.width - 60)
        let h = fieldH + listH + footH
        return NSRect(x: (bounds.width - w) / 2, y: max(40, bounds.height * 0.14), width: w, height: h)
    }

    override func layout() {
        super.layout()
        let c = card
        field.frame = NSRect(x: c.minX + 50, y: c.minY + 16, width: c.width - 70, height: 26)
    }

    /// Row rects in view coordinates, with the section header above the first of each group.
    private func rowRects() -> [(Int, NSRect, String?)] {
        let c = card
        var y = c.minY + fieldH + 8
        var out: [(Int, NSRect, String?)] = []
        for i in top..<(top + visible) {
            var head: String?
            if i == top || rows[i].section != rows[i - 1].section { head = rows[i].section; y += headH }
            out.append((i, NSRect(x: c.minX + 8, y: y, width: c.width - 16, height: rowH), head))
            y += rowH
        }
        return out
    }

    // MARK: drawing

    override func draw(_ d: NSRect) {
        NSColor.black.withAlphaComponent(0.42).setFill(); bounds.fill()
        let c = card
        if let ctx = NSGraphicsContext.current?.cgContext {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 18), blur: 48, color: NSColor.black.withAlphaComponent(0.6).cgColor)
            rr(c, 14, S.card)
            ctx.restoreGState()
        }
        rrStroke(c, 14, NSColor(white: 1, alpha: 0.09), 1)
        sym("magnifyingglass", 17, S.dim, NSRect(x: c.minX + 18, y: c.minY + 19, width: 20, height: 20))
        NSColor(white: 1, alpha: 0.07).setFill()
        NSRect(x: c.minX, y: c.minY + fieldH, width: c.width, height: 1).fill()

        if rows.isEmpty {
            let q = field.stringValue
            text("Nothing matches “\(q)”", S.f(14), S.dim, NSRect(x: c.minX, y: c.minY + fieldH + 28, width: c.width, height: 20), align: .center)
        }
        for (i, r, head) in rowRects() {
            if let head {
                text(head.uppercased(), S.f(10.5, .semibold), S.faint, NSRect(x: r.minX + 12, y: r.minY - 19, width: 300, height: 14), kern: 0.8)
            }
            if i == sel { rr(r, 9, S.cardHi); rr(NSRect(x: r.minX, y: r.minY + 12, width: 3, height: r.height - 24), 1.5, S.amber) }
            else if i == hover { rr(r, 9, S.cardHi.withAlphaComponent(0.55)) }
            drawRow(rows[i].kind, r, selected: i == sel)
        }
        if rows.count > visible {
            // thin scroll hint
            let trackH = listH - 20, y0 = c.minY + fieldH + 10
            let h = max(24, trackH * CGFloat(visible) / CGFloat(rows.count))
            let y = y0 + (trackH - h) * CGFloat(top) / CGFloat(max(1, rows.count - visible))
            rr(NSRect(x: c.maxX - 6, y: y, width: 3, height: h), 1.5, NSColor(white: 1, alpha: 0.16))
        }

        // footer hints
        let fy = c.maxY - footH
        NSColor(white: 1, alpha: 0.07).setFill()
        NSRect(x: c.minX, y: fy, width: c.width, height: 1).fill()
        var x = c.minX + 16
        let hints: [(String, String)] = {
            guard rows.indices.contains(sel) else { return [("esc", "Close")] }
            switch rows[sel].kind {
            case .game, .channel: return [("⏎", root.player.isHidden ? "Watch" : "Put on this screen"), ("⌘⏎", "Add to multiview"), ("esc", "Close")]
            case .sport: return [("⏎", "Show games"), ("esc", "Close")]
            case .action: return [("⏎", "Run"), ("esc", "Close")]
            }
        }()
        for (k, t) in hints {
            let kw = textWidth(k, S.f(11, .semibold)) + 12
            rr(NSRect(x: x, y: fy + 9, width: kw, height: 19), 5, S.well)
            text(k, S.f(11, .semibold), S.ink2, NSRect(x: x, y: fy + 11, width: kw, height: 15), align: .center)
            x += kw + 6
            x += text(t, S.f(12), S.dim, NSRect(x: x, y: fy + 11, width: 200, height: 16)) + 16
        }
        text("\(rows.count) results", S.f(11.5), S.faint, NSRect(x: c.maxX - 166, y: fy + 11, width: 150, height: 16), align: .right)
    }

    private func drawRow(_ k: Kind, _ r: NSRect, selected: Bool) {
        let now = nowMs()
        let tx = r.minX + 66, tw = r.width - 66 - 150
        func titles(_ a: String, _ b: String?) {
            text(a, S.f(14.5, .semibold), S.ink, NSRect(x: tx, y: r.minY + (b == nil ? 15 : 7), width: tw, height: 19))
            if let b { text(b, S.f(12.5), S.dim, NSRect(x: tx, y: r.minY + 27, width: tw, height: 17)) }
        }
        switch k {
        case .game(let g):
            teamMark(g.awayLogo, g.away, NSRect(x: r.minX + 12, y: r.minY + 9, width: 24, height: 24))
            teamMark(g.homeLogo, g.home, NSRect(x: r.minX + 30, y: r.minY + 19, width: 24, height: 24))
            let live = g.live(now) && !g.replay
            var sub = g.league
            if let m = g.match, (m.live || m.done), !m.away.score.isEmpty {
                sub = "\(m.away.score) – \(m.home.score)  ·  \(m.detail)"
            } else if !live { sub = Fmt.ampm(g.kickoff) + "  ·  " + Fmt.startsIn(g.kickoff, now) }
            if let c = g.channels.first { sub += "  ·  " + c.name + (g.channels.count > 1 ? " +\(g.channels.count - 1)" : "") }
            titles(g.matchup, sub)
            if live { _ = label("LIVE", .white, S.live, at: NSPoint(x: r.maxX - 52, y: r.minY + 16), size: 10) }
            else if g.replay { _ = label("REPLAY", S.ink2, S.well, at: NSPoint(x: r.maxX - 66, y: r.minY + 16), size: 10) }
            else { text(Fmt.ampm(g.kickoff), S.num(12.5, .medium), S.dim, NSRect(x: r.maxX - 140, y: r.minY + 17, width: 128, height: 16), align: .right) }
        case .channel(let c):
            logoBox(c, NSRect(x: r.minX + 10, y: r.minY + 9, width: 46, height: 32), radius: 6, bg: S.well)
            let on = Library.scoreLine(on: c) ?? Library.epg.nowTitle(c) ?? c.group
            titles(c.name, on)
            if let i = root.slots.firstIndex(where: { $0 == c }) {
                let br = NSRect(x: r.maxX - 34, y: r.minY + 15, width: 20, height: 20)
                rr(br, 5, S.amber.withAlphaComponent(0.18))
                text("\(i + 1)", S.num(11.5, .bold), S.amber, NSRect(x: br.minX, y: br.minY + 3, width: 20, height: 15), align: .center)
            } else if Library.liveGame(on: c) != nil {
                _ = label("LIVE", .white, S.live, at: NSPoint(x: r.maxX - 52, y: r.minY + 16), size: 10)
            }
        case .sport(let sp, let n):
            let ir = NSRect(x: r.minX + 18, y: r.minY + 10, width: 30, height: 30)
            rr(ir, 8, S.well)
            sym(Sidebar.sportIcon(sp), 14, S.ink2, ir.insetBy(dx: 7, dy: 7))
            titles(Sidebar.sportName(sp), "\(n) game\(n == 1 ? "" : "s") today")
        case .action(let t, let icon, let key, _):
            let ir = NSRect(x: r.minX + 18, y: r.minY + 10, width: 30, height: 30)
            rr(ir, 8, S.well)
            sym(icon, 14, selected ? S.amber : S.ink2, ir.insetBy(dx: 7, dy: 7))
            titles(t, nil)
            if let key { text(key, S.f(12.5, .medium), S.faint, NSRect(x: r.maxX - 140, y: r.minY + 17, width: 126, height: 16), align: .right) }
        }
    }

    // MARK: results

    private static let recentKey = "recent_channels"
    static func remember(_ c: Channel) {
        var l = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
        l.removeAll { $0 == c.url }
        l.insert(c.url, at: 0)
        UserDefaults.standard.set(Array(l.prefix(8)), forKey: recentKey)
    }
    private static var recents: [Channel] {
        let urls = UserDefaults.standard.stringArray(forKey: recentKey) ?? []
        let byURL = Dictionary(Playlist.channels.map { ($0.url, $0) }, uniquingKeysWith: { a, _ in a })
        return urls.compactMap { byURL[$0] }
    }

    private func actions() -> [Kind] {
        guard let root else { return [] }
        var a: [Kind] = [
            .action("Tonight", "sportscourt", "⌘⇧T") { root.sport = nil; root.show(.tonight) },
            .action("Upcoming", "calendar", "⌘⇧U") { root.show(.upcoming) },
            .action("Channels", "tv", "⌘⇧C") { root.show(.channels) },
            .action("Guide", "list.bullet.rectangle", "⌘⇧G") { root.show(.guide) },
        ]
        if root.hasSlots {
            let n = root.slots.compactMap { $0 }.count
            a.insert(.action("Watch multiview (\(n))", "square.grid.2x2", "⌘4") { root.watchSlots() }, at: 0)
            a.append(.action("Clear multiview", "xmark.square", nil) { for i in 0..<4 { root.setSlot(i, nil) }; root.toast("Multiview cleared") })
        }
        if !DeVig.open.isEmpty { a.insert(.action("My bets (\(DeVig.open.count))", "dollarsign.circle", "⌘B") { root.showBets() }, at: 0) }
        if !root.player.isHidden { a.insert(.action("Pop out this screen (picture in picture)", "pip.enter", "⌘⇧P") { root.player.popOut() }, at: 0) }
        if MiniPlayer.shared.isOn { a.insert(.action("Close the mini player", "pip.exit", nil) { MiniPlayer.shared.stop() }, at: 0) }
        a += [
            .action(root.player.even ? "Multiview layout: 1 big + 3" : "Multiview layout: even 2×2", "rectangle.split.2x2", "⌘E") {
                root.player.toggleEven(); root.toast(root.player.even ? "Multiview: even 2×2" : "Multiview: 1 big + 3")
            },
            .action("Move to the next display (TV)", "display.2", "⌘D") { (NSApp.delegate as? AppDelegate)?.nextDisplay() },
            .action("Refresh channels", "arrow.clockwise", nil) {
                root.toast("Refreshing channels…"); Library.reloadPlaylist { root.toast("\(Playlist.channels.count) channels") }
            },
            .action("Reload the guide", "arrow.clockwise", nil) { root.toast("Loading the guide…"); Library.loadGuide() },
            .action("Settings", "gearshape", "⌘,") { root.settings() },
        ]
        return a
    }

    private func rebuild() {
        let q = field.stringValue.trimmingCharacters(in: .whitespaces).lowercased()
        let now = nowMs()
        let real = Set(Library.games.filter { !$0.replay && ($0.live(now) || $0.kickoff > now) }.map(\.matchup))
        // a replay is noise when the same matchup is live or still to come
        let games = Library.games.filter { ($0.live(now) || $0.kickoff > now) && !($0.replay && real.contains($0.matchup)) }
        var out: [Row] = []
        if q.isEmpty {
            let live = games.filter { $0.live(now) && !$0.replay }
                .sorted { ($0.match?.live == true ? 0 : 1, $0.kickoff) < ($1.match?.live == true ? 0 : 1, $1.kickoff) }
            out += live.prefix(5).map { Row(kind: .game($0), section: "Live now") }
            if live.isEmpty {
                out += games.filter { !$0.replay }.sorted { $0.kickoff < $1.kickoff }.prefix(4).map { Row(kind: .game($0), section: "Coming up") }
            }
            out += Self.recents.prefix(4).map { Row(kind: .channel($0), section: "Recent channels") }
            out += actions().map { Row(kind: $0, section: "Actions") }
        } else {
            let words = q.split(separator: " ").map(String.init)
            func score(_ hay: [String], _ boost: Int = 0) -> Int? {
                // every word must start a token (or sit inside one, for 3+ letters)
                var s = boost
                let joined = hay.joined(separator: " ")
                for w in words {
                    if hay.contains(where: { $0 == w }) { s += 30 }
                    else if hay.contains(where: { $0.hasPrefix(w) }) { s += 20 }
                    else if w.count >= 3 && joined.contains(w) { s += 6 }
                    else { return nil }
                }
                if joined.hasPrefix(q) { s += 25 }
                return s
            }
            func tokens(_ parts: [String?]) -> [String] {
                parts.compactMap { $0?.lowercased() }.flatMap { $0.split(whereSeparator: { !$0.isLetter && !$0.isNumber }).map(String.init) }
            }
            var scored: [(Int, Int, Row)] = []   // (score, order, row)
            var order = 0
            for g in games {
                let m = g.match
                let hay = tokens([g.away, g.home, g.league, g.sport, Sidebar.sportName(g.sport), m?.away.abbr, m?.home.abbr, m?.away.name, m?.home.name])
                let live = g.live(now) && !g.replay
                if let s = score(hay, (live ? 14 : 0) + (g.replay ? -10 : 0)) { scored.append((s + 8, order, Row(kind: .game(g), section: "Games"))); order += 1 }
            }
            let sports = Games.sports(Library.games, now)
            for sp in sports {
                let n = games.filter { $0.sport == sp }.count
                if n > 0, let s = score(tokens([sp, Sidebar.sportName(sp)])) { scored.append((s + 4, order, Row(kind: .sport(sp, n), section: "Sports"))); order += 1 }
            }
            for c in Playlist.channels {
                let hay = tokens([c.name, c.group])
                guard var s = score(hay) else {
                    // also find channels by what's on them ("monday night football")
                    if q.count >= 4, let t = Library.epg.nowTitle(c)?.lowercased(), t.contains(q) {
                        scored.append((2, order, Row(kind: .channel(c), section: "On now"))); order += 1
                    }
                    continue
                }
                if Library.liveGame(on: c) != nil { s += 4 }
                scored.append((s, order, Row(kind: .channel(c), section: "Channels"))); order += 1
            }
            for a in actions() {
                if case .action(let t, _, _, _) = a, let s = score(tokens([t])) { scored.append((s - 2, order, Row(kind: a, section: "Actions"))); order += 1 }
            }
            // group by section, sections ordered by their best hit; cap each section
            let caps = ["Games": 6, "Sports": 3, "Channels": 8, "On now": 5, "Actions": 4]
            var best: [String: Int] = [:]
            for (s, _, r) in scored { best[r.section] = max(best[r.section] ?? .min, s) }
            let sections = best.keys.sorted { (best[$0]!, $0) > (best[$1]!, $1) }
            for sec in sections {
                let l = scored.filter { $0.2.section == sec }.sorted { ($0.0, -$0.1) > ($1.0, -$1.1) }
                out += l.prefix(caps[sec] ?? 5).map(\.2)
            }
        }
        rows = out
        sel = 0; top = 0; hover = -1
        needsLayout = true
        needsDisplay = true
    }

    func controlTextDidChange(_ n: Notification) { rebuild() }
    /// For --shots: type a query without touching the keyboard.
    func type(_ q: String) { field.stringValue = q; field.currentEditor()?.selectedRange = NSRange(location: q.count, length: 0); rebuild() }

    func control(_ c: NSControl, textView: NSTextView, doCommandBy s: Selector) -> Bool {
        switch s {
        case #selector(NSResponder.moveDown(_:)): move(1); return true
        case #selector(NSResponder.moveUp(_:)): move(-1); return true
        case #selector(NSResponder.insertNewline(_:)):
            pick(sel, add: NSEvent.modifierFlags.contains(.command)); return true
        case #selector(NSResponder.cancelOperation(_:)): close(); return true
        default: return false
        }
    }

    // ⌘⏎ doesn't reach doCommandBy in every case
    override func performKeyEquivalent(with e: NSEvent) -> Bool {
        guard isOpen else { return false }
        if e.modifierFlags.contains(.command), e.keyCode == 36 || e.keyCode == 76 { pick(sel, add: true); return true }
        if e.modifierFlags.contains(.command), e.charactersIgnoringModifiers == "k" { close(); return true }
        return super.performKeyEquivalent(with: e)
    }

    private func move(_ d: Int) {
        guard !rows.isEmpty else { return }
        sel = (sel + d + rows.count) % rows.count
        if sel < top { top = sel }
        if sel >= top + maxVisible { top = sel - maxVisible + 1 }
        needsLayout = true
        needsDisplay = true
    }

    private func pick(_ i: Int, add: Bool) {
        guard rows.indices.contains(i), let root else { return }
        let k = rows[i].kind
        close(refocus: false)
        switch k {
        case .game(let g):
            if add { if let c = g.channels.first { root.addToSlot(c); root.toast("\(g.matchup) → multiview") } }
            else if !root.player.isHidden, let c = g.channels.first { root.player.playInFocused(c) }
            else { root.play(g) }
        case .channel(let c):
            if add { root.addToSlot(c); if root.slots.contains(where: { $0 == c }) { root.toast("\(c.name) → multiview") } }
            else if !root.player.isHidden { root.player.playInFocused(c) }
            else { root.watchAlone(c, zap: Playlist.channels) }
        case .sport(let sp, _):
            root.sport = sp; root.show(.tonight)
        case .action(_, _, _, let run):
            run()
        }
        root.refocus()
    }

    // MARK: mouse

    private func index(at p: NSPoint) -> Int? { rowRects().first { $0.1.contains(p) }?.0 }
    override func mouseMoved(with e: NSEvent) {
        let h = index(at: convert(e.locationInWindow, from: nil)) ?? -1
        if h != hover { hover = h; needsDisplay = true }
    }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let i = index(at: p) { pick(i, add: e.modifierFlags.contains(.command)) }
        else if !card.contains(p) { close() }
    }
    override func scrollWheel(with e: NSEvent) {
        guard rows.count > maxVisible else { return }
        let d = e.scrollingDeltaY > 2 ? -1 : e.scrollingDeltaY < -2 ? 1 : 0
        guard d != 0 else { return }
        top = max(0, min(rows.count - maxVisible, top + d))
        sel = max(top, min(top + maxVisible - 1, sel))
        needsLayout = true
        needsDisplay = true
    }
}
