import AppKit

/// Menu-bar scores: the closest live game in the bar, every live game in the menu.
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
        NotificationCenter.default.addObserver(forName: Library.changed, object: nil, queue: .main) { [weak self] _ in self?.refresh() }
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
            .sorted { (Scores.close($0) ? 0 : 1, $0.kickoff) < (Scores.close($1) ? 0 : 1, $1.kickoff) }
    }

    func refresh() {
        guard let b = item?.button else { return }
        let lg = liveGames
        let top = lg.first { short($0) != nil }
        let title: String
        if let top, let s = short(top) { title = s } else if !lg.isEmpty { title = "\(lg.count) live" } else { title = "" }
        b.image = NSImage(systemSymbolName: "sportscourt.fill", accessibilityDescription: "Slate")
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
        let lg = liveGames
        add(head(lg.isEmpty ? "NO GAMES ON NOW" : "LIVE NOW"), nil)
        for g in lg.prefix(12) {
            let s = short(g) ?? g.matchup
            let d = [g.match?.detail ?? "", g.channels.first?.name ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
            add(two(s, d)) { [weak self] in self?.bring { $0.play(g) } }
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
