import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    let root = Root(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))
    var player: MultiView { root.player }

    func applicationDidFinishLaunching(_ n: Notification) {
        if EnhanceTest.on { EnhanceTest.run(); return }   // public test stream only: no window, no provider
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable, .fullSizeContentView],
                          backing: .buffered, defer: false)
        window.title = "Slate"
        window.titleVisibility = .hidden
        window.titlebarAppearsTransparent = true
        window.appearance = NSAppearance(named: .darkAqua)
        window.backgroundColor = S.bg
        window.contentView = root
        window.contentMinSize = NSSize(width: 1000, height: 600)
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        window.setFrameAutosaveName("DeVigMain")
        if window.frame.width < 960 { window.setContentSize(NSSize(width: 1280, height: 720)); window.center() }
        if SelfTest.on { window.orderBack(nil) } else {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        }
        root.loadSlots()
        root.show(.tonight)

        // --playlist-file <path> loads a local test list without saving a link
        let args = CommandLine.arguments
        let file = args.firstIndex(of: "--playlist-file").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        Library.start(file: file)
        DeVig.start()
        if !SelfTest.on { Link.start(root) }
        MediaKeys.start(root.player)
        Loudness.player = root.player
        if !SelfTest.on { Loudness.start() }
        if !SelfTest.on {
            StatusBar.shared.start(root)
            DeVig.setUpAlerts()
        }
        NotificationCenter.default.addObserver(forName: DeVig.changed, object: nil, queue: .main) { [weak self] _ in
            self?.root.sidebar.needsDisplay = true; self?.root.tonight.needsDisplay = true
        }
        if SelfTest.shots { SelfTest.runShots(root) } else if SelfTest.on { SelfTest.run(root) }
        if file == nil && Playlist.link == nil {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.root.askLink(guide: false) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) { root.closePlayer(); MiniPlayer.shared.stop() }

    // MARK: menu

    private func buildMenu() {
        let main = NSMenu()
        func sub(_ title: String, _ items: [NSMenuItem]) {
            let it = NSMenuItem(title: title, action: nil, keyEquivalent: "")
            let m = NSMenu(title: title)
            items.forEach(m.addItem)
            it.submenu = m
            main.addItem(it)
        }
        func item(_ t: String, _ a: Selector, _ k: String = "", _ mods: NSEvent.ModifierFlags = .command) -> NSMenuItem {
            let i = NSMenuItem(title: t, action: a, keyEquivalent: k)
            i.keyEquivalentModifierMask = mods
            i.target = self
            return i
        }
        let quit = NSMenuItem(title: "Quit Slate", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        sub("Slate", [item("Settings…", #selector(settings), ","), .separator(), quit])
        // Edit menu so ⌘V / ⌘C / ⌘A work in the search and link fields
        let edit = [("Cut", #selector(NSText.cut(_:)), "x"), ("Copy", #selector(NSText.copy(_:)), "c"),
                    ("Paste", #selector(NSText.paste(_:)), "v"), ("Select All", #selector(NSText.selectAll(_:)), "a")]
            .map { NSMenuItem(title: $0.0, action: $0.1, keyEquivalent: $0.2) }
        sub("Edit", edit)
        sub("Go", [
            item("Sports", #selector(goSports), "1"),
            item("TV", #selector(goTV), "2"),
            .separator(),
            item("Tonight", #selector(goHome), "t", [.command, .shift]),
            item("Upcoming", #selector(goUpcoming), "u", [.command, .shift]),
            item("Channels", #selector(goChannels), "c", [.command, .shift]),
            item("Guide", #selector(goGuide), "g", [.command, .shift]),
            .separator(),
            item("Search", #selector(search), "k"),
            item("Watch Multiview", #selector(watch), "4"),
            item("My Bets", #selector(bets), "b"),
            item("Back", #selector(goBack), "["),
        ])
        sub("Player", [
            item("Pick Channel for This Screen", #selector(pick), "p"),
            item("Add a Screen", #selector(addScreen), "n"),
            item("Remove This Screen", #selector(removeScreen), "w", [.command, .shift]),
            item("1 Big + 3 / Even 2×2", #selector(toggleEven), "e"),
            .separator(),
            item("Pop Out (Picture in Picture)", #selector(popOut), "p", [.command, .shift]),
            item("Close Mini Player", #selector(closeMini), "w", [.command, .option]),
        ])
        let fs = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fs.keyEquivalentModifierMask = [.command, .control]
        sub("View", [item("Bigger", #selector(zoomIn), "="), item("Smaller", #selector(zoomOut), "-"), item("Default Size", #selector(zoomReset), "0"), .separator(),
                     item("Move to Next Display (TV)", #selector(nextDisplay), "d"), fs])
        NSApp.mainMenu = main
    }

    @objc func settings() { root.settings() }
    @objc func goHome() { root.sport = nil; root.show(.tonight) }
    @objc func goUpcoming() { root.show(.upcoming) }
    @objc func goSports() { root.setMode(.sports) }
    @objc func goTV() { root.setMode(.tv) }
    @objc func search() { root.openSearch() }
    @objc func goBack() { if !player.isHidden { root.closePlayer() } else { root.back() } }
    @objc func goChannels() { root.show(.channels) }
    @objc func goGuide() { root.show(.guide) }
    @objc func watch() { root.watchSlots() }
    @objc func pick() { if !player.isHidden { player.openPicker() } }
    @objc func addScreen() { if !player.isHidden { player.addScreen() } }
    @objc func removeScreen() { if !player.isHidden { player.removeFocused() } }
    @objc func toggleEven() { player.toggleEven() }
    @objc func bets() { root.showBets() }
    @objc func zoomIn() { root.zoom += 0.05 }
    @objc func zoomOut() { root.zoom -= 0.05 }
    @objc func zoomReset() { root.zoom = Root.defaultZoom }
    @objc func popOut() { if !player.isHidden { player.popOut() } else { root.toast("Start watching something first") } }
    @objc func closeMini() { MiniPlayer.shared.stop() }

    /// Sends the window to the next screen (e.g. the TV on HDMI) and makes it full screen there.
    @objc func nextDisplay() {
        let screens = NSScreen.screens
        guard screens.count > 1, let cur = window.screen, let i = screens.firstIndex(of: cur) else {
            root.toast("Only one display connected"); return
        }
        let target = screens[(i + 1) % screens.count]
        let wasFull = window.styleMask.contains(.fullScreen)
        let go = {
            self.window.setFrame(target.visibleFrame, display: true)
            self.window.toggleFullScreen(nil)
        }
        if wasFull {
            window.toggleFullScreen(nil)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: go)
        } else { go() }
    }
}

let app = NSApplication.shared
app.setActivationPolicy(.regular)
let delegate = AppDelegate()
app.delegate = delegate
app.run()
