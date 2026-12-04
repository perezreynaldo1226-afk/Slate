import AVFoundation
import UIKit

/// First launch (or More ▸ TV service): add your IPTV. Nothing typed here is ever shown again; it goes to the Keychain.
final class SetupVC: PageVC, UITextFieldDelegate {
    var fromSettings = false
    private let mode = UISegmentedControl(items: ["Playlist link", "Username + password"])
    private let link = SetupVC.field("http://…/playlist.m3u", secure: true)
    private let server = SetupVC.field("Server, like http://line.example.com:8080")
    private let user = SetupVC.field("Username")
    private let pass = SetupVC.field("Password", secure: true)
    private let guide = SetupVC.field("Guide link (optional)", secure: true)
    private let linkBox = vstack([], 10), xtreamBox = vstack([], 10)
    private let go = UIButton(configuration: .filled())

    static func field(_ ph: String, secure: Bool = false) -> UITextField {
        let f = PaddedField()
        f.attributedPlaceholder = NSAttributedString(string: ph, attributes: [.foregroundColor: S.faint])
        f.font = S.font(16); f.textColor = S.ink; f.backgroundColor = S.well
        f.layer.cornerRadius = 12; f.layer.cornerCurve = .continuous
        f.layer.borderWidth = 1 / UIScreen.main.scale; f.layer.borderColor = S.line.cgColor
        f.accessibilityLabel = ph
        f.autocapitalizationType = .none; f.autocorrectionType = .no; f.spellCheckingType = .no
        f.isSecureTextEntry = secure; f.clearButtonMode = .whileEditing
        f.keyboardType = ph.contains("http") ? .URL : .default
        f.heightAnchor.constraint(equalToConstant: 50).isActive = true
        return f
    }

    override func viewDidLoad() {
        super.viewDidLoad()
        title = fromSettings ? "TV service" : nil
        navigationItem.largeTitleDisplayMode = .never
        if !fromSettings {
            gap(30)
            let mark = UIImageView(image: icon("play.fill", 42, .heavy)); mark.tintColor = S.accent; mark.contentMode = .left
            let emblem = UIView(); emblem.backgroundColor = S.accent.withAlphaComponent(0.14); emblem.layer.cornerRadius = 20
            emblem.widthAnchor.constraint(equalToConstant: 76).isActive = true; emblem.heightAnchor.constraint(equalToConstant: 76).isActive = true
            mark.contentMode = .center; mark.translatesAutoresizingMaskIntoConstraints = false; emblem.addSubview(mark)
            NSLayoutConstraint.activate([mark.centerXAnchor.constraint(equalTo: emblem.centerXAnchor), mark.centerYAnchor.constraint(equalTo: emblem.centerYAnchor)])
            stack.addArrangedSubview(hstack([emblem, UIView()]))
            stack.addArrangedSubview(label("Slate", S.font(42, .heavy)))
            stack.addArrangedSubview(label("Your game. Your screen.", S.font(25, .bold), lines: 0))
            stack.addArrangedSubview(label("Slate plays the channels from your IPTV provider. Use the link or login they sent you.", S.font(16), S.dim, lines: 0))
            gap(14)
        }
        let mac = SetupVC.small("desktopcomputer", "Copy from Slate on my Mac") { [weak self] in
            let vc = PairVC(); vc.copySetup = true; self?.navigationController?.pushViewController(vc, animated: true)
        }
        stack.addArrangedSubview(hstack([mac, UIView()]))
        gap(4)
        stack.addArrangedSubview(section("Connect your TV service"))
        mode.selectedSegmentIndex = 0
        mode.selectedSegmentTintColor = S.cardHi
        mode.addAction(UIAction { [weak self] _ in self?.swap() }, for: .valueChanged)
        stack.addArrangedSubview(mode)
        gap(4)

        let paste = SetupVC.small("doc.on.clipboard", "Paste") { [weak self] in self?.pasteLink() }
        let scan = SetupVC.small("qrcode.viewfinder", "Scan QR") { [weak self] in self?.scanQR() }
        linkBox.addArrangedSubview(link)
        linkBox.addArrangedSubview(hstack([paste, scan, UIView()], 10))
        linkBox.addArrangedSubview(label("Usually ends in .m3u or has get.php in it.", S.font(13), S.faint, lines: 0))
        [server, user, pass].forEach { xtreamBox.addArrangedSubview($0) }
        xtreamBox.addArrangedSubview(label("Slate builds the playlist link from these, the same way most apps do.", S.font(13), S.faint, lines: 0))
        stack.addArrangedSubview(linkBox); stack.addArrangedSubview(xtreamBox)
        gap(8)
        stack.addArrangedSubview(section("Program guide · Optional"))
        stack.addArrangedSubview(guide)
        stack.addArrangedSubview(label("Leave empty if your playlist already includes the guide (most do).", S.font(13), S.faint, lines: 0))
        gap(16)

        go.configuration?.title = "Check and continue"
        go.configuration?.cornerStyle = .large
        go.configuration?.baseBackgroundColor = S.accent; go.configuration?.baseForegroundColor = .white
        go.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = S.font(17, .semibold); return a }
        go.heightAnchor.constraint(equalToConstant: 54).isActive = true
        go.addAction(UIAction { [weak self] _ in self?.check() }, for: .touchUpInside)
        stack.addArrangedSubview(go)
        stack.addArrangedSubview(label("Kept only in this iPhone's Keychain. Change it any time in More ▸ TV service.", S.font(13), S.faint, lines: 0))

        [link, server, user, pass, guide].forEach { $0.delegate = self; $0.addAction(UIAction { [weak self] _ in self?.validate() }, for: .editingChanged) }
        swap()
        scroll.keyboardDismissMode = .interactive
    }

    static func small(_ img: String, _ t: String, _ f: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.image = icon(img, 14); c.title = t; c.imagePadding = 6; c.cornerStyle = .capsule
        c.baseBackgroundColor = S.well; c.baseForegroundColor = S.ink
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = S.font(14, .semibold); return a }
        return UIButton(configuration: c, primaryAction: UIAction { _ in f() })
    }

    private func swap() {
        linkBox.isHidden = mode.selectedSegmentIndex != 0
        xtreamBox.isHidden = mode.selectedSegmentIndex != 1
        validate()
    }

    private func validate() {
        let ok = mode.selectedSegmentIndex == 0 ? link.text?.contains("://") == true
            : (server.text?.isEmpty == false && user.text?.isEmpty == false && pass.text?.isEmpty == false)
        go.isEnabled = ok
    }

    func textFieldShouldReturn(_ f: UITextField) -> Bool {
        let order = mode.selectedSegmentIndex == 0 ? [link, guide] : [server, user, pass, guide]
        if let i = order.firstIndex(of: f), i + 1 < order.count { order[i + 1].becomeFirstResponder() } else { f.resignFirstResponder(); if go.isEnabled { check() } }
        return true
    }

    private func pasteLink() {
        guard let s = UIPasteboard.general.string?.trimmingCharacters(in: .whitespacesAndNewlines), !s.isEmpty else { return }
        fill(s)
    }

    /// A pasted or scanned Xtream-style link fills the login boxes too.
    private func fill(_ s: String) {
        if let c = URLComponents(string: s), let u = c.queryItems?.first(where: { $0.name == "username" })?.value,
           let p = c.queryItems?.first(where: { $0.name == "password" })?.value, c.path.contains("get.php") {
            var base = c; base.path = ""; base.query = nil
            server.text = base.string; user.text = u; pass.text = p
        }
        link.text = s; mode.selectedSegmentIndex = 0; swap()
    }

    private func scanQR() {
        let vc = ScanVC { [weak self] s in self?.fill(s) }
        present(vc, animated: true)
    }

    /// Xtream login → m3u8 playlist link (AVPlayer plays HLS, not raw TS).
    private var playlistURL: String {
        if mode.selectedSegmentIndex == 0 { return link.text!.trimmingCharacters(in: .whitespacesAndNewlines) }
        var s = server.text!.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.contains("://") { s = "http://" + s }
        while s.hasSuffix("/") { s.removeLast() }
        var c = URLComponents(string: s + "/get.php")
        c?.queryItems = [.init(name: "username", value: user.text), .init(name: "password", value: pass.text),
                         .init(name: "type", value: "m3u_plus"), .init(name: "output", value: "m3u8")]
        return c?.string ?? s
    }

    private func check() {
        view.endEditing(true)
        let g = guide.text?.trimmingCharacters(in: .whitespacesAndNewlines)
        navigationController?.pushViewController(CheckVC(url: playlistURL, guide: g?.isEmpty == false ? g : nil, fromSettings: fromSettings), animated: true)
    }
}

final class PaddedField: UITextField {
    override func textRect(forBounds b: CGRect) -> CGRect { b.insetBy(dx: 14, dy: 0) }
    override func editingRect(forBounds b: CGRect) -> CGRect { b.insetBy(dx: 14, dy: 0) }
    override func placeholderRect(forBounds b: CGRect) -> CGRect { b.insetBy(dx: 14, dy: 0) }
}

/// Checking screen: downloads the playlist, counts channels, lets you star favorites.
final class CheckVC: PageVC {
    private let url: String, guide: String?, fromSettings: Bool
    private let spinner = UIActivityIndicatorView(style: .large)
    private let head = label("Checking your service…", S.font(26, .bold), lines: 0)
    private let sub = label("Downloading the channel list.", S.font(16), S.dim, lines: 0)
    private var found: [Channel] = [], epg: String?

    init(url: String, guide: String?, fromSettings: Bool) { self.url = url; self.guide = guide; self.fromSettings = fromSettings; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        gap(30)
        spinner.color = S.ink; spinner.startAnimating()
        let sp = UIStackView(arrangedSubviews: [spinner, UIView()]); stack.addArrangedSubview(sp)
        stack.addArrangedSubview(head); stack.addArrangedSubview(sub)
        run()
    }

    private func run() {
        guard let u = URL(string: url) else { fail("That doesn't look like a link", "Check for typos or paste it again."); return }
        var req = URLRequest(url: u, timeoutInterval: 45)
        req.setValue(Playlist.ua, forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { [weak self] data, resp, err in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let text = data.flatMap { String(data: $0, encoding: .utf8) ?? String(data: $0, encoding: .isoLatin1) }
            let p = text.map(Playlist.parse)
            DispatchQueue.main.async {
                guard let self else { return }
                if let err = err as? URLError {
                    switch err.code {
                    case .timedOut: self.fail("The provider didn't answer", "It may be busy. Try again in a minute.")
                    case .notConnectedToInternet: self.fail("No internet", "Connect to Wi-Fi or cellular and try again.")
                    case .cannotFindHost, .dnsLookupFailed: self.fail("Can't find that server", "Check the server address for typos.")
                    default: self.fail("Couldn't reach the provider", err.localizedDescription)
                    }
                } else if code == 401 || code == 403 || code == 884 {
                    self.fail("Login didn't work", "The username or password was refused, or the subscription has ended.")
                } else if code >= 400 {
                    self.fail("The provider said no (\(code))", "Check the link, or ask your provider if the line is active.")
                } else if let p, !p.list.isEmpty, let data {
                    try? data.write(to: Playlist.cacheFile, options: .atomic)
                    self.found = p.list; self.epg = p.epg
                    self.success()
                } else {
                    self.fail("No channels in that list", "The link opened, but there were no channels in it. It may be expired.")
                }
            }
        }.resume()
    }

    private func fail(_ t: String, _ s: String) {
        spinner.stopAnimating(); spinner.isHidden = true
        let ic = UIImageView(image: icon("exclamationmark.triangle.fill", 30)); ic.tintColor = S.live; ic.contentMode = .left
        stack.insertArrangedSubview(ic, at: 1)
        head.text = t; sub.text = s
        gap(18)
        stack.addArrangedSubview(big("Go back and fix it", primary: true) { [weak self] in self?.navigationController?.popViewController(animated: true) })
        stack.addArrangedSubview(big("Try again", primary: false) { [weak self] in
            guard let self, let nav = self.navigationController else { return }
            nav.popViewController(animated: false); nav.pushViewController(CheckVC(url: self.url, guide: self.guide, fromSettings: self.fromSettings), animated: false)
        })
    }

    private func success() {
        Haptic.thump()
        spinner.stopAnimating(); spinner.isHidden = true
        let ic = UIImageView(image: icon("checkmark.circle.fill", 30)); ic.tintColor = S.green; ic.contentMode = .left
        stack.insertArrangedSubview(ic, at: 1)
        let groups = Set(found.map(\.group)).count
        head.text = "\(found.count.formatted()) channels found"
        sub.text = "\(groups) groups" + (guide != nil || epg != nil ? " · guide included" : " · no guide link, Tonight will be empty until you add one")
        gap(12)
        stack.addArrangedSubview(section("Star a few favorites"))
        stack.addArrangedSubview(label("They show first in Channels. You can change them later.", S.font(14), S.dim, lines: 0))
        let picks = suggested()
        let flow = FlowView()
        for c in picks {
            let chip = Chip(c.name, on: Favorites.has(c))
            chip.tap = { [weak chip] in guard let chip else { return }; chip.on.toggle(); Haptic.tick(); Favorites.set(c, chip.on) }
            flow.add(chip)
        }
        stack.addArrangedSubview(flow)
        gap(18)
        stack.addArrangedSubview(big("Start watching", primary: true) { [weak self] in self?.finish() })
    }

    /// Big national sports channels first, so favorites are a few taps.
    private func suggested() -> [Channel] {
        let want = ["espn", "espn2", "fs1", "tnt", "tbs", "nbc", "cbs", "fox", "abc", "nfl network", "nba tv", "mlb network", "nhl network", "golf", "bein", "dazn", "sky sports"]
        var out: [Channel] = [], seen = Set<String>()
        for w in want {
            if let c = found.first(where: { let n = $0.name.lowercased(); return (n == w || n.hasPrefix(w + " ") || n.contains(" " + w + " ") || n.hasSuffix(" " + w)) && !seen.contains(w) }) {
                out.append(c); seen.insert(w)
            }
            if out.count >= 14 { break }
        }
        if out.count < 8 { out += found.prefix(14 - out.count) }
        return out
    }

    private func finish() {
        Playlist.link = url
        Secrets.set("epg_url", guide)
        Library.reloadPlaylist()
        if Library.games.isEmpty { Library.start(file: nil) }
        if fromSettings { navigationController?.popToRootViewController(animated: true) } else { SceneDelegate.showTabs() }
    }

    private func big(_ t: String, primary: Bool, _ f: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.title = t; c.cornerStyle = .large
        c.baseBackgroundColor = primary ? S.accent : S.well; c.baseForegroundColor = primary ? .white : S.ink
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = S.font(17, .semibold); return a }
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in f() })
        b.heightAnchor.constraint(equalToConstant: 54).isActive = true
        return b
    }
}

/// Wrapping row of chips.
final class FlowView: UIView {
    private var items: [UIView] = []
    func add(_ v: UIView) { items.append(v); addSubview(v); invalidateIntrinsicContentSize(); setNeedsLayout() }
    private func layout(width: CGFloat, apply: Bool) -> CGFloat {
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0
        for v in items {
            let s = v.intrinsicContentSize
            if x > 0 && x + s.width > width { x = 0; y += rowH + 8; rowH = 0 }
            if apply { v.frame = CGRect(x: x, y: y, width: s.width, height: s.height) }
            x += s.width + 8; rowH = max(rowH, s.height)
        }
        return y + rowH
    }
    override func layoutSubviews() { super.layoutSubviews(); _ = layout(width: bounds.width, apply: true); invalidateIntrinsicContentSize() }
    override var intrinsicContentSize: CGSize { CGSize(width: UIView.noIntrinsicMetric, height: layout(width: bounds.width > 0 ? bounds.width : 340, apply: false)) }
}

/// Camera QR reader (Slate on the Mac can show a code).
final class ScanVC: UIViewController, AVCaptureMetadataOutputObjectsDelegate {
    private let session = AVCaptureSession()
    private let done: (String) -> Void
    init(done: @escaping (String) -> Void) { self.done = done; super.init(nibName: nil, bundle: nil) }
    required init?(coder: NSCoder) { fatalError() }
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        guard let cam = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: cam), session.canAddInput(input) else {
            let l = label("Camera not available", S.font(17, .semibold)); l.frame = view.bounds; l.textAlignment = .center; view.addSubview(l); return
        }
        session.addInput(input)
        let out = AVCaptureMetadataOutput()
        if session.canAddOutput(out) { session.addOutput(out); out.setMetadataObjectsDelegate(self, queue: .main); out.metadataObjectTypes = [.qr] }
        let layer = AVCaptureVideoPreviewLayer(session: session); layer.videoGravity = .resizeAspectFill; layer.frame = view.bounds
        view.layer.addSublayer(layer)
        let hint = label("Point at the QR code", S.font(17, .semibold)); hint.textAlignment = .center
        hint.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(hint)
        NSLayoutConstraint.activate([hint.centerXAnchor.constraint(equalTo: view.centerXAnchor), hint.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -40)])
        DispatchQueue.global(qos: .userInitiated).async { self.session.startRunning() }
    }
    override func viewWillDisappear(_ animated: Bool) { super.viewWillDisappear(animated); session.stopRunning() }
    func metadataOutput(_ o: AVCaptureMetadataOutput, didOutput objs: [AVMetadataObject], from c: AVCaptureConnection) {
        guard let s = (objs.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
        session.stopRunning(); Haptic.thump()
        dismiss(animated: true) { self.done(s) }
    }
}
