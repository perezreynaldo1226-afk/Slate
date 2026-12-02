import AppKit

/// "My bets": a page like Tonight. Each open DeVig bet is a card (what it pays, a segment per leg) with its legs
/// as rows: both teams, the score, where the leg stands, and Watch when Slate has the game. Read-only.
final class BetsView: NSView {
    weak var root: Root!
    private var hits: [(NSRect, Game)] = []
    private var rowHits: [(NSRect, String)] = []
    private var hover: String?
    private var scroll: CGFloat = 0
    private var contentH: CGFloat = 0
    private let pad: CGFloat = 32, headH: CGFloat = 78
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = S.bg.cgColor
        NotificationCenter.default.addObserver(forName: DeVig.changed, object: nil, queue: .main) { [weak self] _ in self?.needsDisplay = true }
        NotificationCenter.default.addObserver(forName: Images.loaded, object: nil, queue: .main) { [weak self] _ in self?.needsDisplay = true }
        NotificationCenter.default.addObserver(forName: Library.changed, object: nil, queue: .main) { [weak self] _ in self?.needsDisplay = true }
    }
    required init?(coder: NSCoder) { fatalError() }

    var isOpen: Bool { !isHidden }
    func open() {
        scroll = 0
        isHidden = false
        alphaValue = 0
        NSAnimationContext.runAnimationGroup { c in c.duration = 0.12; animator().alphaValue = 1 }
        window?.makeFirstResponder(self)
        DeVig.poll()
    }
    func close() { guard !isHidden else { return }; isHidden = true; root.show(root.screen) }

    private var openBets: [DeVig.Bet] { DeVig.bets.filter { $0.done == nil } }
    private var settled: [DeVig.Bet] { DeVig.bets.filter { $0.done != nil } }
    private let legH: CGFloat = 58, cardHead: CGFloat = 78

    private func cardH(_ b: DeVig.Bet) -> CGFloat { cardHead + CGFloat(b.legs.count) * legH + 8 }

    override func draw(_ d: NSRect) {
        let W = bounds.width, H = bounds.height
        S.bg.setFill(); bounds.fill()
        hits = []; rowHits = []
        let cw = min(W - 2 * pad, 880)

        NSGraphicsContext.saveGraphicsState()
        NSRect(x: 0, y: headH, width: W, height: H - headH).clip()
        var y = headH + 6 - scroll
        let now = nowMs()
        for (title, list) in [("OPEN", openBets), ("SETTLED", settled)] where !list.isEmpty {
            text("\(title)  ·  \(list.count)", S.f(11, .bold), S.faint, NSRect(x: pad, y: y, width: 400, height: 14), kern: 0.8)
            y += 24
            for b in list {
                let r = NSRect(x: pad, y: y, width: cw, height: cardH(b))
                if r.maxY > headH && r.minY < H { betCard(b, r, now) }
                y += r.height + 16
            }
            y += 14
        }
        contentH = y + scroll - headH
        if DeVig.bets.isEmpty {
            let t = DeVig.error ?? (DeVig.linked ? "No open bets" : "DeVig isn't linked")
            let line = DeVig.error != nil ? "Slate will keep trying in the background." :
                DeVig.linked ? "Bets you make or track in DeVig show up here while their games are on."
                             : "Link DeVig in Settings with the TV code from your phone (Profile → TV)."
            let ty = headH + max(60, (H - headH) * 0.28)
            text(t, S.f(22, .bold), S.ink, NSRect(x: pad, y: ty, width: W - 2 * pad, height: 30), align: .center)
            text(line, S.f(14), S.dim, NSRect(x: pad, y: ty + 38, width: W - 2 * pad, height: 20), align: .center)
        }
        NSGraphicsContext.restoreGraphicsState()

        // header, same as Tonight's
        if scroll > 2 { S.line.setFill(); NSRect(x: 0, y: headH - 1, width: W, height: 1).fill() }
        let tw = text("My bets", S.f(26, .heavy), S.ink, NSRect(x: pad, y: 28, width: 400, height: 34), kern: -0.4)
        let sub = DeVig.bets.isEmpty ? "from DeVig" : "\(openBets.count) open  ·  from DeVig"
        text(sub, S.f(14, .medium), S.dim, NSRect(x: pad + tw + 12, y: 40, width: 260, height: 18))
        let toWin = openBets.compactMap(\.pays).reduce(0, +)
        if toWin > 0 {
            let v = DeVig.money(toWin)
            let vw = text(v, S.num(20, .heavy), S.green, NSRect(x: W - pad - 200, y: 32, width: 200, height: 26), align: .right)
            text("could pay", S.f(12, .medium), S.dim, NSRect(x: W - pad - vw - 110, y: 40, width: 100, height: 16), align: .right)
        }
    }

    private func color(_ st: String) -> NSColor { st == "won" ? S.green : st == "lost" ? S.live : st == "live" ? S.amber : S.faint }

    private func betCard(_ b: DeVig.Bet, _ r: NSRect, _ now: Int64) {
        rr(r, 12, S.card)
        let done = b.done != nil
        // head: what it is · what it pays
        text(b.label, S.f(16, .bold), done ? S.ink2 : S.ink, NSRect(x: r.minX + 20, y: r.minY + 16, width: r.width - 240, height: 21))
        var meta = b.n == 1 ? "Single" : "\(b.n) legs"
        meta += "  ·  \(b.won) of \(b.n) hit"
        if let st = b.stake, st > 0 { meta += "  ·  \(DeVig.money(st)) stake" }
        text(meta, S.f(12), S.dim, NSRect(x: r.minX + 20, y: r.minY + 39, width: r.width - 240, height: 16))
        let (big, bc): (String, NSColor) = b.done == "won" ? ("Won " + (b.pays.map(DeVig.money) ?? ""), S.green)
            : b.done == "lost" ? ("Lost", S.live) : (b.pays.map(DeVig.money) ?? "", S.ink)
        text(big, S.num(18, .heavy), bc, NSRect(x: r.maxX - 220, y: r.minY + 15, width: 200, height: 24), align: .right)
        if !done, b.pays != nil { text("to win", S.f(11.5, .medium), S.faint, NSRect(x: r.maxX - 220, y: r.minY + 40, width: 200, height: 15), align: .right) }

        // one segment per leg, in leg order, coloured by where it stands
        let n = max(1, b.legs.count), gap: CGFloat = 4
        let segW = (r.width - 40 - gap * CGFloat(n - 1)) / CGFloat(n)
        for (i, l) in b.legs.enumerated() {
            let st = l.state ?? ""
            let c: NSColor = st == "won" ? S.green : st == "lost" ? S.live : st == "live" ? S.amber.withAlphaComponent(0.55) : S.well
            rr(NSRect(x: r.minX + 20 + CGFloat(i) * (segW + gap), y: r.minY + 62, width: segW, height: 4), 2, c)
        }

        var y = r.minY + cardHead
        for (i, l) in b.legs.enumerated() {
            let row = NSRect(x: r.minX + 8, y: y, width: r.width - 16, height: legH)
            let id = b.id + "|\(i)"
            if hover == id { rr(row, 9, S.cardHi) }
            if i > 0 && hover != id && hover != b.id + "|\(i - 1)" { S.line.setFill(); NSRect(x: row.minX + 12, y: row.minY, width: row.width - 24, height: 1).fill() }
            leg(l, row, now, id, dim: done)
            y += legH
        }
    }

    private func leg(_ l: DeVig.Leg, _ row: NSRect, _ now: Int64, _ id: String, dim: Bool) {
        let st = l.state ?? ""
        let f = l.game.flatMap { k in DeVig.games.first { $0.key == k } }
        let g = f.flatMap(DeVig.game(for:))
        // both teams, the way the cards show them
        let m: CGFloat = 30, my = row.midY - m / 2
        if let f {
            teamMark(g?.awayLogo, f.away, NSRect(x: row.minX + 12, y: my, width: m, height: m))
            teamMark(g?.homeLogo, f.home, NSRect(x: row.minX + 12 + m + 4, y: my, width: m, height: m))
        } else {
            rr(NSRect(x: row.minX + 12, y: my, width: m * 2 + 4, height: m), m / 2, S.well)
            sym("dollarsign", 12, S.faint, NSRect(x: row.minX + 12 + m - 6, y: row.midY - 7, width: 14, height: 14))
        }
        let x = row.minX + 12 + 2 * m + 18
        // right side: Watch when Slate has the game, then where the leg stands
        var right = row.maxX - 12
        if let g, !g.channels.isEmpty, g.live(now) || g.kickoff > now {
            let w: CGFloat = 84
            let br = NSRect(x: right - w, y: row.midY - 14, width: w, height: 28)
            rr(br, 8, hover == id ? NSColor.white.withAlphaComponent(0.94) : S.well)
            let fg = hover == id ? S.bg : S.ink
            sym("play.fill", 9, fg, NSRect(x: br.minX + 14, y: br.minY + 9.5, width: 10, height: 10))
            text("Watch", S.f(12.5, .semibold), fg, NSRect(x: br.minX + 29, y: br.minY + 6.5, width: 50, height: 16))
            hits.append((br, g))
            right = br.minX - 12
        }
        let note = l.note.flatMap { $0.isEmpty || $0 == "?" ? nil : $0 }
            ?? (st == "won" ? "Hit" : st == "lost" ? "Missed" : st == "live" ? "Live" : f.flatMap { $0.state == "pre" ? $0.kickoff.flatMap(Self.time) : nil } ?? "Not started")
        let c = color(st), nf = S.f(12, .semibold)
        let pw = textWidth(note, nf) + 26
        let pr = NSRect(x: right - pw, y: row.midY - 12, width: pw, height: 24)
        rr(pr, 12, st.isEmpty || st == "pre" || st == "unknown" ? S.well : c.withAlphaComponent(0.16))
        c.setFill(); NSBezierPath(ovalIn: NSRect(x: pr.minX + 10, y: pr.midY - 3, width: 6, height: 6)).fill()
        text(note, nf, st.isEmpty || st == "pre" || st == "unknown" ? S.dim : c, NSRect(x: pr.minX + 20, y: pr.minY + 4.5, width: pw - 24, height: 16))

        let tw = pr.minX - x - 12
        text(l.label, S.f(14, .semibold), st == "lost" || dim ? S.dim : S.ink, NSRect(x: x, y: row.minY + 11, width: tw, height: 19))
        if let f {
            var line = f.state == "pre" ? "\(f.away) @ \(f.home)" : "\(f.away) \(f.as ?? 0) – \(f.hs ?? 0) \(f.home)"
            if f.state == "in", let det = f.detail { line += "  ·  " + det }
            if f.state == "post" { line += "  ·  Final" }
            if let ch = g?.channels.first?.name { line += "  ·  " + ch }
            text(line, f.state == "pre" ? S.f(12) : S.num(12, .medium), f.state == "in" ? S.live.blended(withFraction: 0.3, of: .white)! : S.dim,
                 NSRect(x: x, y: row.minY + 31, width: tw, height: 16))
        }
        rowHits.append((row, id))
        if let g { hits.append((row, g)) }
    }

    private static func time(_ iso: String) -> String? {
        let f = ISO8601DateFormatter()
        guard let d = f.date(from: iso) ?? { f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f.date(from: iso) }() else { return nil }
        return Fmt.ampm(Int64(d.timeIntervalSince1970 * 1000))
    }

    override func keyDown(with e: NSEvent) {
        switch e.keyCode {
        case 53, 51: close()
        case 125: scrollBy(40)
        case 126: scrollBy(-40)
        default: super.keyDown(with: e)
        }
    }
    private func scrollBy(_ d: CGFloat) {
        scroll = max(0, min(max(0, contentH - (bounds.height - headH) + 20), scroll + d)); needsDisplay = true
    }
    override func scrollWheel(with e: NSEvent) { scrollBy(-(e.hasPreciseScrollingDeltas ? e.scrollingDeltaY : e.scrollingDeltaY * 12)) }
    override func mouseDown(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        if let g = hits.first(where: { $0.0.contains(p) })?.1 { root.play(g) }
    }
    override func mouseMoved(with e: NSEvent) {
        let p = convert(e.locationInWindow, from: nil)
        let h = rowHits.first { $0.0.contains(p) }?.1
        if h != hover { hover = h; needsDisplay = true }
    }
    override func mouseExited(with e: NSEvent) { if hover != nil { hover = nil; needsDisplay = true } }
}

/// Menu-bar scores: your bet game (or the closest live game) in the bar, every live game in the menu.
final class StatusBar: NSObject, NSMenuDelegate {
    static let shared = StatusBar()
    private var item: NSStatusItem?
    private weak var root: Root?

    var enabled: Bool {
        get { UserDefaults.standard.object(forKey: "menubar") as? Bool ?? true }
        set { UserDefaults.standard.set(newValue, forKey: "menubar"); newValue ? install() : remove() }
    }

    func start(_ r: Root) {
        root = r
        if enabled { install() }
        for n in [Library.changed, DeVig.changed] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
        }
        Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in self?.refresh() }
    }

    private func install() {
        guard item == nil else { return }
        let it = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        let m = NSMenu()
        m.delegate = self
        it.menu = m
        item = it
        refresh()
    }
    private func remove() { if let item { NSStatusBar.system.removeStatusItem(item) }; item = nil }

    private func short(_ g: Game) -> String? {
        guard let m = g.match, m.live || m.done, !m.away.score.isEmpty else { return nil }
        let a = m.away.abbr.isEmpty ? initials(m.away.name) : m.away.abbr, h = m.home.abbr.isEmpty ? initials(m.home.name) : m.home.abbr
        return "\(a) \(m.away.score)–\(m.home.score) \(h)"
    }

    private var liveGames: [Game] {
        let now = nowMs()
        return Library.games.filter { $0.live(now) && !$0.replay }
            .sorted { (DeVig.bets(for: $0).isEmpty ? 1 : 0, Scores.close($0) ? 0 : 1, $0.kickoff) < (DeVig.bets(for: $1).isEmpty ? 1 : 0, Scores.close($1) ? 0 : 1, $1.kickoff) }
    }

    func refresh() {
        guard let b = item?.button else { return }
        let lg = liveGames
        let top = lg.first { !DeVig.bets(for: $0).isEmpty && short($0) != nil }
        let title: String
        if let top, let s = short(top) { title = s } else if !lg.isEmpty { title = "\(lg.count) live" } else { title = "" }
        b.image = NSImage(systemSymbolName: top != nil ? "dollarsign.circle.fill" : "sportscourt.fill", accessibilityDescription: "Slate")
        b.image?.isTemplate = true
        b.imagePosition = title.isEmpty ? .imageOnly : .imageLeading
        b.attributedTitle = NSAttributedString(string: title.isEmpty ? "" : " " + title, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 12, weight: .semibold)])
    }

    func menuNeedsUpdate(_ m: NSMenu) {
        m.removeAllItems()
        func add(_ t: NSAttributedString, _ run: (() -> Void)?) {
            let i = NSMenuItem(title: t.string, action: run == nil ? nil : #selector(MenuAction.go), keyEquivalent: "")
            i.attributedTitle = t
            if let run { let a = MenuAction(run); i.target = a; i.representedObject = a } else { i.isEnabled = false }
            m.addItem(i)
        }
        func two(_ a: String, _ b: String) -> NSAttributedString {
            let s = NSMutableAttributedString(string: a, attributes: [.font: NSFont.monospacedDigitSystemFont(ofSize: 13, weight: .semibold)])
            if !b.isEmpty { s.append(NSAttributedString(string: "   " + b, attributes: [.font: NSFont.systemFont(ofSize: 11.5), .foregroundColor: NSColor.secondaryLabelColor])) }
            return s
        }
        func head(_ t: String) -> NSAttributedString {
            NSAttributedString(string: t, attributes: [.font: NSFont.systemFont(ofSize: 11, weight: .semibold), .foregroundColor: NSColor.secondaryLabelColor])
        }
        let open = DeVig.open
        if !open.isEmpty {
            add(head("MY BETS"), nil)
            for b in open.prefix(6) { add(two(b.label, "\(b.won) of \(b.n) hit" + (b.pays.map { " · pays " + DeVig.money($0) } ?? ""))) { [weak self] in self?.bring { $0.showBets() } } }
            m.addItem(.separator())
        }
        let lg = liveGames
        add(head(lg.isEmpty ? "NO GAMES ON NOW" : "LIVE NOW"), nil)
        for g in lg.prefix(12) {
            let bet = DeVig.bets(for: g).isEmpty ? "" : "$ "
            let s = short(g) ?? g.matchup
            let d = [g.match?.detail ?? "", g.channels.first?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            add(two(bet + s, d)) { [weak self] in self?.bring { $0.play(g) } }
        }
        m.addItem(.separator())
        add(NSAttributedString(string: "Open Slate"), { [weak self] in self?.bring { _ in } })
        add(NSAttributedString(string: "Hide Scores in the Menu Bar"), { [weak self] in self?.enabled = false })
    }

    private func bring(_ then: @escaping (Root) -> Void) {
        NSApp.activate(ignoringOtherApps: true)
        guard let root else { return }
        root.window?.makeKeyAndOrderFront(nil)
        then(root)
    }
}
