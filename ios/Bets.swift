import UIKit

/// Your DeVig bets: open ones with live leg progress, then settled.
final class BetsVC: PageVC {
    override func viewDidLoad() {
        super.viewDidLoad()
        let r = UIRefreshControl(); r.tintColor = S.dim
        r.addAction(UIAction { [weak r] _ in DeVig.poll(); DispatchQueue.main.asyncAfter(deadline: .now() + 1) { r?.endRefreshing() } }, for: .valueChanged)
        scroll.refreshControl = r
        NotificationCenter.default.addObserver(self, selector: #selector(build), name: DeVig.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(build), name: Library.changed, object: nil)
        build()
    }

    @objc private func build() {
        guard viewIfLoaded != nil else { return }
        clear()
        guard DeVig.linked else {
            gap(30)
            stack.addArrangedSubview(label("Link DeVig to see your bets", S.font(20, .bold), lines: 0))
            stack.addArrangedSubview(label("Enter your TV code from DeVig (Settings ▸ TV code). Your legs then update live here, on the player and on the lock screen.", S.font(15), S.dim, lines: 0))
            gap(6)
            stack.addArrangedSubview(hstack([SetupVC.small("link", "Enter TV code") { [weak self] in self.map(MoreVC.askCode) }, UIView()]))
            return
        }
        if let e = DeVig.error { stack.addArrangedSubview(label(e, S.font(14, .semibold), S.live, lines: 0)) }
        let open = DeVig.open, done = DeVig.settled
        if open.isEmpty && done.isEmpty && DeVig.error == nil {
            gap(30); stack.addArrangedSubview(label("No bets right now.", S.font(16), S.dim))
        }
        let overview = Card()
        overview.stack.addArrangedSubview(label("DeVig", S.font(23, .bold)))
        overview.stack.addArrangedSubview(label("\(open.count) open · \(done.count) settled", S.font(15), S.dim))
        stack.addArrangedSubview(overview)
        if !open.isEmpty {
            stack.addArrangedSubview(section("Open · \(open.count)"))
            open.forEach { stack.addArrangedSubview(BetCard($0)) }
        }
        if !done.isEmpty {
            gap(8); stack.addArrangedSubview(section("Settled · \(done.count)"))
            done.forEach { stack.addArrangedSubview(BetCard($0)) }
        }
        gap(Switcher.current != nil ? 70 : 0)
    }
}

/// One bet: header with progress, then each leg with where it stands. Tap a leg's game to watch it.
final class BetCard: Card {
    init(_ b: DeVig.Bet) {
        super.init()
        let st = b.done ?? (b.lost > 0 ? "lost" : "open")
        let head = label(b.label, S.font(16, .bold), lines: 2)
        var right: UIView
        switch b.done {
        case "won"?: right = pill("WON", fg: S.green, bg: S.green.withAlphaComponent(0.16))
        case "lost"?: right = pill("LOST", fg: S.live, bg: S.live.withAlphaComponent(0.16))
        case let d?: right = pill(d.uppercased(), fg: S.dim, bg: S.well)
        case nil: right = label("\(b.won)/\(b.n)", S.mono(16, .bold), b.lost > 0 ? S.live : S.ink)
        }
        stack.addArrangedSubview(hstack([head, UIView(), right], 8, align: .top))
        if let stake = b.stake {
            stack.addArrangedSubview(label(DeVig.money(stake) + (b.pays.map { " to pay " + DeVig.money($0) } ?? ""), S.font(13), S.dim))
        }
        if b.done == nil && b.n > 1 {
            let bar = Bar(st == "lost" ? S.live : S.green)
            bar.set(Double(b.won) / Double(max(1, b.n)))
            stack.addArrangedSubview(bar)
        }
        for l in b.legs { stack.addArrangedSubview(leg(l)) }
    }
    required init?(coder: NSCoder) { fatalError() }

    private func leg(_ l: DeVig.Leg) -> UIView {
        let st = l.state ?? ""
        let color: UIColor = st == "won" ? S.green : st == "lost" ? S.live : st == "live" ? S.amber : S.faint
        let dot = UIView(); dot.backgroundColor = color; dot.layer.cornerRadius = 4
        dot.widthAnchor.constraint(equalToConstant: 8).isActive = true; dot.heightAnchor.constraint(equalToConstant: 8).isActive = true
        let f = DeVig.games.first { $0.key == l.game }
        let g = DeVig.game(for: l.game)
        var line: String?
        if let f {
            line = f.state == "pre" ? "\(f.away) @ \(f.home)" : "\(f.away) \(f.as ?? 0) – \(f.hs ?? 0) \(f.home)"
            if f.state == "in", let d = f.detail { line! += " · " + d }
            if f.state == "post" { line! += " · Final" }
        }
        let note = l.note.flatMap { $0.isEmpty || $0 == "?" ? nil : $0 } ?? (st == "won" ? "Hit" : st == "lost" ? "Missed" : st == "live" ? "Live" : "Not started")
        let title = label(l.label, S.font(14, .semibold), st == "lost" ? S.dim : S.ink, lines: 2)
        let sub = label(line ?? "", S.font(12), f?.state == "in" ? S.ink2 : S.dim)
        sub.isHidden = line == nil
        let n = label(note, S.font(12, .semibold), st.isEmpty || st == "pre" ? S.dim : color)
        n.setContentCompressionResistancePriority(.required, for: .horizontal)
        var parts: [UIView] = [dot, vstack([title, sub], 2), UIView(), n]
        var progress: UIView?
        if let strike = l.strike, let now = l.now, strike > 0, st != "won", st != "lost" {
            let bar = Bar(S.amber, height: 3); bar.set(now / strike)
            progress = bar
        }
        if let g, !g.channels.isEmpty, g.live(nowMs()) {
            let w = SetupVC.small("play.fill", "Watch") { Switcher.play(g.channels[0], game: g); PlayerVC.open() }
            w.titleLabel?.numberOfLines = 1
            w.setContentCompressionResistancePriority(.required, for: .horizontal)
            w.setContentHuggingPriority(.required, for: .horizontal)
            parts.append(w)
        }
        let row = hstack(parts, 10)
        return progress.map { vstack([row, $0], 6) } ?? row
    }
}
