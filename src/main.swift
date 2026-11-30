import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    var window: NSWindow!
    let multi = MultiView(frame: NSRect(x: 0, y: 0, width: 1280, height: 720))

    func applicationDidFinishLaunching(_ n: Notification) {
        buildMenu()
        window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1280, height: 720),
                          styleMask: [.titled, .closable, .resizable, .miniaturizable],
                          backing: .buffered, defer: false)
        window.title = "DeVig TV"
        window.backgroundColor = .black
        window.contentView = multi
        window.collectionBehavior = [.fullScreenPrimary]
        window.delegate = self
        window.setFrameAutosaveName("DeVigMain")
        window.center()
        window.makeKeyAndOrderFront(nil)
        window.makeFirstResponder(multi)
        NSApp.activate(ignoringOtherApps: true)

        // --playlist-file <path> loads a local test list without saving a link
        let args = CommandLine.arguments
        let file = args.firstIndex(of: "--playlist-file").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }
        Playlist.load(file: file) { [weak self] in self?.multi.restore() }
        if file == nil && Playlist.link == nil {
            multi.restore()
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { self.setLink(nil) }
        }
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }
    func applicationWillTerminate(_ n: Notification) {
        multi.save()
        multi.tiles.forEach { $0.release() }
    }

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
        let quit = NSMenuItem(title: "Quit DeVig TV", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        sub("DeVig TV", [quit])
        sub("Channels", [
            item("Pick Channel for This Screen", #selector(pick), "k"),
            item("Add a Screen", #selector(addScreen), "n"),
            item("Remove This Screen", #selector(removeScreen), "w", [.command, .shift]),
            .separator(),
            item("Set Playlist Link…", #selector(setLink(_:))),
            item("Reload Playlist", #selector(reload), "r"),
        ])
        let fs = NSMenuItem(title: "Enter Full Screen", action: #selector(NSWindow.toggleFullScreen(_:)), keyEquivalent: "f")
        fs.keyEquivalentModifierMask = [.command, .control]
        sub("View", [
            item("1 Big + 3 / Even 2×2", #selector(toggleEven), "e"),
            item("Move to Next Display (TV)", #selector(nextDisplay), "d"),
            fs,
        ])
        NSApp.mainMenu = main
    }

    @objc func pick() { multi.openPicker() }
    @objc func addScreen() { multi.addScreen() }
    @objc func removeScreen() { multi.removeFocused() }
    @objc func toggleEven() { multi.toggleEven() }
    @objc func reload() {
        Playlist.load { [weak self] in self?.multi.show("\(Playlist.channels.count) channels") }
    }

    /// The link is typed/pasted here on the Mac and kept only in this app's settings.
    @objc func setLink(_ sender: Any?) {
        let a = NSAlert()
        a.messageText = "Playlist link"
        a.informativeText = "Paste your IPTV playlist (M3U) link. It stays on this Mac."
        let f = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 380, height: 24))
        f.placeholderString = "http://…"
        a.accessoryView = f
        a.addButton(withTitle: "Save")
        a.addButton(withTitle: "Cancel")
        a.window.initialFirstResponder = f
        guard a.runModal() == .alertFirstButtonReturn else { return }
        let s = f.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard s.hasPrefix("http") else { return }
        Playlist.link = s
        multi.show("Loading channels…")
        Playlist.load { [weak self] in
            self?.multi.show("\(Playlist.channels.count) channels")
            self?.multi.restore()
        }
    }

    /// Sends the window to the next screen (e.g. the TV on HDMI) and makes it full screen there.
    @objc func nextDisplay() {
        let screens = NSScreen.screens
        guard screens.count > 1, let cur = window.screen, let i = screens.firstIndex(of: cur) else {
            multi.show("Only one display connected"); return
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
