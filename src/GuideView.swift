import AppKit

/// The guide: what's selected on top, a half-hour ruler with a red now-line, channel rows of programmes.
/// What's already over is dimmed, games carry an amber edge, and the group is a real pop-up menu.
final class GuideView: Canvas {
    override var native: Bool { true }
    private var chans: [Channel] = []
    private var row = 0, scrollY: CGFloat = 0
    private var cursor: Int64 = 0          // time the focus follows when moving up/down
    private var t0: Int64 = 0              // left edge of the grid
    private let pad: CGFloat = 32, headH: CGFloat = 78, chanW: CGFloat = 196, colW: CGFloat = 220, rowH: CGFloat = 52
    private let infoH: CGFloat = 96, rulerH: CGFloat = 26
    private var gridY: CGFloat { headH + infoH + rulerH }
    private var pxPerMs: CGFloat { colW / CGFloat(30 * 60_000) }
    private var groupRect = NSRect.zero, nowRect = NSRect.zero, watchRect = NSRect.zero
    private var keyboard = false
    var groupIndex = 0

    override func shown() {
        let all = ChannelsView.groupNames.count
        if groupIndex >= all { groupIndex = 0 }
        chans = groupIndex == 0 ? Playlist.channels : Playlist.groups[groupIndex - 1].channels
        jumpToNow()
        row = min(row, max(0, chans.count - 1))
        needsDisplay = true
    }
    override func dataChanged() { if chans.isEmpty { shown() } else { needsDisplay = true } }

    private func jumpToNow() {
        let now = nowMs()
        t0 = now - now % (30 * 60_000)
        cursor = now
    }

    private func shows(_ c: Channel) -> [Show] { Library.epg.shows(c) ?? [] }
    private func focusedShow() -> Show? {
        guard row < chans.count else { return nil }
        return shows(chans[row]).first { $0.start <= cursor && $0.stop > cursor }
    }
    /// A programme is a game when a game on that channel starts inside it ("NFL Football" 8:15 holds the 8:15 kickoff).
    private var gameStarts: [String: [Int64]] = [:]
    private func isGame(_ c: Channel, _ s: Show) -> Bool {
        (gameStarts[c.guideId ?? c.name] ?? []).contains { $0 >= s.start - 20 * 60_000 && $0 < s.stop - 10 * 60_000 }
    }

    override func paint(_ W: CGFloat, _ H: CGFloat) {
        S.bg.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()
        let now = nowMs()
        gameStarts = [:]
        for g in Library.games where !g.replay { for c in g.channels { gameStarts[c.guideId ?? c.name, default: []].append(g.kickoff) } }

        // header
        let tw = text("Guide", S.f(26, .heavy), S.ink, NSRect(x: pad, y: 28, width: 200, height: 34), kern: -0.4)
        text(Fmt.day(Date()), S.f(14, .medium), S.dim, NSRect(x: pad + tw + 12, y: 40, width: 220, height: 18))
        var right = W - pad
        let atNow = t0 <= now && now < t0 + 30 * 60_000
        let nw: CGFloat = 64
        nowRect = NSRect(x: right - nw, y: 30, width: nw, height: 30)
        rr(nowRect, 8, atNow ? S.well : S.amber)
        text("Now", S.f(13, .semibold), atNow ? S.dim : S.bg, NSRect(x: nowRect.minX, y: nowRect.minY + 7, width: nw, height: 17), align: .center)
        right = nowRect.minX - 10
        let gname = groupIndex == 0 ? "All channels" : Playlist.groups[groupIndex - 1].name
        let gw = min(240, textWidth(gname, S.f(13, .medium)) + 46)
        groupRect = NSRect(x: right - gw, y: 30, width: gw, height: 30)
        rr(groupRect, 8, S.well)
        text(gname, S.f(13, .medium), S.ink, NSRect(x: groupRect.minX + 12, y: groupRect.minY + 7, width: gw - 36, height: 17))
        sym("chevron.up.chevron.down", 10, S.dim, NSRect(x: groupRect.maxX - 22, y: groupRect.minY + 9, width: 12, height: 12))

        info(W, now)
        grid(W, H, now)
    }

    private func info(_ W: CGFloat, _ now: Int64) {
        watchRect = .zero
        guard row < chans.count else {
            text(Library.epg.isEmpty ? (Library.status.isEmpty ? "No guide loaded yet" : Library.status) : "No channels in this group",
                 S.f(14), S.dim, NSRect(x: pad, y: headH + 10, width: W - 2 * pad, height: 18))
            return
        }
        let c = chans[row]
        let y = headH
        logoBox(c, NSRect(x: pad, y: y + 4, width: 128, height: 72), radius: 10, bg: S.card)
        let x = pad + 148, w = W - x - pad - 120
        watchRect = NSRect(x: W - pad - 104, y: y + 24, width: 104, height: 32)
        if let s = focusedShow() ?? Library.epg.nowNext(c)?.now {
            let live = s.start <= now && s.stop > now
            text(c.name, S.f(12, .medium), S.dim, NSRect(x: x, y: y + 2, width: w, height: 16))
            text(s.title, S.f(19, .bold), S.ink, NSRect(x: x, y: y + 20, width: w, height: 25))
            var lx = x
            if live { lx += label("LIVE", .white, S.live, at: NSPoint(x: x, y: y + 50), size: 10) + 8 }
            if isGame(c, s) { lx += label("GAME", S.bg, S.amber, at: NSPoint(x: lx, y: y + 50), size: 10) + 8 }
            let when = Fmt.range(s.start, s.stop) + "  ·  " + (live ? Fmt.left(s.stop, now) : Fmt.startsIn(s.start, now))
            text(when, S.f(12), S.dim, NSRect(x: lx, y: y + 52, width: w - (lx - x), height: 16))
            if let d = s.desc { text(d, S.f(12), S.faint, NSRect(x: x, y: y + 72, width: w, height: 16)) }
            let later = s.start > now
            rr(watchRect, 8, later ? S.well : S.ink)
            text(later ? "Options" : "Watch", S.f(13, .semibold), later ? S.ink : S.bg,
                 NSRect(x: watchRect.minX, y: watchRect.minY + 8, width: watchRect.width, height: 17), align: .center)
        } else {
            text(c.name, S.f(19, .bold), S.ink, NSRect(x: x, y: y + 20, width: w, height: 25))
            text("No guide info for this channel", S.f(12), S.dim, NSRect(x: x, y: y + 52, width: w, height: 16))
            rr(watchRect, 8, S.ink)
            text("Watch", S.f(13, .semibold), S.bg, NSRect(x: watchRect.minX, y: watchRect.minY + 8, width: watchRect.width, height: 17), align: .center)
        }
    }

    private func grid(_ W: CGFloat, _ H: CGFloat, _ now: Int64) {
        let gx = pad + chanW + 8, gw = W - gx - pad
        let ry = headH + infoH
        S.line.setFill(); NSRect(x: pad, y: ry - 8, width: W - 2 * pad, height: 1).fill()
        // ruler
        var t = t0
        while CGFloat(t - t0) * pxPerMs < gw {
            let x = gx + CGFloat(t - t0) * pxPerMs
            S.line.setFill(); NSRect(x: x, y: ry + 4, width: 1, height: 12).fill()
            text(Fmt.ampm(t), S.num(11, .medium), S.dim, NSRect(x: x + 6, y: ry + 3, width: colW - 10, height: 15))
            t += 30 * 60_000
        }
        // rows
        let nowX = gx + CGFloat(now - t0) * pxPerMs
        NSGraphicsContext.saveGraphicsState()
        NSRect(x: 0, y: gridY, width: W, height: H - gridY).clip()
        let first = max(0, Int(scrollY / rowH)), last = min(chans.count, first + Int((H - gridY) / rowH) + 2)
        if first < last { for i in first..<last {
            let c = chans[i]
            let y = gridY + CGFloat(i) * rowH - scrollY
            let cr = NSRect(x: pad - 8, y: y, width: chanW + 8, height: rowH - 4)
            if i == row { rr(cr, 8, S.card) }
            logoBox(c, NSRect(x: cr.minX + 6, y: cr.minY + 6, width: 60, height: cr.height - 12), radius: 6, bg: S.well)
            text(c.name, S.f(12, i == row ? .semibold : .medium), i == row ? S.ink : S.ink2, NSRect(x: cr.minX + 76, y: cr.midY - 8, width: cr.width - 82, height: 16))
            let ss = shows(c)
            if ss.isEmpty {
                let r = NSRect(x: gx, y: y, width: gw, height: rowH - 4)
                rr(r, 6, S.card)
                text("No guide info", S.f(12), S.faint, NSRect(x: r.minX + 12, y: r.midY - 8, width: 200, height: 16))
                if i == row && keyboard { rrStroke(r.insetBy(dx: 0.75, dy: 0.75), 6, S.accent, 1.5) }
                continue
            }
            for s in ss {
                let x0 = gx + CGFloat(s.start - t0) * pxPerMs, x1 = gx + CGFloat(s.stop - t0) * pxPerMs
                if x1 < gx || x0 > gx + gw { continue }
                let r = NSRect(x: max(gx, x0) + 1.5, y: y, width: min(gx + gw, x1) - max(gx, x0) - 3, height: rowH - 4)
                if r.width < 4 { continue }
                let live = s.start <= now && s.stop > now, over = s.stop <= now
                let f = i == row && s.start <= cursor && s.stop > cursor
                rr(r, 6, f ? S.cardHi : live ? S.card.blended(withFraction: 0.35, of: S.cardHi)! : S.card)
                NSGraphicsContext.saveGraphicsState()
                NSBezierPath(roundedRect: r, xRadius: 6, yRadius: 6).addClip()
                // the part already played is a shade darker, behind the text
                if live { S.bg.withAlphaComponent(0.35).setFill(); NSRect(x: r.minX, y: r.minY, width: nowX - r.minX, height: r.height).fill() }
                if isGame(c, s) { S.amber.setFill(); NSRect(x: r.minX, y: r.minY, width: 3, height: r.height).fill() }
                NSGraphicsContext.restoreGraphicsState()
                let ink = over ? S.faint : (f ? S.ink : S.ink2)
                if r.width > 24 {
                    text(s.title, S.f(12, .semibold), ink, NSRect(x: r.minX + 10, y: r.minY + 9, width: r.width - 16, height: 16))
                    text(live ? Fmt.left(s.stop, now) : Fmt.ampm(s.start), S.f(11), S.faint, NSRect(x: r.minX + 10, y: r.minY + 27, width: r.width - 16, height: 14))
                }
                if f && keyboard { rrStroke(r.insetBy(dx: 0.75, dy: 0.75), 6, S.accent, 1.5) }
            }
        } }
        NSGraphicsContext.restoreGraphicsState()
        let nx = nowX
        // now line
        if nx >= gx && nx <= gx + gw {
            S.live.setFill()
            NSRect(x: nx - 0.75, y: ry + 18, width: 1.5, height: H - ry - 18).fill()
            NSBezierPath(ovalIn: NSRect(x: nx - 4, y: ry + 14, width: 8, height: 8)).fill()
        }
    }

    // MARK: input

    private func keepVisible() {
        let visH = VH - gridY
        let y = CGFloat(row) * rowH
        if y < scrollY { scrollY = y }
        if y + rowH > scrollY + visH { scrollY = y + rowH - visH }
        let gw = VW - (pad + chanW + 8) - pad
        let span = Int64(gw / pxPerMs)
        let now = nowMs(), floorNow = now - now % (30 * 60_000)
        while cursor < t0 && t0 > floorNow { t0 -= 30 * 60_000 }
        while cursor > t0 + span - 15 * 60_000 { t0 += 30 * 60_000 }
    }

    private func step(_ d: Int) {
        guard row < chans.count else { return }
        let ss = shows(chans[row])
        let now = nowMs()
        if let i = ss.firstIndex(where: { $0.start <= cursor && $0.stop > cursor }) {
            let j = i + d
            if j >= 0 && j < ss.count { cursor = max(now, ss[j].start) + (d < 0 && ss[j].start < now ? 0 : 60_000) }
        } else if d > 0, let n = ss.first(where: { $0.start > cursor }) { cursor = n.start + 60_000 }
        else { cursor = max(now, cursor + Int64(d) * 30 * 60_000) }
    }

    override func keyDown(with e: NSEvent) {
        let arrow = [123, 124, 125, 126].contains(Int(e.keyCode))
        if arrow && !keyboard { keyboard = true; needsDisplay = true; return }
        switch e.keyCode {
        case 126: row = max(0, row - 1)
        case 125: row = min(chans.count - 1, row + 1)
        case 123: step(-1)
        case 124: step(1)
        case 116: row = max(0, row - 8)          // page up
        case 121: row = min(chans.count - 1, row + 8)
        case 115: row = 0                        // home
        case 36, 76: activate()
        case 53, 51: root.back()
        default:
            let k = e.charactersIgnoringModifiers?.lowercased()
            if k == "m", row < chans.count { root.channelOptions(chans[row], zap: chans) }
            else if k == "n" { jumpToNow(); needsDisplay = true }
            else { super.keyDown(with: e) }
            return
        }
        keepVisible(); needsDisplay = true
    }

    private func activate() {
        guard row < chans.count else { return }
        let c = chans[row], now = nowMs()
        if let s = focusedShow(), s.start > now { root.channelOptions(c, zap: chans, show: s) }
        else { root.watchAlone(c, zap: chans) }
    }

    private func hit(_ p: NSPoint) -> (Int, Int64)? {
        guard p.y >= gridY else { return nil }
        let i = Int((p.y - gridY + scrollY) / rowH)
        guard i < chans.count else { return nil }
        let gx = pad + chanW + 8
        let t = p.x > gx ? t0 + Int64((p.x - gx) / pxPerMs) : max(nowMs(), cursor)
        return (i, max(nowMs(), t))
    }

    private func groupMenu() {
        let m = NSMenu()
        for (i, (name, n)) in ChannelsView.groupNames.enumerated() {
            let it = NSMenuItem(title: "\(name)  (\(n))", action: nil, keyEquivalent: "")
            it.state = i == groupIndex ? .on : .off
            let a = MenuAction { [weak self] in
                guard let self else { return }
                self.groupIndex = i; self.root.guideGroup = i; self.row = 0; self.scrollY = 0; self.shown()
            }
            it.target = a; it.action = #selector(MenuAction.go); it.representedObject = a
            m.addItem(it)
        }
        m.popUp(positioning: nil, at: NSPoint(x: groupRect.minX, y: groupRect.maxY + 4), in: self)
    }

    override func click(_ p: NSPoint, count: Int) {
        keyboard = false
        if groupRect.contains(p) { groupMenu(); return }
        if nowRect.contains(p) { jumpToNow(); needsDisplay = true; return }
        if watchRect.contains(p) { activate(); return }
        if p.y < headH { window?.performDrag(with: NSApp.currentEvent!); return }
        guard let (i, t) = hit(p) else { return }
        row = i; cursor = t; needsDisplay = true
        if count >= 2 { activate() }
    }
    override func rightClick(_ p: NSPoint) {
        guard let (i, t) = hit(p) else { return }
        row = i; cursor = t; needsDisplay = true
        root.channelOptions(chans[i], zap: chans, show: focusedShow())
    }

    override func scrollWheel(with e: NSEvent) {
        let k: CGFloat = e.hasPreciseScrollingDeltas ? 1 : 12
        if abs(e.scrollingDeltaX) > abs(e.scrollingDeltaY) {
            let dt = Int64(-e.scrollingDeltaX * k / pxPerMs)
            let now = nowMs()
            t0 = max(now - now % (30 * 60_000), t0 + dt)
        } else {
            scrollY = min(max(0, CGFloat(chans.count) * rowH - (VH - gridY)), max(0, scrollY - e.scrollingDeltaY * k))
        }
        needsDisplay = true
    }
}
