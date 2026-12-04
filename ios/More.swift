import UIKit

/// Settings: playback, alerts, data, TV service, DeVig code.
final class MoreVC: PageVC {
    override func viewDidLoad() {
        super.viewDidLoad()
        NotificationCenter.default.addObserver(self, selector: #selector(build), name: DeVig.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(build), name: Library.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(build), name: MacLink.changed, object: nil)
    }
    override func viewWillAppear(_ a: Bool) { super.viewWillAppear(a); build() }

    @objc private func build() {
        guard viewIfLoaded != nil else { return }
        clear()
        let overview = Card()
        overview.stack.addArrangedSubview(label("Your Slate", S.font(24, .bold)))
        overview.stack.addArrangedSubview(label("\(Playlist.channels.count.formatted()) channels · \(Prefs.connectionLimit) stream limit", S.font(14), S.dim, lines: 0))
        overview.stack.addArrangedSubview(label(MacLink.paired ? "Mac linked" : "iPhone playback", S.font(13, .semibold), S.accent))
        stack.addArrangedSubview(overview)
        group("Watching", [
            toggle("Live picture on Tonight", "Muted, on Wi-Fi only", Prefs.previews) { Prefs.previews = $0 },
            toggle("Picture-in-picture when you leave", "Swipe home and the game keeps playing", Prefs.autoPiP) { Prefs.autoPiP = $0 },
            toggle("Live score on Lock Screen", "And in the Dynamic Island while a game plays", Prefs.liveScore) { Prefs.liveScore = $0; Live.update() },
            toggle("Don't-miss alerts", "Suggests a close game for your picks; never switches by itself", Prefs.dontMiss) { Prefs.dontMiss = $0 },
            value("Provider connections", "Maximum simultaneous game streams on this iPhone", "\(Prefs.connectionLimit)") { [weak self] in self?.chooseConnectionLimit() },
            toggle("Cellular data saver", "Lower quality and only the stream on screen stays warm off Wi-Fi", Prefs.dataSaver) { Prefs.dataSaver = $0; Switcher.rebalance(); Switcher.post() },
            value("Spoiler delay", "Scores and alerts wait so they don't beat the stream", Spoilers.label) { [weak self] in Spoilers.next(); Haptic.tick(); self?.build() }])

        group("Playback diagnostics", [
            value("Connection and playback status", "Inspect current picks without exposing stream URLs", "") { [weak self] in self?.showDiagnostics() }
        ])

        let chans = Playlist.channels.count
        group("TV service", [
            value("Change TV service", chans > 0 ? "\(chans.formatted()) channels" : "Not loaded", "") { [weak self] in
                let vc = SetupVC(); vc.fromSettings = true; self?.navigationController?.pushViewController(vc, animated: true)
            },
            value("Reload channels and guide", Library.status.isEmpty ? "Pulls the latest list from your provider" : Library.status, "") {
                Library.reloadPlaylist(); Library.loadGuide(); Haptic.tick()
            }])

        group("DeVig", [
            value(DeVig.linked ? "TV code linked" : "Link with DeVig", DeVig.linked ? (DeVig.error ?? "Bets update live") : "Shows your bets next to the games", DeVig.linked ? "Change" : "Add") { [weak self] in
                self.map(MoreVC.askCode)
            }])

        group("Mac", MacLink.paired ? [
            value("Mac remote", MacLink.found ? (MacLink.macNow?.name ?? "Slate is open on your Mac") : "Looking for your Mac…", "") { [weak self] in
                self?.navigationController?.pushViewController(RemoteVC(), animated: true)
            },
            value("Unlink Mac", "Pair again any time", "") { [weak self] in MacLink.unlink { [weak self] ok in
                guard let self else { return }
                if ok { self.build(); return }
                let a = UIAlertController(title: "Mac unavailable", message: "Local unlink will not revoke the token on your Mac.", preferredStyle: .alert)
                a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
                a.addAction(UIAlertAction(title: "Unlink locally", style: .destructive) { _ in MacLink.token = nil; self.build() })
                self.present(a, animated: true)
            } }]
        : [value("Link with Slate on your Mac", "Send games to the Mac, take them with you, use the phone as a remote", "Link") { [weak self] in
                self?.navigationController?.pushViewController(PairVC(), animated: true)
            }])

        group("Phone", [info("Battery", "Low Power Mode or a hot phone keeps only the stream on screen running."),
                        info("Gestures", "Swipe sideways to flip picks, down to close. Double-tap the edges for ±10 s, pinch for fill / fit. Full screen: slide the left edge for brightness, right edge for volume.")])
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        let foot = label("Slate \(v) for iPhone", S.font(12), S.faint); foot.textAlignment = .center
        foot.isUserInteractionEnabled = true
        foot.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(footTap)))
        gap(10); stack.addArrangedSubview(foot)
        gap(Switcher.current != nil ? 70 : 0)
    }

    private func showDiagnostics() {
        let report = Switcher.diagnosticReport
        let a = UIAlertController(title: "Playback diagnostics", message: report, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "Copy report", style: .default) { _ in UIPasteboard.general.string = report })
        if Switcher.current != nil {
            a.addAction(UIAlertAction(title: "Reconnect selected game", style: .default) { _ in Switcher.retryCurrent() })
        }
        a.addAction(UIAlertAction(title: "Done", style: .cancel))
        present(a, animated: true)
    }

    private func chooseConnectionLimit() {
        let a = UIAlertController(title: "Provider connections", message: "Choose the number your subscription permits on this device.", preferredStyle: .alert)
        for count in 1...4 {
            a.addAction(UIAlertAction(title: String(count), style: .default) { [weak self] _ in
                Prefs.connectionLimit = count
                Switcher.rebalance(); Switcher.post(); self?.build()
            })
        }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        present(a, animated: true)
    }

    /// Hidden: 5 quick taps on the version line turn team and channel logos on or off.
    @objc private func footTap() {
        guard let on = Logos.tap() else { return }
        Haptic.thump()
        let a = UIAlertController(title: on ? "Logos on" : "Logos off", message: nil, preferredStyle: .alert)
        present(a, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { a.dismiss(animated: true) }
    }

    static func askCode(_ vc: UIViewController) {
        let a = UIAlertController(title: "DeVig TV code", message: "In DeVig: Settings ▸ TV code.", preferredStyle: .alert)
        a.addTextField { $0.placeholder = "TV code"; $0.isSecureTextEntry = true; $0.autocapitalizationType = .none; $0.autocorrectionType = .no }
        a.addAction(UIAlertAction(title: "Cancel", style: .cancel))
        if DeVig.linked { a.addAction(UIAlertAction(title: "Unlink", style: .destructive) { _ in DeVig.code = "" }) }
        a.addAction(UIAlertAction(title: "Save", style: .default) { _ in
            let t = a.textFields?.first?.text?.trimmingCharacters(in: .whitespaces) ?? ""
            if !t.isEmpty { DeVig.code = t }
        })
        vc.present(a, animated: true)
    }

    private func group(_ title: String, _ rows: [UIView]) {
        gap(6); stack.addArrangedSubview(section(title))
        let c = Card(padding: 2); c.stack.spacing = 0
        for (i, r) in rows.enumerated() { if i > 0 { c.stack.addArrangedSubview(divider()) }; c.stack.addArrangedSubview(r) }
        stack.addArrangedSubview(c)
    }

    private func texts(_ t: String, _ s: String) -> UIStackView { vstack([label(t, S.font(16, .semibold), lines: 0), label(s, S.font(13), S.dim, lines: 0)], 2) }

    private func toggle(_ t: String, _ s: String, _ on: Bool, _ f: @escaping (Bool) -> Void) -> UIView {
        let sw = UISwitch(); sw.isOn = on; sw.accessibilityLabel = t; sw.onTintColor = S.accent
        sw.addAction(UIAction { [weak sw] _ in f(sw?.isOn ?? false); Haptic.tick(); Switcher.rebalance() }, for: .valueChanged)
        sw.setContentHuggingPriority(.required, for: .horizontal)
        let row = hstack([texts(t, s), sw], 12)
        row.isLayoutMarginsRelativeArrangement = true; row.layoutMargins = UIEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        return row
    }

    private func value(_ t: String, _ s: String, _ v: String, _ f: @escaping () -> Void) -> UIView {
        let vl = label(v, S.font(15, .semibold), S.dim)
        let chev = UIImageView(image: icon("chevron.right", 12)); chev.tintColor = S.faint
        let b = RowButton(hstack([texts(t, s), UIView(), vl, chev], 10))
        b.tap = f
        return b
    }

    private func info(_ t: String, _ s: String) -> UIView {
        let v = texts(t, s); v.isLayoutMarginsRelativeArrangement = true; v.layoutMargins = UIEdgeInsets(top: 12, left: 14, bottom: 12, right: 14)
        return v
    }
}
