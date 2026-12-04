import UIKit

/// Every channel: search, favorites first, group chips. Tap to watch, + to add to your picks, swipe to star.
final class ChannelsVC: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating {
    private let table = UITableView(frame: .zero, style: .plain)
    private let chips = ChipRow()
    private var group: String? = "★"
    private var query = ""
    private var rows: [Channel] = []
    private var pending = false
    private var chipGroups: [String] = []
    private var chipsBuilt = false
    private var searchWork: DispatchWorkItem?
    /// Set when choosing a channel for a pick instead of watching it. Then the list is split: games up top, all channels below.
    var onPick: ((Channel, Game?) -> Void)?
    private var games: [Game] = []
    private var picking: Bool { onPick != nil }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = S.bg
        let sc = UISearchController(searchResultsController: nil)
        sc.searchResultsUpdater = self; sc.obscuresBackgroundDuringPresentation = false
        sc.searchBar.placeholder = "Channel, team or show"
        navigationItem.searchController = sc
        navigationItem.hidesSearchBarWhenScrolling = false

        chips.frame = CGRect(x: 0, y: 0, width: view.bounds.width, height: 48)
        chips.contentInset = UIEdgeInsets(top: 6, left: 0, bottom: 6, right: 0)
        table.tableHeaderView = chips
        table.backgroundColor = S.bg; table.separatorColor = S.line
        table.dataSource = self; table.delegate = self
        table.register(ChannelCell.self, forCellReuseIdentifier: "c")
        table.register(GameCell.self, forCellReuseIdentifier: "g")
        table.sectionHeaderTopPadding = 0
        table.rowHeight = 76; table.keyboardDismissMode = .onDrag
        table.contentInset.bottom = 70
        table.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(table)
        NSLayoutConstraint.activate([table.topAnchor.constraint(equalTo: view.topAnchor), table.bottomAnchor.constraint(equalTo: view.bottomAnchor),
                                     table.leadingAnchor.constraint(equalTo: view.leadingAnchor), table.trailingAnchor.constraint(equalTo: view.trailingAnchor)])
        for n in [Library.changed, Favorites.changed, Switcher.changed, Images.loaded] {
            NotificationCenter.default.addObserver(self, selector: #selector(soon), name: n, object: nil)
        }
        if Favorites.list.isEmpty { group = nil }
        reload()
    }

    @objc private func soon() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in self?.pending = false; self?.reload() }
    }

    private func reload() {
        let names = Playlist.groups.map(\.name)
        if !chipsBuilt || names != chipGroups {
        chipGroups = names; chipsBuilt = true
        var list = [Chip("All", on: group == nil)]
        list[0].tap = { [weak self] in self?.group = nil; self?.reload() }
        let fav = Chip("★ Favorites", on: group == "★"); fav.tap = { [weak self] in self?.group = "★"; Haptic.tick(); self?.reload() }
        list.append(fav)
        for g in Playlist.groups {
            let c = Chip(g.name, on: group == g.name); c.tap = { [weak self] in self?.group = g.name; Haptic.tick(); self?.reload() }
            list.append(c)
        }
        chips.set(list)
        }
        for (i, view) in chips.stack.arrangedSubviews.enumerated() {
            guard let chip = view as? Chip else { continue }
            chip.on = i == 0 ? group == nil : i == 1 ? group == "★" : group == chipGroups[i - 2]
        }
        let base: [Channel]
        switch group {
        case "★": base = Favorites.list
        case let g?: base = Playlist.groups.first { $0.name == g }?.channels ?? []
        case nil: base = Favorites.list + Playlist.channels.filter { !Favorites.has($0) }
        }
        rows = query.isEmpty ? base : Playlist.search(query, in: group == nil ? nil : base)
        games = picking ? pickGames() : []
        table.reloadData()
        if rows.isEmpty && games.isEmpty {
            let l = label(Playlist.channels.isEmpty ? "Loading channels…" : group == "★" && query.isEmpty ? "No favorites yet.\nSwipe a channel left to star it." : "Nothing matches", S.font(15), S.dim, lines: 0)
            l.textAlignment = .center; table.backgroundView = l
        } else { table.backgroundView = nil }
    }

    func updateSearchResults(for sc: UISearchController) {
        let q = sc.searchBar.text ?? ""
        guard q != query else { return }
        searchWork?.cancel()
        query = q
        let work = DispatchWorkItem { [weak self] in self?.reload() }
        searchWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.15, execute: work)
    }

    /// Live games first (closest and most exciting on top), then ones starting in the next 3 hours. Search matches teams too.
    private func pickGames() -> [Game] {
        let now = nowMs(), q = query.lowercased()
        let gs = Library.games.filter { !$0.replay && !$0.channels.isEmpty && ($0.live(now) || ($0.start > now && $0.start < now + 3 * 3_600_000)) }
            .filter { q.isEmpty || $0.matchup.lowercased().contains(q) || $0.nickAway.lowercased().contains(q) || $0.nickHome.lowercased().contains(q) }
        let live = gs.filter { $0.live(now) }.sorted { Scores.excitement($0) < Scores.excitement($1) }
        return live + gs.filter { !$0.live(now) }.sorted { $0.start < $1.start }
    }

    private func isGames(_ s: Int) -> Bool { picking && s == 0 && !games.isEmpty }
    func numberOfSections(in t: UITableView) -> Int { picking && !games.isEmpty ? 2 : 1 }
    func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { isGames(s) ? games.count : rows.count }
    func tableView(_ t: UITableView, heightForHeaderInSection s: Int) -> CGFloat { numberOfSections(in: t) > 1 ? 40 : 0 }
    func tableView(_ t: UITableView, viewForHeaderInSection s: Int) -> UIView? {
        guard numberOfSections(in: t) > 1 else { return nil }
        let live = games.filter { $0.live(nowMs()) }.count
        let v = UIView(); v.backgroundColor = S.bg
        let l = section(isGames(s) ? (live > 0 ? "Games · \(live) live" : "Games") : "All channels")
        l.translatesAutoresizingMaskIntoConstraints = false; v.addSubview(l)
        NSLayoutConstraint.activate([l.leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 16), l.bottomAnchor.constraint(equalTo: v.bottomAnchor, constant: -6)])
        return v
    }
    func tableView(_ t: UITableView, heightForRowAt ip: IndexPath) -> CGFloat { isGames(ip.section) ? 88 : 76 }
    func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        if isGames(ip.section) {
            let cell = t.dequeueReusableCell(withIdentifier: "g", for: ip) as! GameCell
            cell.set(games[ip.row])
            return cell
        }
        let cell = t.dequeueReusableCell(withIdentifier: "c", for: ip) as! ChannelCell
        cell.set(rows[ip.row], picking: picking)
        return cell
    }
    func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        t.deselectRow(at: ip, animated: true)
        if isGames(ip.section) { let g = games[ip.row]; if let c = g.channels.first { onPick?(c, g) }; return }
        if let onPick { onPick(rows[ip.row], nil); return }
        Switcher.play(rows[ip.row], game: nil)
        PlayerVC.open()
    }
    func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt ip: IndexPath) -> UISwipeActionsConfiguration? {
        if isGames(ip.section) { return nil }
        let c = rows[ip.row], on = Favorites.has(c)
        let a = UIContextualAction(style: .normal, title: on ? "Unstar" : "Star") { _, _, done in Favorites.toggle(c); Haptic.tick(); done(true) }
        a.backgroundColor = on ? S.faint : S.amber; a.image = icon(on ? "star.slash" : "star.fill", 16)
        return UISwipeActionsConfiguration(actions: [a])
    }
    func tableView(_ t: UITableView, contextMenuConfigurationForRowAt ip: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
        if isGames(ip.section) || picking { return nil }
        let c = rows[ip.row]
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [
                UIAction(title: "Watch", image: icon("play.fill", 14)) { _ in Switcher.play(c, game: nil); PlayerVC.open() },
                UIAction(title: "Add to picks", image: icon("plus", 14)) { _ in Switcher.add(c, game: nil); Haptic.tick() },
                UIAction(title: Favorites.has(c) ? "Unstar" : "Star", image: icon("star", 14)) { _ in Favorites.toggle(c) }])
        }
    }
}

final class ChannelCell: UITableViewCell {
    private let logo = Logo(size: CGSize(width: 64, height: 46))
    private let name = label("", S.font(16, .semibold), lines: 2), now = label("", S.font(13), S.dim)
    private let star = UIImageView(image: icon("star.fill", 11))
    private let plus = UIButton(type: .system)
    private var channel: Channel?

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = S.bg
        selectedBackgroundView = { let v = UIView(); v.backgroundColor = S.cardHi; return v }()
        star.tintColor = S.amber; star.setContentHuggingPriority(.required, for: .horizontal)
        plus.tintColor = S.ink
        plus.addAction(UIAction { [weak self] _ in
            guard let c = self?.channel else { return }
            if let i = Switcher.slots.firstIndex(where: { $0.channel == c }) { Switcher.remove(i) } else { Switcher.add(c, game: nil) }
            Haptic.tick()
        }, for: .touchUpInside)
        plus.widthAnchor.constraint(equalToConstant: 44).isActive = true
        plus.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        let row = hstack([logo, vstack([hstack([name, star, UIView()], 5), now], 2), plus], 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16), row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
                                     row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ c: Channel, picking: Bool = false) {
        channel = c
        plus.isHidden = picking
        name.text = c.name
        let nn = Library.epg.nowNext(c)
        now.text = nn?.now.map { "Now: " + $0.title } ?? c.group
        logo.set(c.logo, fallback: c.name)
        star.isHidden = !Favorites.has(c)
        let picked = Switcher.slots.contains { $0.channel == c }
        plus.setImage(icon(picked ? "checkmark.circle.fill" : "plus.circle", 22, .regular), for: .normal)
        plus.tintColor = picked ? S.green : S.accent
        plus.accessibilityLabel = picked ? "Remove from picks" : "Add to picks"
    }
}

/// A matchup in the pick chooser: team badges, score or start time, and the channel it's on.
final class GameCell: UITableViewCell {
    private let a = Logo(size: CGSize(width: 30, height: 30), round: true), h = Logo(size: CGSize(width: 30, height: 30), round: true)
    private let title = label("", S.font(16, .semibold), lines: 2), sub = label("", S.font(13), S.dim)
    private let badge = PaddedLabel()

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
        super.init(style: style, reuseIdentifier: reuseIdentifier)
        backgroundColor = S.bg
        selectedBackgroundView = { let v = UIView(); v.backgroundColor = S.cardHi; return v }()
        badge.font = S.font(11, .heavy); badge.textAlignment = .center; badge.layer.cornerRadius = 6; badge.clipsToBounds = true
        badge.inset = UIEdgeInsets(top: 0, left: 8, bottom: 0, right: 8); badge.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        badge.setContentCompressionResistancePriority(.required, for: .horizontal); badge.heightAnchor.constraint(equalToConstant: 20).isActive = true
        badge.setContentHuggingPriority(.required, for: .horizontal)
        let logos = hstack([a, h], -6); logos.widthAnchor.constraint(equalToConstant: 52).isActive = true
        let details = vstack([title, sub, hstack([badge, UIView()], 4)], 3)
        let row = hstack([logos, details], 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16), row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -16),
                                     row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ g: Game) {
        let live = g.live(nowMs())
        a.set(g.awayLogo, fallback: g.awayShort); h.set(g.homeLogo, fallback: g.homeShort)
        title.text = g.matchup
        sub.text = [g.scoreLine, live ? g.statusText : nil, g.channels.first?.name].compactMap { $0 }.joined(separator: " · ")
        let picked = Switcher.slots.contains { s in g.channels.contains { $0 == s.channel } }
        if picked { badge.text = "ON"; badge.textColor = S.green; badge.backgroundColor = S.green.withAlphaComponent(0.18) }
        else if live { badge.text = "LIVE"; badge.textColor = .white; badge.backgroundColor = S.live }
        else { badge.text = timeText(g.kickoff); badge.textColor = S.ink2; badge.backgroundColor = S.card; badge.font = S.font(11, .bold) }
        if picked || live { badge.font = S.font(11, .heavy) }
        accessibilityLabel = "\(g.matchup), \(sub.text ?? "")"
    }
}
