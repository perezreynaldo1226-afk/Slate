import UIKit

/// Every channel: search, favorites first, group chips. Tap to watch, + to add to your picks, swipe to star.
final class ChannelsVC: UIViewController, UITableViewDataSource, UITableViewDelegate, UISearchResultsUpdating {
    private let table = UITableView(frame: .zero, style: .plain)
    private let chips = ChipRow()
    private var group: String? = "★"
    private var query = ""
    private var rows: [Channel] = []
    private var pending = false
    /// Set when choosing a channel for a pick instead of watching it.
    var onPick: ((Channel) -> Void)?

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
        table.rowHeight = 64; table.keyboardDismissMode = .onDrag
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
        var list = [Chip("All", on: group == nil)]
        list[0].tap = { [weak self] in self?.group = nil; self?.reload() }
        let fav = Chip("★ Favorites", on: group == "★"); fav.tap = { [weak self] in self?.group = "★"; Haptic.tick(); self?.reload() }
        list.append(fav)
        for g in Playlist.groups.prefix(60) {
            let c = Chip(g.name, on: group == g.name); c.tap = { [weak self] in self?.group = g.name; Haptic.tick(); self?.reload() }
            list.append(c)
        }
        chips.set(list)
        let base: [Channel]
        switch group {
        case "★": base = Favorites.list
        case let g?: base = Playlist.groups.first { $0.name == g }?.channels ?? []
        case nil: base = Favorites.list + Playlist.channels.filter { !Favorites.has($0) }
        }
        rows = query.isEmpty ? base : Playlist.search(query, in: group == nil ? nil : base)
        table.reloadData()
        if rows.isEmpty {
            let l = label(Playlist.channels.isEmpty ? "Loading channels…" : group == "★" && query.isEmpty ? "No favorites yet.\nSwipe a channel left to star it." : "Nothing matches", S.font(15), S.dim, lines: 0)
            l.textAlignment = .center; table.backgroundView = l
        } else { table.backgroundView = nil }
    }

    func updateSearchResults(for sc: UISearchController) {
        let q = sc.searchBar.text ?? ""
        guard q != query else { return }
        query = q; reload()
    }

    func tableView(_ t: UITableView, numberOfRowsInSection s: Int) -> Int { rows.count }
    func tableView(_ t: UITableView, cellForRowAt ip: IndexPath) -> UITableViewCell {
        let cell = t.dequeueReusableCell(withIdentifier: "c", for: ip) as! ChannelCell
        cell.set(rows[ip.row])
        return cell
    }
    func tableView(_ t: UITableView, didSelectRowAt ip: IndexPath) {
        t.deselectRow(at: ip, animated: true)
        if let onPick { onPick(rows[ip.row]); return }
        Switcher.play(rows[ip.row], game: nil)
        PlayerVC.open()
    }
    func tableView(_ t: UITableView, trailingSwipeActionsConfigurationForRowAt ip: IndexPath) -> UISwipeActionsConfiguration? {
        let c = rows[ip.row], on = Favorites.has(c)
        let a = UIContextualAction(style: .normal, title: on ? "Unstar" : "Star") { _, _, done in Favorites.toggle(c); Haptic.tick(); done(true) }
        a.backgroundColor = on ? S.faint : S.amber; a.image = icon(on ? "star.slash" : "star.fill", 16)
        return UISwipeActionsConfiguration(actions: [a])
    }
    func tableView(_ t: UITableView, contextMenuConfigurationForRowAt ip: IndexPath, point: CGPoint) -> UIContextMenuConfiguration? {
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
    private let logo = Logo(size: CGSize(width: 52, height: 36))
    private let name = label("", S.font(16, .semibold)), now = label("", S.font(13), S.dim)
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
        plus.widthAnchor.constraint(equalToConstant: 40).isActive = true
        let row = hstack([logo, vstack([hstack([name, star, UIView()], 5), now], 2), plus], 12)
        row.translatesAutoresizingMaskIntoConstraints = false
        contentView.addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 16), row.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -8),
                                     row.centerYAnchor.constraint(equalTo: contentView.centerYAnchor)])
    }
    required init?(coder: NSCoder) { fatalError() }

    func set(_ c: Channel) {
        channel = c
        name.text = c.name
        let nn = Library.epg.nowNext(c)
        now.text = nn?.now.map { "Now: " + $0.title } ?? c.group
        logo.set(c.logo, fallback: c.name)
        star.isHidden = !Favorites.has(c)
        let picked = Switcher.slots.contains { $0.channel == c }
        plus.setImage(icon(picked ? "checkmark.circle.fill" : "plus.circle", 22, .regular), for: .normal)
        plus.tintColor = picked ? S.green : S.dim
        plus.accessibilityLabel = picked ? "Remove from picks" : "Add to picks"
    }
}
