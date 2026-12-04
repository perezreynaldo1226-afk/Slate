import AppKit

/// The window: sidebar + one screen (Tonight / Upcoming in Sports mode, Channels / Guide in TV mode),
/// the player over everything while watching, and the options sheet.
final class Root: NSView {
    enum Screen { case tonight, upcoming, channels, guide }
    enum Mode { case sports, tv }
    let sidebar = Sidebar(frame: .zero)
    let tonight = TonightView(frame: .zero)
    let channels = ChannelsView(frame: .zero)
    let guide = GuideView(frame: .zero)
    let player = MultiView(frame: .zero)
    let sheet = SheetView(frame: .zero)
    let palette = PaletteView(frame: .zero)
    let betsView = BetsView(frame: .zero)
    private(set) var screen = Screen.tonight
    var sport: String?
    var mode: Mode { screen == .channels || screen == .guide ? .tv : .sports }
    private var lastOf: [Mode: Screen] = [.sports: .tonight, .tv: .channels]
    private var history: [Screen] = []
    private var playingSlots = false
    var guideGroup = 0 { didSet { guide.groupIndex = guideGroup } }

    /// The 4 multiview slots, kept as URLs so they survive a playlist refresh.
    var slots: [Channel?] = [nil, nil, nil, nil]
    var hasSlots: Bool { slots.contains { $0 != nil } }

    override var isFlipped: Bool { true }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.backgroundColor = S.bg.cgColor
        sidebar.root = self
        addSubview(sidebar)
        for v in [tonight, channels, guide] as [Canvas] { v.root = self; v.autoresizingMask = [.width, .height]; v.isHidden = true; addSubview(v) }
        betsView.root = self
        betsView.autoresizingMask = [.width, .height]
        betsView.isHidden = true
        addSubview(betsView)
        betsView.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: betsView))
        player.root = self
        player.autoresizingMask = [.width, .height]
        player.isHidden = true
        addSubview(player)
        sheet.autoresizingMask = [.width, .height]
        sheet.isHidden = true
        sheet.onClose = { [weak self] in self?.refocus() }
        addSubview(sheet)
        palette.root = self
        palette.autoresizingMask = [.width, .height]
        palette.isHidden = true
        addSubview(palette)
        sheet.addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .activeInKeyWindow, .inVisibleRect], owner: sheet))
        NotificationCenter.default.addObserver(forName: Library.changed, object: nil, queue: .main) { [weak self] _ in self?.relinkSlots() }
    }
    required init?(coder: NSCoder) { fatalError() }

    /// Everything in the window drawn at this size (⌘- / ⌘= / ⌘0). Default a touch smaller than 1:1.
    static let defaultZoom: CGFloat = 0.87
    var zoom: CGFloat = CGFloat(UserDefaults.standard.object(forKey: "zoom") as? Double ?? Double(Root.defaultZoom)) {
        didSet {
            zoom = min(1.3, max(0.7, (zoom * 100).rounded() / 100))
            UserDefaults.standard.set(Double(zoom), forKey: "zoom")
            setFrameSize(frame.size)
            needsLayout = true
            for v in subviews { v.needsDisplay = true }
        }
    }
    override func setFrameSize(_ n: NSSize) {
        super.setFrameSize(n)
        setBoundsSize(NSSize(width: n.width / zoom, height: n.height / zoom))
    }

    override func layout() {
        super.layout()
        sidebar.frame = NSRect(x: 0, y: 0, width: S.sidebarW, height: bounds.height)
        let content = NSRect(x: S.sidebarW, y: 0, width: bounds.width - S.sidebarW, height: bounds.height)
        for v in [tonight, channels, guide, betsView] as [NSView] { v.frame = content }
        for v in [player, sheet, palette] as [NSView] { v.frame = bounds }
    }

    var current: NSView { !player.isHidden ? player : betsView.isOpen ? betsView : view(screen) }
    private func view(_ s: Screen) -> Canvas { s == .tonight || s == .upcoming ? tonight : s == .channels ? channels : guide }

    func refocus() { window?.makeFirstResponder(current) }

    func show(_ s: Screen) {
        if !player.isHidden { closePlayer(record: false) }
        betsView.isHidden = true
        if s != screen { history.append(screen); if history.count > 10 { history.removeFirst() } }
        let old = view(screen)
        screen = s
        lastOf[mode] = s
        if s == .guide { guide.groupIndex = guideGroup }
        tonight.upcoming = s == .upcoming
        tonight.sport = s == .upcoming ? nil : sport
        for v in [tonight, channels, guide] as [Canvas] { v.isHidden = v !== view(s) }
        if old !== view(s) { old.hidden() }
        view(s).needsLayout = true
        view(s).shown()
        sidebar.needsDisplay = true
        refocus()
    }

    func back() {
        let s = history.popLast() ?? .tonight
        show(s == screen ? .tonight : s)
        history.removeLast() // show() pushed the screen we left
    }

    // MARK: slots

    func loadSlots() {
        let urls = UserDefaults.standard.stringArray(forKey: "slots") ?? []
        slots = (0..<4).map { i in i < urls.count ? Channel.placeholder(url: urls[i]) : nil }
        relinkSlots()
    }
    private func saveSlots() { UserDefaults.standard.set(slots.map { $0?.url ?? "" }, forKey: "slots") }
    private func relinkSlots() {
        guard !Playlist.channels.isEmpty else { return }
        var changed = false
        for i in 0..<4 { if let s = slots[i], let real = Playlist.channels.first(where: { $0 == s }), real !== s { slots[i] = real; changed = true } }
        if changed { channels.needsDisplay = true }
    }

    func setSlot(_ i: Int, _ c: Channel?) { slots[i] = c; saveSlots(); channels.needsDisplay = true }

    func addToSlot(_ c: Channel) {
        if let i = slots.firstIndex(where: { $0 == c }) { setSlot(i, nil); toast("\(c.name) removed from slot \(i + 1)"); return }
        guard let i = slots.firstIndex(where: { $0 == nil }) else { toast("All 4 slots are full · pick a slot and press ⏎ to clear it"); return }
        setSlot(i, c)
        toast("\(c.name) → slot \(i + 1)")
    }

    // MARK: playing

    func play(_ g: Game) {
        guard let first = Picks.preferred(g) ?? g.channels.first else { return }
        watchAlone(first, zap: g.channels)
    }

    func watchAlone(_ c: Channel, zap: [Channel]) {
        playingSlots = false
        openPlayer([c], zap: zap)
    }

    func watchSlots() {
        let list = slots.compactMap { $0 }
        guard !list.isEmpty else { toast("Add channels to the slots first (⏎ on a channel)"); return }
        playingSlots = true
        openPlayer(list, zap: Playlist.channels)
    }

    private func openPlayer(_ list: [Channel], zap: [Channel]) {
        sheet.isHidden = true
        view(screen).hidden()
        sidebar.isHidden = true
        player.zap = zap
        player.isHidden = false
        player.frame = bounds
        player.load(list)
        list.forEach(PaletteView.remember)
        player.wake()
        window?.makeFirstResponder(player)
    }

    func closePlayer(record: Bool = true) {
        guard !player.isHidden else { return }
        if playingSlots {
            let now = player.channels
            slots = (0..<4).map { $0 < now.count ? now[$0] : nil }
            saveSlots()
        }
        player.stopAll()
        player.restoreChrome()
        player.isHidden = true
        sidebar.isHidden = false
        for v in [tonight, channels, guide] as [Canvas] { v.isHidden = betsView.isOpen || v !== view(screen) }
        if !betsView.isOpen { view(screen).shown() }
        refocus()
    }

    func setMode(_ m: Mode) {
        guard m != mode || !player.isHidden else { return }
        show(lastOf[m] ?? (m == .sports ? .tonight : .channels))
    }

    /// My bets from DeVig (read-only): a page of its own, like Tonight. Esc goes back to where you were.
    func showBets() {
        palette.close(refocus: false); sheet.isHidden = true
        if !player.isHidden { closePlayer(record: false) }
        if betsView.isOpen { refocus(); return }
        view(screen).isHidden = true; view(screen).hidden()
        betsView.open()
        sidebar.needsDisplay = true
    }

    /// ⌘K: jump to anything. Pressing it again closes it.
    func openSearch() {
        if palette.isOpen { palette.close(); return }
        sheet.isHidden = true
        palette.open()
    }

    /// Right-click menu for a game: a real Mac menu.
    func gameMenu(_ g: Game) -> NSMenu {
        let m = NSMenu()
        func add(_ t: String, _ run: @escaping () -> Void) {
            let i = NSMenuItem(title: t, action: #selector(MenuAction.go), keyEquivalent: "")
            let a = MenuAction(run); i.target = a; i.representedObject = a
            m.addItem(i)
        }
        add("Watch") { [weak self] in self?.play(g) }
        if let c = g.channels.first {
            add(slots.contains { $0 == c } ? "Remove from Multiview" : "Add to Multiview") { [weak self] in self?.addToSlot(c) }
        }
        if g.channels.count > 1 {
            m.addItem(.separator())
            for c in g.channels.prefix(6) { add("Watch on \(c.name)") { [weak self] in Picks.record(g, c); self?.watchAlone(c, zap: g.channels) } }
        }
        return m
    }

    // MARK: sheets

    func toast(_ t: String) {
        if !player.isHidden { player.show(t); return }
        let l = Toast.shared
        l.show(t, in: self)
    }

    func gameOptions(_ g: Game) {
        var items = [SheetView.Item(title: "▶  Watch") { [weak self] in self?.play(g) }]
        if let c = g.channels.first {
            items.append(.init(title: slots.contains { $0 == c } ? "Remove from multiview" : "Add to multiview") { [weak self] in self?.addToSlot(c) })
        }
        for c in g.channels.prefix(5) where g.channels.count > 1 {
            items.append(.init(title: "Watch on \(c.name)") { [weak self] in Picks.record(g, c); self?.watchAlone(c, zap: g.channels) })
        }
        let when = g.live(nowMs()) ? "Live now" : Fmt.ampm(g.start)
        sheet.open(g.matchup, when + (g.league.isEmpty ? "" : "  ·  " + g.league), items)
    }

    func channelOptions(_ c: Channel, zap: [Channel], show s: Show? = nil) {
        let inSlot = slots.contains { $0 == c }
        var items = [SheetView.Item(title: "▶  Watch now") { [weak self] in self?.watchAlone(c, zap: zap) },
                     .init(title: inSlot ? "Remove from multiview" : "Add to multiview") { [weak self] in self?.addToSlot(c) }]
        if hasSlots { items.append(.init(title: "Watch the multiview") { [weak self] in self?.watchSlots() }) }
        let sub = s.map { $0.title + "  ·  " + Fmt.range($0.start, $0.stop) } ?? c.group
        sheet.open(c.name, sub, items)
    }

    func settings() {
        let n = Playlist.channels.count
        let guideOn = !Library.epg.isEmpty
        let items: [SheetView.Item] = [
            .init(title: "Refresh channels now") { [weak self] in
                self?.toast("Refreshing channels…")
                Library.reloadPlaylist { self?.toast("\(Playlist.channels.count) channels") }
            },
            .init(title: "Reload the guide") { [weak self] in self?.toast("Loading the guide…"); Library.loadGuide() },
            .init(title: "Change playlist link") { [weak self] in self?.askLink(guide: false) },
            .init(title: "Change guide link") { [weak self] in self?.askLink(guide: true) },
            .init(title: player.even ? "Multiview: even 2×2" : "Multiview: 1 big + 3") { [weak self] in
                guard let self else { return }
                self.player.even.toggle()
                self.toast(self.player.even ? "Multiview: even 2×2" : "Multiview: 1 big + 3")
            },
            .init(title: "Move to the next display (TV)") { (NSApp.delegate as? AppDelegate)?.nextDisplay() },
            .init(title: DeVig.linked ? "DeVig: linked · change TV code" : "Link DeVig (TV code from your phone)") { [weak self] in self?.askDeVigCode() },
            .init(title: StatusBar.shared.enabled ? "Scores in the menu bar: on" : "Scores in the menu bar: off") { [weak self] in
                StatusBar.shared.enabled.toggle()
                self?.toast(StatusBar.shared.enabled ? "Scores in the menu bar" : "Menu bar scores hidden")
            },
            .init(title: Spoilers.label) { [weak self] in Spoilers.next(); self?.settings() },
            .init(title: Quiet.label) { [weak self] in Quiet.on.toggle(); self?.settings() },
            .init(title: Enhance.label) { [weak self] in
                if Enhance.supported { Enhance.next() }; self?.settings()
            },
            .init(title: Loudness.label) { [weak self] in
                if Loudness.supported { Loudness.on.toggle() }; self?.settings()
            },
            .init(title: "Allow one phone setup transfer") { [weak self] in
                let a = NSAlert(); a.messageText = "Allow unencrypted setup transfer?"
                a.informativeText = "Provider credentials will travel over unencrypted HTTP. Only continue on a trusted private network. One paired phone may copy setup within 60 seconds."
                a.addButton(withTitle: "Cancel"); a.addButton(withTitle: "Allow once")
                if a.runModal() == .alertSecondButtonReturn { Link.allowSetupOnce(); self?.toast("Setup transfer allowed for 60 seconds") }
            },
            .init(title: "Revoke all paired phones") { [weak self] in
                let a = NSAlert(); a.messageText = "Revoke all paired phones?"
                a.informativeText = "Every phone will need to pair again."
                a.addButton(withTitle: "Revoke"); a.addButton(withTitle: "Cancel")
                if a.runModal() == .alertFirstButtonReturn { self?.toast(Link.revokeAll() ? "All phones unlinked" : "Could not save pairing changes") }
            },
            .init(title: "Playback diagnostics") { [weak self] in self?.showPlaybackDiagnostics() },
            .init(title: "Provider connections: \(Pool.providerLimit)") { [weak self] in
                let next = Pool.providerLimit % 8 + 1
                guard next >= Pool.activeCount() else { self?.toast("Close active screens before lowering the limit"); return }
                Pool.providerLimit = next; self?.settings()
            },
            .init(title: "Streams kept warm: \(Pool.capacity)" + (Pool.capacity == 0 ? " (instant switching off)" : "  ·  lower it if your provider limits connections")) { [weak self] in
                Pool.capacity = (Pool.capacity + 1) % 5; self?.settings()
            },
        ]
        sheet.open("Settings", "\(n) channels  ·  guide \(guideOn ? "on" : "off")", items)
    }

    /// The TV code from DeVig on the phone (Profile → TV). Read-only access to open bets; kept on this Mac.
    private func showPlaybackDiagnostics() {
        var lines = ["Allocated players: \(Pool.open)/\(Pool.limit)", "Active players: \(Pool.activeCount())", "Mini-player: \(MiniPlayer.shared.hasStream ? "On" : "Off")"]
        for (i, tile) in player.tiles.enumerated() {
            let first = tile.firstFrame.map { String(format: "%.2f s", $0) } ?? "Unavailable"
            lines.append("Screen \(i + 1): \(tile.health) · \(tile.res) · \(tile.fps) fps · \(String(format: "%.1f", tile.mbps)) Mbps · first picture \(first)")
        }
        let report = lines.joined(separator: "\n")
        let a = NSAlert()
        a.messageText = "Playback diagnostics"
        a.informativeText = report
        a.addButton(withTitle: "Done")
        a.addButton(withTitle: "Copy report")
        if a.runModal() == .alertSecondButtonReturn {
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(report, forType: .string)
        }
        refocus()
    }

    func askDeVigCode() {
        let a = NSAlert()
        a.messageText = "Link DeVig"
        a.informativeText = "Type the TV code from DeVig on your phone (Profile → TV). Slate only reads your open bets and the games they're in. Leave empty to unlink."
        let f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        f.placeholderString = "TV code"
        a.accessoryView = f
        a.addButton(withTitle: "Link")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { refocus(); return }
        DeVig.code = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        toast(DeVig.linked ? "Linking DeVig…" : "DeVig unlinked")
        refocus()
    }

    /// Links are typed/pasted here on the Mac and kept only in this app's settings.
    func askLink(guide: Bool) {
        let a = NSAlert()
        a.messageText = guide ? "Guide link" : "Playlist link"
        a.informativeText = guide ? "XMLTV guide link (leave empty to use the playlist's own). It stays on this Mac."
                                  : "Paste your IPTV playlist (M3U) link. It stays on this Mac."
        let f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        f.placeholderString = "http://…"
        a.accessoryView = f
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { refocus(); return }
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        if guide {
            Secrets.set("epg_url", s)
            toast("Loading the guide…")
            Library.loadGuide()
        } else {
            guard s.hasPrefix("http") else { refocus(); return }
            Playlist.link = s
            toast("Loading channels…")
            Library.reloadPlaylist { [weak self] in self?.toast("\(Playlist.channels.count) channels") }
        }
        refocus()
    }
}

/// Small message at the bottom of the screens (not the player).
final class Toast: NSTextField {
    static let shared: Toast = {
        let t = Toast(labelWithString: "")
        t.wantsLayer = true
        t.drawsBackground = true
        t.backgroundColor = NSColor(argb: 0xF0FFFFFF)
        t.textColor = T.onFocus
        t.font = T.f(16, .semibold)
        t.alignment = .center
        t.layer?.cornerRadius = 18
        return t
    }()
    private var hide: DispatchWorkItem?
    func show(_ s: String, in v: NSView) {
        stringValue = s
        if superview !== v { removeFromSuperview(); v.addSubview(self) }
        sizeToFit()
        let w = frame.width + 48
        frame = NSRect(x: (v.bounds.width - w) / 2, y: 24, width: w, height: 36)
        isHidden = false
        hide?.cancel()
        let h = DispatchWorkItem { [weak self] in self?.isHidden = true }
        hide = h
        DispatchQueue.main.asyncAfter(deadline: .now() + 2.5, execute: h)
    }
}

/// Lets a menu item run a closure.
final class MenuAction: NSObject {
    let run: () -> Void
    init(_ r: @escaping () -> Void) { run = r }
    @objc func go() { run() }
}
