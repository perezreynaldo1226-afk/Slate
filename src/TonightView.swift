import AppKit
import AVFoundation

/// Muted live picture for previews. Fades in only once the stream is actually moving, so you never see a black box.
final class VideoView: NSView {
    let pl = AVPlayerLayer()
    override init(frame: NSRect) {
        super.init(frame: frame)
        pl.videoGravity = .resizeAspectFill
        pl.backgroundColor = NSColor.clear.cgColor
        pl.opacity = 0
        pl.masksToBounds = true
        layer = pl
        wantsLayer = true
    }
    required init?(coder: NSCoder) { fatalError() }
    override func hitTest(_ p: NSPoint) -> NSView? { nil }

    func attach(_ p: AVPlayer?) {
        guard pl.player !== p else { return }
        pl.player = p
        pl.opacity = 0
    }
    var moving: Bool { pl.player?.timeControlStatus == .playing && pl.isReadyForDisplay }

    /// Hover scrub marker: where you are in the last few seconds (nil hides it).
    private let line = CALayer(), backTag = CATextLayer()
    func mark(_ f: CGFloat?, back: Int = 0) {
        CATransaction.begin(); CATransaction.setDisableActions(true)
        if line.superlayer == nil {
            line.backgroundColor = S.amber.cgColor
            backTag.fontSize = 11; backTag.font = S.f(11, .bold); backTag.alignmentMode = .center
            backTag.foregroundColor = NSColor.black.cgColor; backTag.backgroundColor = S.amber.cgColor; backTag.cornerRadius = 4
            backTag.contentsScale = 2
            pl.addSublayer(line); pl.addSublayer(backTag)
        }
        line.isHidden = f == nil; backTag.isHidden = f == nil
        if let f {
            let x = bounds.width * f
            line.frame = NSRect(x: x - 1, y: 0, width: 2, height: bounds.height)
            backTag.string = back <= 1 ? "LIVE" : "−\(back)s"
            let w: CGFloat = back <= 1 ? 38 : 34
            backTag.frame = NSRect(x: min(max(4, x - w / 2), bounds.width - w - 4), y: 6, width: w, height: 16)
        }
        CATransaction.commit()
    }
    func update() {
        let want: Float = moving ? 1 : 0
        guard pl.opacity != want else { return }
        let a = CABasicAnimation(keyPath: "opacity")
        a.fromValue = pl.opacity; a.toValue = want; a.duration = want == 1 ? 0.35 : 0.12
        pl.add(a, forKey: "fade")
        pl.opacity = want
    }
}

final class FlippedView: NSView { override var isFlipped: Bool { true } }

/// Sports mode. Tonight: a big muted live preview of the best game right now, the close games beside it,
/// then every live game and what's on later as cards. Upcoming: later games by day. Both can be one league.
final class TonightView: Canvas {
    override var native: Bool { true }
    var upcoming = false
    var sport: String?

    private enum Kind { case hero, row, card }
    private struct Spot { let kind: Kind; let game: Game; let r: NSRect }   // r: content coords (0 = just under the header)
    private var spots: [Spot] = []
    private var labels: [(String, NSPoint)] = []
    private var contentH: CGFloat = 0
    private var scrollY: CGFloat = 0
    private var focus = 0
    private var hoverIdx: Int?
    private var keyNav = false
    private var empty: (String, String, String?)?    // title, line, button
    private var emptyButton = NSRect.zero

    private let pad: CGFloat = 32, headH: CGFloat = 78
    private let body = FlippedView()
    private let heroVideo = VideoView(), heroInk = Paint(), hoverVideo = VideoView()
    private var timer: Timer?
    private var searchRect = NSRect.zero, watchRect = NSRect.zero

    override init(frame: NSRect) {
        super.init(frame: frame)
        body.wantsLayer = true
        body.layer?.masksToBounds = true
        heroVideo.pl.cornerRadius = 14
        hoverVideo.pl.cornerRadius = 10
        for v in [heroVideo, heroInk, hoverVideo] as [NSView] { body.addSubview(v) }
        heroInk.paint = { [weak self] b in self?.heroOverlay(b) }
        addSubview(body)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
        NotificationCenter.default.addObserver(forName: Scores.ticked, object: nil, queue: .main) { [weak self] _ in self?.animateTicks() }
    }
    required init?(coder: NSCoder) { fatalError() }

    private var title: String { upcoming ? "Upcoming" : sport.map(Sidebar.sportName) ?? "Tonight" }
    private var hero: Game? { spots.first { $0.kind == .hero }?.game }

    override func shown() {
        scrollY = 0
        hoverIdx = nil
        rebuild()
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in self?.tickVideo() }
    }
    override func hidden() {
        timer?.invalidate(); timer = nil
        heroVideo.attach(nil); hoverVideo.attach(nil)
        Pool.pinned = nil
    }
    override func dataChanged() { if !isHidden { rebuild() } }
    override func layout() { super.layout(); rebuild() }

    // MARK: layout

    private func rebuild() {
        let keep = spots.indices.contains(focus) ? spots[focus].game : nil
        let W = bounds.width, cw = W - 2 * pad, now = nowMs()
        var out: [Spot] = [], lab: [(String, NSPoint)] = []
        var y: CGFloat = 6
        let all = Library.games.filter { sport == nil || $0.sport == sport }

        func grid(_ t: String, _ list: [Game]) {
            guard !list.isEmpty else { return }
            lab.append((t, NSPoint(x: pad, y: y)))
            y += 28
            let gap: CGFloat = 16
            let cols = max(2, Int((cw + gap) / (240 + gap)))
            let w = (cw - gap * CGFloat(cols - 1)) / CGFloat(cols), h = w * 9 / 16 + 58
            for (i, g) in list.enumerated() {
                out.append(Spot(kind: .card, game: g, r: NSRect(x: pad + CGFloat(i % cols) * (w + gap), y: y + CGFloat(i / cols) * (h + gap), width: w, height: h)))
            }
            y += CGFloat((list.count + cols - 1) / cols) * (h + gap) + 20
        }

        if upcoming {
            let later = all.filter { $0.start > now && !$0.replay }.sorted { $0.kickoff < $1.kickoff }
            let cal = Calendar.current
            var days: [(String, [Game])] = []
            for g in later {
                let d = Date(timeIntervalSince1970: Double(g.kickoff) / 1000)
                let name = cal.isDateInToday(d) ? "TODAY" : cal.isDateInTomorrow(d) ? "TOMORROW" : Fmt.day(d).uppercased()
                if days.last?.0 == name { days[days.count - 1].1.append(g) } else { days.append((name, [g])) }
            }
            for (d, l) in days { grid(d, l) }
        } else {
            let live = all.filter { $0.live(now) && !$0.replay }.sorted { a, b in
                let ea = Scores.excitement(a), eb = Scores.excitement(b)
                return ea != eb ? ea < eb : a.start < b.start
            }
            if let h = live.first {
                let sideW: CGFloat = cw >= 860 ? min(380, cw * 0.34) : 0
                let hw = cw - (sideW > 0 ? sideW + 20 : 0), hh = min(hw * 9 / 16, 470)
                out.append(Spot(kind: .hero, game: h, r: NSRect(x: pad, y: y, width: hw, height: hh)))
                let others = Array(live.dropFirst())
                if sideW > 0 && !others.isEmpty {
                    let x = pad + hw + 20
                    lab.append((others.first.map(Scores.close) == true ? "CLOSE GAMES NOW" : "ALSO LIVE", NSPoint(x: x, y: y)))
                    let fit = max(1, Int((hh - 26 + 8) / (60 + 8)))
                    for (i, g) in others.prefix(fit).enumerated() {
                        out.append(Spot(kind: .row, game: g, r: NSRect(x: x, y: y + 26 + CGFloat(i) * 68, width: sideW, height: 60)))
                    }
                }
                y += hh + 34
                grid("ALL LIVE  ·  \(others.count)", others)
            }
            let tomorrow6 = Calendar.current.date(bySettingHour: 6, minute: 0, second: 0, of: Date().addingTimeInterval(86400))!
            let cut = Int64(tomorrow6.timeIntervalSince1970 * 1000)
            grid(live.isEmpty ? "LATER TONIGHT" : "LATER", all.filter { $0.start > now && $0.kickoff < cut && !$0.replay }.sorted { $0.kickoff < $1.kickoff })
            grid("REPLAYS ON NOW", all.filter { $0.replay && $0.live(now) })
        }
        spots = out; labels = lab
        contentH = y + 20
        empty = out.isEmpty ? emptyState(all, now) : nil
        if let keep, let i = spots.firstIndex(where: { $0.game === keep }) { focus = i } else { focus = min(focus, max(0, spots.count - 1)) }
        if hoverIdx.map({ $0 >= spots.count }) == true { hoverIdx = nil }
        scrollY = min(scrollY, maxScroll)
        if let h = hero, let c = h.channels.first, !isHidden { Pool.warmPinned(c.url) }
        place()
        needsDisplay = true
        heroInk.needsDisplay = true
    }

    private func emptyState(_ all: [Game], _ now: Int64) -> (String, String, String?) {
        if Playlist.channels.isEmpty { return ("Add your playlist", "Paste your IPTV link once. It stays on this Mac.", "Add playlist link") }
        if Library.games.isEmpty { return (Library.status.isEmpty ? "Finding tonight's games…" : Library.status, "Channels and the guide already work in TV mode.", "Open TV mode") }
        if let next = all.filter({ $0.start > now && !$0.replay }).min(by: { $0.kickoff < $1.kickoff }) {
            return (upcoming ? "Nothing else coming up" : "Nothing live right now",
                    "Next: \(next.matchup) · \(Fmt.ampm(next.kickoff)) \(Fmt.startsIn(next.kickoff, now)) on \(next.channels.first?.name ?? "")", nil)
        }
        return ("No games in the guide", "Try another league, or TV mode for every channel.", "Open TV mode")
    }

    private var maxScroll: CGFloat { max(0, contentH - (bounds.height - headH)) }

    /// Moves the video layers with the content (they live in `body`, which clips them under the header).
    private func place() {
        body.frame = NSRect(x: 0, y: headH, width: bounds.width, height: max(0, bounds.height - headH))
        if let h = spots.first(where: { $0.kind == .hero }) {
            let r = h.r.offsetBy(dx: 0, dy: -scrollY)
            heroVideo.frame = r; heroInk.frame = r
            heroVideo.isHidden = false; heroInk.isHidden = false
        } else { heroVideo.isHidden = true; heroInk.isHidden = true; heroVideo.attach(nil) }
        if let i = hoverIdx, spots[i].kind == .card {
            hoverVideo.frame = thumb(spots[i].r).offsetBy(dx: 0, dy: -scrollY)
        } else { hoverVideo.attach(nil) }
    }

    private func thumb(_ r: NSRect) -> NSRect { NSRect(x: r.minX, y: r.minY, width: r.width, height: r.width * 9 / 16) }

    private func tickVideo() {
        guard !isHidden else { return }
        if let h = hero, let c = h.channels.first {
            if !Pool.isWarm(c.url) && Pool.pinned != c.url { Pool.warmPinned(c.url) }
            heroVideo.attach(Pool.peek(c.url))
        }
        heroVideo.update()
        if let i = hoverIdx, spots[i].kind == .card, let c = spots[i].game.channels.first {
            hoverVideo.attach(Pool.peek(c.url))
        }
        hoverVideo.update()
    }

    // MARK: drawing

    override func paint(_ W: CGFloat, _ H: CGFloat) {
        S.bg.setFill(); NSRect(x: 0, y: 0, width: W, height: H).fill()

        NSGraphicsContext.saveGraphicsState()
        NSRect(x: 0, y: headH, width: W, height: H - headH).clip()
        let dy = headH - scrollY
        for (t, p) in labels where p.y + dy > headH - 30 && p.y + dy < H {
            text(t, S.f(11, .bold), S.faint, NSRect(x: p.x, y: p.y + dy, width: 400, height: 14), kern: 0.8)
        }
        for (i, sp) in spots.enumerated() {
            let r = sp.r.offsetBy(dx: 0, dy: dy)
            guard r.maxY > headH, r.minY < H else { continue }
            let hot = i == hoverIdx, ring = keyNav && i == focus && window?.firstResponder === self
            switch sp.kind {
            case .hero: poster(sp.game, r, radius: 14, big: true)
            case .row: row(sp.game, r, hot: hot); pressable(r, 10)
            case .card: card(sp.game, r, hot: hot); pressable(r, 10)
            }
            if ring { rrStroke(r.insetBy(dx: -3, dy: -3), sp.kind == .hero ? 16 : 12, S.amber, 2) }
        }
        if let e = empty {
            let y = headH + max(60, (H - headH) * 0.28)
            text(e.0, S.f(22, .bold), S.ink, NSRect(x: pad, y: y, width: W - 2 * pad, height: 30), align: .center)
            text(e.1, S.f(14), S.dim, NSRect(x: pad, y: y + 38, width: W - 2 * pad, height: 20), align: .center)
            emptyButton = .zero
            if let b = e.2 {
                let w = textWidth(b, S.f(13, .semibold)) + 32
                emptyButton = NSRect(x: (W - w) / 2, y: y + 76, width: w, height: 32)
                rr(emptyButton, 8, S.amber); pressable(emptyButton)
                text(b, S.f(13, .semibold), S.bg, NSRect(x: emptyButton.minX, y: emptyButton.minY + 8, width: w, height: 17), align: .center)
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        // header (content scrolls under it)
        if scrollY > 2 { S.line.setFill(); NSRect(x: 0, y: headH - 1, width: W, height: 1).fill() }
        let tw = text(title, S.f(26, .heavy), S.ink, NSRect(x: pad, y: 28, width: 400, height: 34), kern: -0.4)
        let f = DateFormatter(); f.dateFormat = "EEE, MMM d"
        text(f.string(from: Date()), S.f(14, .medium), S.dim, NSRect(x: pad + tw + 12, y: 40, width: 200, height: 18))
        var right = W - pad
        watchRect = .zero
        let n = root.slots.compactMap { $0 }.count
        if n > 0 {
            let t = "Watch \(n)", w = textWidth(t, S.f(13, .semibold)) + 44
            watchRect = NSRect(x: right - w, y: 30, width: w, height: 30)
            rr(watchRect, 8, S.amber); pressable(watchRect)
            sym("play.fill", 10, S.bg, NSRect(x: watchRect.minX + 12, y: watchRect.minY + 10, width: 10, height: 10))
            text(t, S.f(13, .semibold), S.bg, NSRect(x: watchRect.minX + 28, y: watchRect.minY + 7, width: w - 34, height: 17))
            right = watchRect.minX - 10
        }
        let sw = min(300, max(180, right - pad - tw - 180))
        searchRect = NSRect(x: right - sw, y: 30, width: sw, height: 30)
        rr(searchRect, 8, S.well); pressable(searchRect)
        sym("magnifyingglass", 12, S.faint, NSRect(x: searchRect.minX + 10, y: searchRect.minY + 8, width: 14, height: 14))
        text("Search games, teams, channels", S.f(13), S.faint, NSRect(x: searchRect.minX + 32, y: searchRect.minY + 7, width: sw - 80, height: 17))
        text("⌘K", S.f(11, .medium), S.faint, NSRect(x: searchRect.maxX - 36, y: searchRect.minY + 8, width: 26, height: 15), align: .right)
    }

    /// Picture area before the video arrives: the two teams on their colours. Also the card thumbnail.
    private func poster(_ g: Game, _ r: NSRect, radius: CGFloat, big: Bool) {
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: r, xRadius: radius, yRadius: radius).addClip()
        S.card.setFill(); r.fill()
        let a = tint(g.away).withAlphaComponent(0.35), h = tint(g.home).withAlphaComponent(0.35)
        NSGradient(colors: [a, S.card, h])?.draw(in: r, angle: 0)
        let sc = score(g)
        let mid = sc.map { "\($0.0) – \($0.1)" } ?? (g.joiner.contains("@") || g.joiner.lowercased().contains("at") ? "at" : "vs")
        let mf = sc != nil ? S.num(big ? 30 : 20, .heavy) : S.f(big ? 18 : 12, .semibold)
        let showMid = !big || sc == nil
        let sw = showMid ? textWidth(mid, mf) : 40
        // the marks sit either side of the middle text, never on it, and shrink before they'd touch the edges
        var m = min(r.height * (big ? 0.3 : 0.38), big ? 120 : 64)
        m = min(m, (r.width - sw - 2 * 18 - 2 * 16) / 2)
        let gap = max(18, min(r.width * 0.22 - sw / 2 - m / 2, 60))
        let cy = r.midY - (big ? r.height * 0.06 : 0)
        let ax = r.midX - sw / 2 - gap - m, hx = r.midX + sw / 2 + gap
        teamMark(g.awayLogo, g.away, NSRect(x: ax, y: cy - m / 2, width: m, height: m))
        teamMark(g.homeLogo, g.home, NSRect(x: hx, y: cy - m / 2, width: m, height: m))
        if showMid {
            let (col, dy) = tick(g, sc != nil ? S.ink : S.dim)
            text(mid, mf, col, NSRect(x: r.midX - sw / 2 - 4, y: cy - mf.pointSize * 0.62 + dy, width: sw + 8, height: mf.pointSize * 1.3), align: .center)
        }
        NSGraphicsContext.restoreGraphicsState()
    }

    /// A score that just changed: amber that fades back over 2.5 s, and the number rolls up into place.
    private func tick(_ g: Game, _ base: NSColor) -> (NSColor, CGFloat) {
        guard let a = Scores.tickAge(g) else { return (base, 0) }
        let k = CGFloat(min(1, a / 2.5))
        let roll = max(0, 1 - CGFloat(a) / 0.35)
        return (S.amber.blended(withFraction: k * k, of: base) ?? base, 10 * roll * roll)
    }
    private var tickTimer: Timer?
    func animateTicks() {
        tickTimer?.invalidate()
        let end = Date().addingTimeInterval(2.6)
        tickTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] t in
            guard let self, !self.isHidden, Date() < end else { t.invalidate(); self?.needsDisplay = true; self?.heroInk.needsDisplay = true; return }
            self.needsDisplay = true; self.heroInk.needsDisplay = true
        }
    }

    private func score(_ g: Game) -> (String, String)? {
        guard let m = g.match, !g.replay, m.live || m.done, !m.away.score.isEmpty else { return nil }
        return (m.away.score, m.home.score)
    }

    /// "Thunder 26 – 32 Nets" with ESPN's short names when there's a score, else the guide's matchup.
    private func scoreLine(_ g: Game) -> String {
        guard let sc = score(g), let m = g.match else { return g.matchup }
        return "\(m.away.name) \(sc.0) – \(sc.1) \(m.home.name)"
    }

    private func abbr(_ t: Scores.Team?, _ fallback: String) -> String { (t?.abbr).flatMap { $0.isEmpty ? nil : $0 } ?? initials(fallback) }

    private func detail(_ g: Game, _ now: Int64) -> String {
        if g.replay { return "Replay" }
        if g.live(now) { return g.match?.live == true ? g.match!.detail : Fmt.left(g.stop, now) }
        return Fmt.ampm(g.kickoff) + "  ·  " + Fmt.startsIn(g.kickoff, now)
    }

    private func heroOverlay(_ b: NSRect) {
        guard let g = hero else { return }
        let now = nowMs()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: b, xRadius: 14, yRadius: 14).addClip()
        NSGradient(colors: [NSColor.black.withAlphaComponent(0), NSColor.black.withAlphaComponent(0.82)])?
            .draw(in: NSRect(x: 0, y: b.height * 0.45, width: b.width, height: b.height * 0.55), angle: 90)
        NSGradient(colors: [NSColor.black.withAlphaComponent(0.5), NSColor.black.withAlphaComponent(0)])?
            .draw(in: NSRect(x: 0, y: 0, width: b.width, height: 70), angle: 90)
        NSGraphicsContext.restoreGraphicsState()
        var x: CGFloat = 18
        x += label("LIVE", .white, S.live, at: NSPoint(x: x, y: 16)) + 8
        label(g.sport == g.league || g.league.isEmpty ? g.sport.uppercased() : g.league.uppercased(), S.ink, NSColor.black.withAlphaComponent(0.5), at: NSPoint(x: x, y: 16))
        if heroVideo.moving {
            sym("speaker.slash.fill", 11, S.ink.withAlphaComponent(0.7), NSRect(x: b.width - 34, y: 19, width: 14, height: 14))
        }
        let base = b.height - 22
        let big = min(34, b.width / 22)
        var lx: CGFloat = 22
        let m = big * 1.1
        if let sc = score(g) {
            teamMark(g.awayLogo, g.away, NSRect(x: lx, y: base - 60, width: m, height: m)); lx += m + 10
            lx += text(abbr(g.match?.away, g.away), S.f(big * 0.62, .bold), S.ink2, NSRect(x: lx, y: base - 60 + m * 0.22, width: 80, height: big)) + 14
            let (col, dy) = tick(g, .white)
            lx += text("\(sc.0)  –  \(sc.1)", S.num(big, .heavy), col, NSRect(x: lx, y: base - 60 + m * 0.5 - big * 0.62 + dy, width: 260, height: big * 1.3)) + 14
            lx += text(abbr(g.match?.home, g.home), S.f(big * 0.62, .bold), S.ink2, NSRect(x: lx, y: base - 60 + m * 0.22, width: 80, height: big)) + 10
            teamMark(g.homeLogo, g.home, NSRect(x: lx, y: base - 60, width: m, height: m))
        } else {
            text(g.matchup, S.f(big * 0.8, .heavy), .white, NSRect(x: lx, y: base - 58, width: b.width - 200, height: big * 1.1), kern: -0.3)
        }
        let ch = g.channels.first?.name ?? ""
        let line = detail(g, now) + (ch.isEmpty ? "" : "  ·  " + ch) + (g.channels.count > 1 ? " +\(g.channels.count - 1)" : "")
        text(line, S.f(13, .medium), S.live.blended(withFraction: 0.35, of: .white) ?? S.live, NSRect(x: 22, y: base - 14, width: b.width - 180, height: 17))
        let w: CGFloat = 96
        let br = NSRect(x: b.width - w - 18, y: base - 22, width: w, height: 30)
        rr(br, 8, NSColor.white.withAlphaComponent(0.94))
        sym("play.fill", 10, S.bg, NSRect(x: br.minX + 16, y: br.minY + 10, width: 10, height: 10))
        text("Watch", S.f(13, .semibold), S.bg, NSRect(x: br.minX + 32, y: br.minY + 7, width: 60, height: 17))
    }

    private func row(_ g: Game, _ r: NSRect, hot: Bool) {
        rr(r, 10, hot ? S.cardHi : S.card)
        let close = Scores.close(g)
        (close ? S.amber : S.live).setFill()
        NSBezierPath(ovalIn: NSRect(x: r.minX + 14, y: r.midY - 3.5, width: 7, height: 7)).fill()
        let x = r.minX + 32, ch = g.channels.first?.name ?? ""
        let chW = min(90, textWidth(ch, S.f(11, .medium)) + 4)
        text(scoreLine(g), S.num(13, .semibold), tick(g, S.ink).0, NSRect(x: x, y: r.minY + 12, width: r.width - 50 - chW, height: 17))
        text(detail(g, nowMs()) + (close ? "  ·  close" : ""), S.f(12), close ? S.amber : S.dim, NSRect(x: x, y: r.minY + 32, width: r.width - 50 - chW, height: 16))
        text(ch, S.f(11, .medium), S.faint, NSRect(x: r.maxX - 12 - chW, y: r.minY + 22, width: chW, height: 15), align: .right)
    }

    private func card(_ g: Game, _ r: NSRect, hot: Bool) {
        let now = nowMs(), t = thumb(r)
        poster(g, t, radius: 10, big: false)
        if hot { rrStroke(t, 10, NSColor.white.withAlphaComponent(0.35), 1.5) }
        if g.live(now) && !g.replay { label("LIVE", .white, S.live, at: NSPoint(x: t.minX + 8, y: t.minY + 8), size: 10) }
        else if g.replay { label("REPLAY", S.ink, NSColor.black.withAlphaComponent(0.55), at: NSPoint(x: t.minX + 8, y: t.minY + 8), size: 10) }
        else { label(Fmt.ampm(g.kickoff), S.ink, NSColor.black.withAlphaComponent(0.55), at: NSPoint(x: t.minX + 8, y: t.minY + 8), size: 10) }
        if Scores.close(g) { label("CLOSE", S.bg, S.amber, at: NSPoint(x: t.maxX - 60, y: t.minY + 8), size: 10) }
        betRibbon(g, t)
        text(scoreLine(g), S.num(13, .semibold), tick(g, S.ink).0, NSRect(x: r.minX + 2, y: t.maxY + 10, width: r.width - 4, height: 17))
        let ch = g.channels.first.map { "  ·  " + $0.name } ?? ""
        let d = (g.live(now) && !g.replay) ? detail(g, now) : (g.sport == g.league || g.league.isEmpty ? Sidebar.sportName(g.sport) : g.league)
        text(d + ch, S.f(12), g.live(now) && !g.replay && g.match?.live == true ? S.live.blended(withFraction: 0.3, of: .white)! : S.dim,
             NSRect(x: r.minX + 2, y: t.maxY + 30, width: r.width - 4, height: 16))
    }

    /// Your DeVig legs on this game: a thin amber band along the bottom of the picture, "$ 2 legs · 1 hit".
    private func betRibbon(_ g: Game, _ t: NSRect) {
        let legs = DeVig.legs(for: g)
        guard !legs.isEmpty else { return }
        let won = legs.filter { $0.state == "won" }.count, lost = legs.filter { $0.state == "lost" }.count
        var s = legs.count == 1 ? legs[0].label : "\(legs.count) legs"
        if legs.count == 1, let n = legs[0].note, !n.isEmpty, n != "?" { s += " · " + n }
        else if legs.count > 1 { s += won + lost > 0 ? " · \(won) hit" + (lost > 0 ? ", \(lost) out" : "") : "" }
        let band = NSRect(x: t.minX, y: t.maxY - 24, width: t.width, height: 24)
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(roundedRect: t, xRadius: 10, yRadius: 10).addClip()
        NSColor.black.withAlphaComponent(0.62).setFill(); band.fill()
        S.amber.setFill(); NSRect(x: band.minX, y: band.maxY - 2, width: band.width, height: 2).fill()
        NSGraphicsContext.restoreGraphicsState()
        sym("dollarsign.circle.fill", 11, S.amber, NSRect(x: band.minX + 8, y: band.minY + 5, width: 13, height: 13))
        text(s, S.f(11.5, .semibold), S.ink, NSRect(x: band.minX + 26, y: band.minY + 4, width: band.width - 34, height: 15))
    }

    // MARK: input

    private func spotAt(_ p: NSPoint) -> Int? {
        guard p.y > headH else { return nil }
        let q = NSPoint(x: p.x, y: p.y - headH + scrollY)
        return spots.firstIndex { $0.r.contains(q) }
    }

    override func click(_ p: NSPoint, count: Int) {
        keyNav = false
        if watchRect.contains(p) { root.watchSlots(); return }
        if searchRect.contains(p) { root.openSearch(); return }
        if emptyButton.contains(p), let e = empty {
            if e.2 == "Add playlist link" { root.askLink(guide: false) } else { root.setMode(.tv) }
            return
        }
        if let i = spotAt(p) { focus = i; needsDisplay = true; root.play(spots[i].game); return }
        if p.y < headH, let e = NSApp.currentEvent { window?.performDrag(with: e) }
    }

    override func rightClick(_ p: NSPoint) {
        guard let i = spotAt(p) else { return }
        focus = i; needsDisplay = true
        if let e = NSApp.currentEvent { NSMenu.popUpContextMenu(root.gameMenu(spots[i].game), with: e, for: self) }
    }

    // MARK: hover scrub: slide across a card's picture to skim its last few seconds

    /// --shots: hover the first live card and slide to fraction f of its picture (no mouse involved).
    func testHover(_ f: CGFloat?) -> Bool {
        guard let i = spots.firstIndex(where: { $0.kind == .card && $0.game.live(nowMs()) }) else { return false }
        if hoverIdx != i { hoverIdx = i; if let c = spots[i].game.channels.first { Pool.warm(c.url, inUse: Pool.inUse()) }; place(); needsDisplay = true }
        tickVideo()
        guard let f else { return hoverVideo.moving }
        let th = thumb(spots[i].r)
        scrub(NSPoint(x: th.minX + th.width * f, y: th.midY + headH - scrollY))
        return true
    }
    var hoverPlayer: AVPlayer? { hoverVideo.pl.player }
    private var scrubbed: AVPlayer?
    private var seeking = false
    private var lastTarget = -1.0
    private func scrub(_ p: NSPoint) {
        guard let i = hoverIdx, spots[i].kind == .card, hoverVideo.moving, let pl = hoverVideo.pl.player,
              let item = pl.currentItem, let r = item.seekableTimeRanges.last?.timeRangeValue else { return }
        // skim from live back to the oldest moment the channel still keeps (up to 20 s)
        let live = CMTimeRangeGetEnd(r).seconds - Tile.margin(item)
        let span = min(20, live - r.start.seconds - 0.5)
        guard span > 3 else { return }
        let th = thumb(spots[i].r), q = NSPoint(x: p.x, y: p.y - headH + scrollY)
        guard th.contains(q) else { endScrub(); return }
        let f = min(1, max(0, (q.x - th.minX) / th.width))
        let target = live - Double(1 - f) * span
        hoverVideo.mark(f, back: Int(((1 - f) * span).rounded()))
        scrubbed = pl
        guard !seeking, abs(target - lastTarget) > 0.4 else { return }
        seeking = true; lastTarget = target
        let tol = CMTime(seconds: 0.3, preferredTimescale: 600)
        pl.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: tol, toleranceAfter: tol) { [weak self] _ in
            DispatchQueue.main.async { self?.seeking = false }
        }
    }
    /// Leaving the picture puts the preview back at live, so opening the game opens it live.
    private func endScrub() {
        if let s = scrubbed { Tile.seekLive(s) }
        scrubbed = nil; lastTarget = -1
        hoverVideo.mark(nil)
    }

    override func mouseMoved(with e: NSEvent) {
        let i = spotAt(pt(e))
        guard i != hoverIdx else { scrub(pt(e)); return }
        endScrub()
        hoverIdx = i
        if let i, spots[i].kind != .hero, let c = spots[i].game.channels.first { Pool.warmSoon(c.url, after: 0.45) }
        hoverVideo.attach(nil)
        place()
        needsDisplay = true
    }
    override func mouseExited(with e: NSEvent) { endScrub(); hoverIdx = nil; hoverVideo.attach(nil); needsDisplay = true }

    override func scrollWheel(with e: NSEvent) {
        let d = e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 12
        scrollY = min(maxScroll, max(0, scrollY - d))
        endScrub(); hoverIdx = nil; hoverVideo.attach(nil)
        place()
        needsDisplay = true
    }

    override func keyDown(with e: NSEvent) {
        let ch = e.charactersIgnoringModifiers?.lowercased() ?? ""
        switch e.keyCode {
        case 123: step(-1, 0)
        case 124: step(1, 0)
        case 126: step(0, -1)
        case 125: step(0, 1)
        case 36, 76: if spots.indices.contains(focus) { root.play(spots[focus].game) }
        default:
            if ch == "m", spots.indices.contains(focus) { root.gameOptions(spots[focus].game) } else { super.keyDown(with: e) }
        }
    }

    /// Arrow keys move to the nearest thing in that direction, whatever the layout.
    private func step(_ dx: CGFloat, _ dy: CGFloat) {
        guard !spots.isEmpty else { return }
        if !keyNav { keyNav = true; needsDisplay = true; return }
        let a = spots[focus].r
        var best: (Int, CGFloat)?
        for (i, s) in spots.enumerated() where i != focus {
            let b = s.r
            let along = dx != 0 ? (b.midX - a.midX) * dx : (b.midY - a.midY) * dy
            guard along > 1 else { continue }
            let across = dx != 0 ? abs(b.midY - a.midY) : abs(b.midX - a.midX)
            let overlap = dx != 0 ? (b.maxY > a.minY && b.minY < a.maxY) : (b.maxX > a.minX && b.minX < a.maxX)
            let score = along + across * (overlap ? 0.3 : 2.5)
            if best == nil || score < best!.1 { best = (i, score) }
        }
        guard let n = best?.0 else { return }
        focus = n
        let r = spots[n].r, visH = bounds.height - headH
        if r.minY - 30 < scrollY { scrollY = max(0, r.minY - 30) }
        if r.maxY + 20 > scrollY + visH { scrollY = min(maxScroll, r.maxY + 20 - visH) }
        if let c = spots[n].game.channels.first, spots[n].kind != .hero { Pool.warmSoon(c.url) }
        place()
        needsDisplay = true
    }
}
