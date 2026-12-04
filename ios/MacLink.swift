import Network
import UIKit

private final class SlateLinkSessionDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

/// Finds Slate on your Mac over Wi-Fi (Bonjour _slate._tcp) and talks to it with plain HTTP + JSON. See src/Link.swift.
enum MacLink {
    static let changed = Notification.Name("maclink.changed")
    private(set) static var host: String?            // "192.168.1.20:8790" once found
    private(set) static var macOpen = false
    private(set) static var macPlaying: [(name: String, url: String)] = []
    private(set) static var macFocus = 0
    private static var browser: NWBrowser?
    private static var resolving: NWConnection?
    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil; config.httpCookieStorage = nil; config.urlCredentialStorage = nil
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        return URLSession(configuration: config, delegate: SlateLinkSessionDelegate(), delegateQueue: nil)
    }()

    static var token: String? { get { Secrets.get("mac_token") } set { Secrets.set("mac_token", newValue) } }
    static var paired: Bool { token != nil }
    static var found: Bool { host != nil }
    /// What's on the Mac's big tile right now, if anything.
    static var macNow: (name: String, url: String)? { macOpen && macPlaying.indices.contains(macFocus) ? macPlaying[macFocus] : nil }

    private static func post() { NotificationCenter.default.post(name: changed, object: nil) }

    static func start() {
        guard browser == nil else { return }
        let p = NWParameters(); p.includePeerToPeer = false
        let b = NWBrowser(for: .bonjour(type: "_slate._tcp", domain: nil), using: p)
        b.browseResultsChangedHandler = { results, _ in
            if let r = results.first { resolve(r.endpoint) } else { resolving?.cancel(); resolving = nil; host = nil; macOpen = false; macPlaying = []; post() }
        }
        b.stateUpdateHandler = { s in if case .failed = s { DispatchQueue.main.async { browser = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 5, execute: start) } } }
        b.start(queue: .main)
        browser = b
    }

    /// Bonjour name → IPv4 address and port.
    private static func resolve(_ e: NWEndpoint) {
        let p = NWParameters.tcp
        if let ip = p.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options { ip.version = .v4 }
        let c = NWConnection(to: e, using: p)
        resolving?.cancel(); resolving = c
        c.stateUpdateHandler = { s in
            guard case .ready = s else { if case .failed = s { c.cancel() }; return }
            if case .hostPort(let h, let port)? = c.currentPath?.remoteEndpoint {
                var hs = "\(h)"
                if let pct = hs.firstIndex(of: "%") { hs = String(hs[..<pct]) }
                DispatchQueue.main.async { guard resolving === c else { return }; host = "\(hs):\(port.rawValue)"; post(); refresh() }
            }
            c.cancel()
        }
        c.start(queue: .main)
    }

    // MARK: requests

    static func call(_ method: String, _ path: String, _ body: [String: Any]? = nil, done: @escaping (Int, [String: Any]) -> Void) {
        guard let host, let u = URL(string: "http://\(host)\(path)") else { done(0, [:]); return }
        var r = URLRequest(url: u, timeoutInterval: 6)
        r.httpMethod = method
        let requestToken = token
        if path != "/pair", let requestToken { r.setValue(requestToken, forHTTPHeaderField: "X-Slate-Token") }
        if let body { r.httpBody = try? JSONSerialization.data(withJSONObject: body); r.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        session.dataTask(with: r) { d, resp, _ in
            let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let j = d.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any] ?? [:]
            DispatchQueue.main.async {
                guard Self.host == host, token == requestToken else { done(0, [:]); return }
                if code == 401 && path != "/pair" { macOpen = false; macPlaying = []; post() }
                done(code, j)
            }
        }.resume()
    }

    /// What the Mac is playing (for "Take it with me").
    static func refresh(done: (() -> Void)? = nil) {
        guard paired, found else { done?(); return }
        call("GET", "/now") { code, j in
            macOpen = j["open"] as? Bool ?? false
            macFocus = j["focus"] as? Int ?? 0
            macPlaying = (j["playing"] as? [[String: String]] ?? []).compactMap { d in d["url"].map { (d["name"] ?? "", $0) } }
            post(); done?()
        }
    }

    static func askCode(done: @escaping (Bool) -> Void) { call("POST", "/pair", [:]) { code, _ in done(code == 200) } }
    static func pair(_ code: String, done: @escaping (Bool) -> Void) {
        call("POST", "/pair", ["code": code]) { status, j in
            guard status == 200 else { done(false); return }
            if let t = j["token"] as? String, UUID(uuidString: t) != nil {
                token = t
                guard token == t else { done(false); return }
                post(); done(true)
            } else { done(false) }
        }
    }
    static func setup(done: @escaping (_ playlist: String?, _ epg: String?, _ devig: String?) -> Void) {
        call("GET", "/setup") { code, j in
            func s(_ k: String) -> String? { (j[k] as? String).flatMap { $0.isEmpty ? nil : $0 } }
            code == 200 ? done(s("playlist"), s("epg"), s("devig")) : done(nil, nil, nil)
        }
    }
    static func send(_ c: Channel, done: @escaping (Bool) -> Void) { call("POST", "/play", ["url": c.url, "name": c.name]) { code, _ in done(code == 200) } }
    static func remote(_ cmd: String, n: Int? = nil) {
        var b: [String: Any] = ["cmd": cmd]; if let n { b["n"] = n }
        call("POST", "/remote", b) { _, _ in refresh() }
        Haptic.tick()
    }

    /// "Take it with me": play the Mac's big tile here and close the Mac player.
    static func unlink(done: @escaping (Bool) -> Void) {
        guard paired, found else { done(false); return }
        call("POST", "/unlink") { code, _ in
            if code == 200 { token = nil; macPlaying = []; macOpen = false; post() }
            done(code == 200)
        }
    }

    static func takeOver() {
        guard let now = macNow else { return }
        let c = Playlist.channels.first { $0.url == now.url } ?? Channel(name: now.name, group: "", url: now.url, logo: nil, tvgId: nil, index: Int.max)
        call("POST", "/remote", ["cmd": "handoff"]) { code, _ in
            guard code == 200 else { return }
            Switcher.play(c, game: nil)
            PlayerVC.open()
            refresh()
        }
    }
}

/// Pair with the Mac: find it, Mac shows a 4-digit code, type it here. With `copySetup`, also brings over the TV service.
final class PairVC: PageVC, UITextFieldDelegate {
    var copySetup = false
    private let head = label("Looking for Slate on your Mac…", S.font(26, .bold), lines: 0)
    private let sub = label("Open Slate on your Mac. Both need to be on the same Wi-Fi.", S.font(16), S.dim, lines: 0)
    private let spinner = UIActivityIndicatorView(style: .large)
    private let field = SetupVC.field("4-digit code")
    private var asked = false
    private var pairing = false
    private var copying = false
    private var copied = false
    private lazy var retryCopy: UIButton = {
        let b = UIButton(type: .system)
        b.setTitle("Retry setup transfer", for: .normal)
        b.addAction(UIAction { [weak self] _ in self?.done() }, for: .touchUpInside)
        b.isHidden = true
        return b
    }()

    override func viewDidLoad() {
        super.viewDidLoad()
        navigationItem.largeTitleDisplayMode = .never
        gap(30)
        spinner.color = S.ink; spinner.startAnimating()
        stack.addArrangedSubview(hstack([spinner, UIView()]))
        stack.addArrangedSubview(head); stack.addArrangedSubview(sub)
        gap(10)
        field.keyboardType = .numberPad; field.textAlignment = .center; field.font = S.mono(28, .bold)
        field.delegate = self; field.isHidden = true
        field.addAction(UIAction { [weak self] _ in self?.typed() }, for: .editingChanged)
        stack.addArrangedSubview(field)
        stack.addArrangedSubview(retryCopy)
        NotificationCenter.default.addObserver(self, selector: #selector(step), name: MacLink.changed, object: nil)
        MacLink.start()
        step()
        DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in
            guard let self, !MacLink.found else { return }
            self.spinner.stopAnimating()
            self.head.text = "Can't find your Mac"
            self.sub.text = "Make sure Slate is open on the Mac, the iPhone is on the same Wi-Fi, and Slate is allowed in Settings ▸ Privacy ▸ Local Network. If the Mac asks to allow incoming connections, say Allow."
        }
    }

    @objc private func step() {
        guard MacLink.found else { return }
        if MacLink.paired { done(); return }
        guard !asked else { return }
        asked = true
        MacLink.askCode { [weak self] ok in
            guard let self else { return }
            self.spinner.stopAnimating()
            if ok {
                self.head.text = "Type the code on your Mac"
                self.sub.text = "Your Mac is showing a 4-digit code."
                self.field.isHidden = false; self.field.becomeFirstResponder()
            } else { self.head.text = "Your Mac didn't answer"; self.sub.text = "Update Slate on the Mac and try again." }
        }
    }

    private func typed() {
        guard !pairing, let t = field.text, t.count == 4, t.utf8.allSatisfy({ (48...57).contains($0) }) else { return }
        pairing = true; field.isEnabled = false
        MacLink.pair(t) { [weak self] ok in
            guard let self else { return }
            self.pairing = false; self.field.isEnabled = true
            if ok { Haptic.thump(); self.done() } else { self.field.text = ""; self.sub.text = "That code didn't match. Check your Mac and try again."; self.sub.textColor = S.live }
        }
    }

    private func done() {
        field.resignFirstResponder()
        guard copySetup else { head.text = "Linked with your Mac"; sub.text = "Send what you're watching to the Mac, take the Mac's game with you, or use the phone as a remote."; spinner.stopAnimating(); return }
        guard !copying, !copied else { return }
        copying = true; retryCopy.isHidden = true; field.isHidden = true
        head.text = "Copying from your Mac…"
        MacLink.setup { [weak self] p, e, d in
            guard let self else { return }
            self.copying = false
            guard let p else {
                self.head.text = "Setup transfer unavailable"
                self.sub.text = "On your Mac, open Settings and choose Allow one phone setup transfer, then retry within 60 seconds. Use a trusted private network. If no TV service is configured, add it first."
                self.retryCopy.isHidden = false; self.spinner.stopAnimating(); return
            }
            self.copied = true
            if let d, !DeVig.linked { DeVig.code = d }
            self.navigationController?.pushViewController(CheckVC(url: p, guide: e, fromSettings: self.navigationController?.viewControllers.first is MoreVC), animated: true)
        }
    }
}

/// Phone as a remote for the Mac.
final class RemoteVC: PageVC {
    override func viewDidLoad() {
        super.viewDidLoad()
        title = "Mac remote"
        navigationItem.largeTitleDisplayMode = .never
        NotificationCenter.default.addObserver(self, selector: #selector(build), name: MacLink.changed, object: nil)
        MacLink.refresh()
        build()
    }

    @objc private func build() {
        clear()
        guard MacLink.found else { gap(30); stack.addArrangedSubview(label("Looking for your Mac…", S.font(17, .semibold), S.dim)); return }
        let now = MacLink.macNow
        stack.addArrangedSubview(label(now?.name ?? "Nothing playing on the Mac", S.font(22, .bold), lines: 2))
        stack.addArrangedSubview(label(MacLink.macPlaying.count > 1 ? "\(MacLink.macPlaying.count) screens · screen \(MacLink.macFocus + 1) is big" : " ", S.font(14), S.dim))
        gap(10)
        if MacLink.macPlaying.count > 1 {
            let nums = MacLink.macPlaying.enumerated().map { i, c -> UIView in
                let b = big(i == MacLink.macFocus ? "\(i + 1) ●" : "\(i + 1)", nil) { MacLink.remote("focus", n: i) }
                b.accessibilityLabel = "Make \(c.name) big"
                return b
            }
            let row = UIStackView(arrangedSubviews: nums); row.spacing = 10; row.distribution = .fillEqually
            stack.addArrangedSubview(row)
        }
        let r1 = UIStackView(arrangedSubviews: [big(nil, "backward.fill") { MacLink.remote("prev") }, big(nil, "playpause.fill") { MacLink.remote("pause") },
                                                big(nil, "forward.fill") { MacLink.remote("next") }])
        r1.spacing = 10; r1.distribution = .fillEqually
        let r2 = UIStackView(arrangedSubviews: [big("Mute", "speaker.slash.fill") { MacLink.remote("mute") }, big("Close", "xmark") { MacLink.remote("close") }])
        r2.spacing = 10; r2.distribution = .fillEqually
        stack.addArrangedSubview(r1); stack.addArrangedSubview(r2)
        if now != nil {
            gap(10)
            stack.addArrangedSubview(big("Take it with me", "iphone") { MacLink.takeOver() })
        }
    }

    private func big(_ t: String?, _ img: String?, _ f: @escaping () -> Void) -> UIButton {
        var c = UIButton.Configuration.filled()
        c.title = t; c.image = img.flatMap { icon($0, 20) }; c.imagePadding = 8; c.cornerStyle = .large
        c.baseBackgroundColor = S.card; c.baseForegroundColor = S.ink
        c.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = S.font(16, .semibold); return a }
        let b = UIButton(configuration: c, primaryAction: UIAction { _ in f() })
        b.heightAnchor.constraint(equalToConstant: 64).isActive = true
        return b
    }
}
