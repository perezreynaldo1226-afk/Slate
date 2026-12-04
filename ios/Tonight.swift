import AVFoundation
import UIKit

/// Home: the best live game up top (muted live picture on Wi-Fi), a don't-miss suggestion, then live and later games.
final class TonightVC: PageVC {
    private var sport: String?
    private var dismissed = Set<String>()
    private let preview = AVPlayer()
    private var previewURL: String?
    private weak var previewLayer: AVPlayerLayer?
    private var pending = false
    private var sportOffset: CGFloat = 0
    private weak var sportRow: ChipRow?

    override func viewDidLoad() {
        super.viewDidLoad()
        preview.isMuted = true
        let r = UIRefreshControl(); r.tintColor = S.dim
        r.addAction(UIAction { [weak r] _ in Library.reloadPlaylist(); DeVig.poll(); DispatchQueue.main.asyncAfter(deadline: .now() + 1) { r?.endRefreshing() } }, for: .valueChanged)
        scroll.refreshControl = r
        for n in [Library.changed, Switcher.changed, DeVig.changed, Images.loaded, Favorites.changed] {
            NotificationCenter.default.addObserver(self, selector: #selector(soon), name: n, object: nil)
        }
        build()
    }
    override func viewWillAppear(_ a: Bool) { super.viewWillAppear(a); build() }
    override func viewWillDisappear(_ a: Bool) { super.viewWillDisappear(a); stopPreview() }

    @objc private func soon() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in self?.pending = false; if self?.viewIfLoaded?.window != nil { self?.build() } }
    }

    private func build() {
        let y = scroll.contentOffset.y
        if let sportRow { sportOffset = sportRow.contentOffset.x }
        clear()
        let now = nowMs()
        let all = Library.games
        let sports = Games.sports(all, now)
        if let s = sport, !sports.contains(s) { sport = nil }
        let games = all.filter { sport == nil || $0.sport == sport }
        let live = games.filter { $0.live(now) && !$0.replay }.sorted { Scores.excitement($0) < Scores.excitement($1) }
        let later = games.filter { $0.start > now && !$0.replay }.sorted { $0.start < $1.start }

        if all.isEmpty {
            stopPreview()
            gap(40)
            let msg = Library.status.isEmpty ? (Playlist.channels.isEmpty ? "Loading your channels…" : "Building tonight's games from the guide…") : Library.status
            let l = label(msg, S.font(16), S.dim, lines: 0); l.textAlignment = .center
            stack.addArrangedSubview(l)
            let b = SetupVC.small("square.grid.2x2", "Browse channels") { [weak self] in self?.tabBarController?.selectedIndex = 1 }
            stack.addArrangedSubview(hstack([UIView(), b, UIView()]))
            return
        }

        stack.addArrangedSubview(label("\(live.count) live · \(later.count) upcoming", S.font(15, .medium), S.dim))
        gap(6)
        if !sports.isEmpty {
            let row = ChipRow()
            var chips = [Chip("All", on: sport == nil)]
            chips[0].tap = { [weak self] in self?.sport = nil; self?.build() }
            for sp in sports {
                let c = Chip(sp, on: sport == sp); c.tap = { [weak self] in self?.sport = sp; Haptic.tick(); self?.build() }
                chips.append(c)
            }
            row.set(chips)
            bleed(row, height: 44)
            sportRow = row
            row.layoutIfNeeded()
            row.contentOffset.x = max(0, min(sportOffset, row.contentSize.width - row.bounds.width))
            gap(4)
        }

        if let top = live.first {
            stack.addArrangedSubview(section("Featured"))
            stack.addArrangedSubview(hero(top))
        } else {
            stopPreview()
            let message = label("No live games right now", S.font(17, .semibold), S.ink, lines: 0)
            let detail = label("Browse upcoming games or explore your channels.", S.font(14), S.dim, lines: 0)
            let empty = Card(); empty.stack.addArrangedSubview(message); empty.stack.addArrangedSubview(detail)
            stack.addArrangedSubview(empty)
        }

        if Prefs.dontMiss, let g = live.dropFirst().first(where: { Scores.close($0) && !dismissed.contains($0.key) && !inPicks($0) }) {
            stack.addArrangedSubview(dontMiss(g))
        }

        if live.count > 1 {
            gap(8); stack.addArrangedSubview(section("More live games · \(live.count - 1)"))
            let c = Card(padding: 4); c.stack.spacing = 0
            for (i, g) in live.dropFirst().enumerated() { if i > 0 { c.stack.addArrangedSubview(divider()) }; c.stack.addArrangedSubview(row(g)) }
            stack.addArrangedSubview(c)
        }
        if !later.isEmpty {
            gap(8); stack.addArrangedSubview(section("Upcoming · \(later.count)"))
            let c = Card(padding: 4); c.stack.spacing = 0
            for (i, g) in later.enumerated() { if i > 0 { c.stack.addArrangedSubview(divider()) }; c.stack.addArrangedSubview(row(g)) }
            stack.addArrangedSubview(c)
        }
        gap(Switcher.current != nil ? 70 : 0)
        view.layoutIfNeeded()
        scroll.contentOffset.y = min(y, max(-scroll.adjustedContentInset.top, scroll.contentSize.height - scroll.bounds.height))
    }

    private func inPicks(_ g: Game) -> Bool { Switcher.slots.contains { s in g.channels.contains(s.channel) } }

    // MARK: hero

    private func hero(_ g: Game) -> UIView {
        let card = UIControl()
        card.backgroundColor = S.card; card.layer.cornerRadius = 22; card.layer.borderWidth = 1 / UIScreen.main.scale; card.layer.borderColor = S.line.cgColor; card.layer.cornerCurve = .continuous; card.clipsToBounds = true
        let video = UIView(); video.backgroundColor = UIColor(argb: 0xFF101216); video.isUserInteractionEnabled = false
        video.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(video)
        let pl = AVPlayerLayer(player: preview); pl.videoGravity = .resizeAspectFill
        let away = Logo(size: CGSize(width: 64, height: 64), round: true)
        let home = Logo(size: CGSize(width: 64, height: 64), round: true)
        away.set(g.awayLogo, fallback: g.awayShort); home.set(g.homeLogo, fallback: g.homeShort)
        let artwork = hstack([away, label("VS", S.font(15, .bold), S.dim), home], 18)
        artwork.translatesAutoresizingMaskIntoConstraints = false; video.addSubview(artwork)
        NSLayoutConstraint.activate([artwork.centerXAnchor.constraint(equalTo: video.centerXAnchor), artwork.centerYAnchor.constraint(equalTo: video.centerYAnchor, constant: -12)])
        video.layer.addSublayer(pl); previewLayer = pl
        let shade = GradientView(); shade.isUserInteractionEnabled = false; shade.translatesAutoresizingMaskIntoConstraints = false
        card.addSubview(shade)

        let liveTag = pill("LIVE", fg: .white, bg: S.live)
        let status = label(g.statusText, S.font(13, .semibold), .white)
        let teams = label(g.matchup, S.font(24, .heavy), .white, lines: 2)
        let score = label(g.scoreLine ?? (g.channels.first?.name ?? ""), S.mono(26, .heavy), S.ink)
        let bets = DeVig.bets(for: g)
        let betLine = label(bets.isEmpty ? "" : "\(bets.count) bet\(bets.count == 1 ? "" : "s") on this · " + bets.map { "\($0.won)/\($0.n)" }.joined(separator: ", "), S.font(13, .semibold), S.amber)
        betLine.isHidden = bets.isEmpty
        let plus = addButton(g)
        let watchLabel = PaddedLabel()
        watchLabel.text = g.channels.isEmpty ? "Channel unavailable" : "▶  Watch game"
        watchLabel.font = S.font(16, .bold); watchLabel.textColor = .white
        watchLabel.backgroundColor = g.channels.isEmpty ? S.well : S.accent
        watchLabel.textAlignment = .center; watchLabel.layer.cornerRadius = 12; watchLabel.clipsToBounds = true
        watchLabel.heightAnchor.constraint(greaterThanOrEqualToConstant: 46).isActive = true
        let info = vstack([hstack([liveTag, status, UIView()], 8), teams, score, betLine], 8)
        info.isUserInteractionEnabled = false
        info.translatesAutoresizingMaskIntoConstraints = false; card.addSubview(info)
        plus.translatesAutoresizingMaskIntoConstraints = false; card.addSubview(plus)
        watchLabel.translatesAutoresizingMaskIntoConstraints = false; watchLabel.isUserInteractionEnabled = false; card.addSubview(watchLabel)
        NSLayoutConstraint.activate([
            video.topAnchor.constraint(equalTo: card.topAnchor), video.leadingAnchor.constraint(equalTo: card.leadingAnchor),
            video.trailingAnchor.constraint(equalTo: card.trailingAnchor), video.heightAnchor.constraint(equalTo: video.widthAnchor, multiplier: 9.0 / 16),
            shade.topAnchor.constraint(equalTo: video.topAnchor), shade.bottomAnchor.constraint(equalTo: video.bottomAnchor),
            shade.leadingAnchor.constraint(equalTo: video.leadingAnchor), shade.trailingAnchor.constraint(equalTo: video.trailingAnchor),
            info.topAnchor.constraint(equalTo: video.bottomAnchor, constant: -44), info.leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: 16),
            info.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -16),
            watchLabel.topAnchor.constraint(equalTo: info.bottomAnchor, constant: 14), watchLabel.leadingAnchor.constraint(equalTo: info.leadingAnchor),
            watchLabel.trailingAnchor.constraint(equalTo: plus.leadingAnchor, constant: -10), watchLabel.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16),
            plus.trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -14), plus.bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -16)])
        card.addAction(UIAction { [weak self] _ in self?.watch(g) }, for: .touchUpInside)
        card.accessibilityLabel = "Watch \(g.matchup)"
        DispatchQueue.main.async { pl.frame = video.bounds }
        video.layer.setNeedsLayout()
        LayoutHook.attach(to: video) { pl.frame = $0.bounds }
        startPreview(g)
        return card
    }

    /// Muted live picture on the hero, Wi-Fi only, never while the player is open.
    private func stopPreview() {
        preview.pause(); preview.replaceCurrentItem(with: nil); previewURL = nil
    }

    private func startPreview(_ g: Game) {
        guard Prefs.previews, Switcher.wifi, !Switcher.lean, Switcher.slots.isEmpty, PlayerVC.shared?.viewIfLoaded?.window == nil, let c = g.channels.first, let u = URL(string: c.url) else {
            stopPreview(); return
        }
        if previewURL == c.url { preview.play(); return }
        previewURL = c.url
        let item = AVPlayerItem(asset: AVURLAsset(url: u, options: ["AVURLAssetHTTPHeaderFieldsKey": ["User-Agent": Playlist.ua]]))
        item.preferredPeakBitRate = 1_500_000; item.preferredForwardBufferDuration = 2
        preview.replaceCurrentItem(with: item); preview.play()
    }

    private func dontMiss(_ g: Game) -> UIView {
        let c = Card()
        c.backgroundColor = UIColor(argb: 0xFF2A2010)
        let head = hstack([UIImageView(image: icon("bolt.fill", 14)), label("Don't miss", S.font(13, .bold), S.amber), UIView()], 6)
        head.arrangedSubviews[0].tintColor = S.amber
        let line = label("\(g.matchup) · \(g.scoreLine ?? "") · \(g.statusText)", S.font(15, .semibold), lines: 2)
        let slot = Switcher.slots.count < Switcher.max ? Switcher.slots.count + 1 : 2
        let put = SetupVC.small("plus", "Put in slot \(slot)") { [weak self] in
            if let ch = g.channels.first { Switcher.add(ch, game: g); Haptic.tick() }
            self?.build()
        }
        let no = SetupVC.small("xmark", "Not now") { [weak self] in self?.dismissed.insert(g.key); self?.build() }
        c.stack.addArrangedSubview(head); c.stack.addArrangedSubview(line)
        c.stack.addArrangedSubview(hstack([put, no, UIView()], 8))
        return c
    }

    // MARK: rows

    private func row(_ g: Game) -> UIView {
        let a = Logo(size: CGSize(width: 30, height: 30), round: true), h = Logo(size: CGSize(width: 30, height: 30), round: true)
        a.set(g.awayLogo, fallback: g.awayShort); h.set(g.homeLogo, fallback: g.homeShort)
        let logos = hstack([a, h], -6)
        let isLive = g.live(nowMs())
        let title = label(g.matchup, S.font(16, .semibold), lines: 2)
        let sub = label([g.scoreLine, isLive ? g.statusText : timeText(g.kickoff), g.channels.first?.name].compactMap { $0 }.joined(separator: " · "), S.font(13), isLive ? S.ink2 : S.dim)
        let bets = DeVig.bets(for: g)
        var right: [UIView] = []
        if !bets.isEmpty { right.append(pill("\(bets.count) BET\(bets.count == 1 ? "" : "S")", fg: S.amber, bg: UIColor(argb: 0x33FFB547))) }
        if isLive && Scores.close(g) { right.append(pill("CLOSE", fg: .white, bg: S.live)) }
        let details = vstack([title, sub] + (right.isEmpty ? [] : [hstack(right + [UIView()], 5)]), 5)
        let body = hstack([logos, details], 12)
        let b = RowButton(body, insets: UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 60))
        b.tap = { [weak self] in self?.watch(g) }
        if isLive || g.channels.isEmpty == false {
            let plus = addButton(g, small: true)
            plus.translatesAutoresizingMaskIntoConstraints = false; b.addSubview(plus)
            NSLayoutConstraint.activate([plus.trailingAnchor.constraint(equalTo: b.trailingAnchor, constant: -10), plus.centerYAnchor.constraint(equalTo: b.centerYAnchor)])
        }
        b.accessibilityLabel = "\(g.matchup), \(sub.text ?? "")"
        return b
    }

    private func addButton(_ g: Game, small: Bool = false) -> UIButton {
        let picked = inPicks(g)
        var c = UIButton.Configuration.filled()
        c.image = icon(picked ? "checkmark" : "plus", small ? 13 : 16, .bold); c.cornerStyle = .capsule
        c.baseBackgroundColor = picked ? S.green.withAlphaComponent(0.25) : S.well; c.baseForegroundColor = picked ? S.green : S.ink
        let b = UIButton(configuration: c, primaryAction: UIAction { [weak self] _ in
            guard let ch = g.channels.first else { return }
            if let i = Switcher.slots.firstIndex(where: { g.channels.contains($0.channel) }) { Switcher.remove(i) } else { Switcher.add(ch, game: g) }
            Haptic.tick(); self?.build()
        })
        b.accessibilityLabel = picked ? "Remove from picks" : "Add to picks"
        let s: CGFloat = 44
        b.widthAnchor.constraint(equalToConstant: s).isActive = true; b.heightAnchor.constraint(equalToConstant: s).isActive = true
        b.isHidden = g.channels.isEmpty
        return b
    }

    private func watch(_ g: Game) {
        guard let c = g.channels.first else { return }
        stopPreview()
        Switcher.play(c, game: g)
        PlayerVC.open()
    }
}

final class GradientView: UIView {
    override class var layerClass: AnyClass { CAGradientLayer.self }
    override init(frame: CGRect) {
        super.init(frame: frame)
        let g = layer as! CAGradientLayer
        g.colors = [UIColor.clear.cgColor, UIColor.clear.cgColor, S.card.cgColor]
        g.locations = [0, 0.45, 1]
    }
    required init?(coder: NSCoder) { fatalError() }
}

/// Calls back whenever a view lays out (keeps sublayers sized).
final class LayoutHook: UIView {
    private var f: ((UIView) -> Void)?
    static func attach(to v: UIView, _ f: @escaping (UIView) -> Void) {
        let h = LayoutHook(); h.f = f; h.isUserInteractionEnabled = false; h.frame = v.bounds
        h.autoresizingMask = [.flexibleWidth, .flexibleHeight]; v.addSubview(h)
    }
    override func layoutSubviews() { super.layoutSubviews(); if let s = superview { f?(s) } }
}
