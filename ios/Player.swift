import AVFoundation
import AVKit
import MediaPlayer
import UIKit

/// The video view: its layer is an AVPlayerLayer, so flipping picks is just swapping `player`.
final class VideoView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Player: portrait shows the video, score, your bets on this game and your picks; turn sideways for full screen.
final class PlayerVC: UIViewController, AVPictureInPictureControllerDelegate, UIGestureRecognizerDelegate {
    static var shared: PlayerVC?

    static func open() {
        guard Switcher.current != nil else { return }
        let vc = shared ?? PlayerVC()
        shared = vc
        if Switcher.paused { Switcher.setPaused(false) }
        guard vc.presentingViewController == nil, let top = topVC() else { return }
        vc.modalPresentationStyle = .fullScreen
        top.present(vc, animated: true)
        MiniBar.shared.refresh()
    }
    static func topVC() -> UIViewController? {
        var v = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.windows.first }.first?.rootViewController
        while let p = v?.presentedViewController { v = p }
        return v
    }

    private let video = VideoView()
    private var pip: AVPictureInPictureController?
    private(set) var pipActive = false
    private let controls = UIView()
    private let titleL = label("", S.font(16, .bold), .white), subL = label("", S.font(12), UIColor(white: 1, alpha: 0.75))
    private let close = glassButton("chevron.down", "Close player")
    private let pipB = glassButton("pip.enter", "Picture in picture")
    private let route = AVRoutePickerView()
    private let pauseB = UIButton(type: .system)
    private let back = UIButton(type: .system), liveB = UIButton(type: .system)
    private let flipB = UIButton(configuration: .filled())
    private let macB = glassButton("desktopcomputer", "Send to Mac")
    private let optionsB = glassButton("ellipsis", "Playback options", size: 44)
    private let toast = PaddedLabel()
    private let scoreBox = PaddedLabel()
    private let below = UIScrollView()
    private let belowStack = vstack([], 12)
    private let spinner = UIActivityIndicatorView(style: .large)
    private var hideTimer: Timer?
    private var portrait: [NSLayoutConstraint] = [], landscape: [NSLayoutConstraint] = []
    private var lastWon: [String: Int] = [:]
    private let volume = MPVolumeView(frame: CGRect(x: -200, y: -200, width: 10, height: 10))
    private var statusObs: NSKeyValueObservation?

    var isLandscape: Bool { view.bounds.width > view.bounds.height }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .black
        video.backgroundColor = .black
        video.playerLayer.videoGravity = Prefs.fill ? .resizeAspectFill : .resizeAspect
        video.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(video)
        view.addSubview(volume)

        spinner.color = .white; spinner.hidesWhenStopped = true
        spinner.translatesAutoresizingMaskIntoConstraints = false; video.addSubview(spinner)

        if AVPictureInPictureController.isPictureInPictureSupported() {
            pip = AVPictureInPictureController(playerLayer: video.playerLayer)
            pip?.delegate = self
            pip?.canStartPictureInPictureAutomaticallyFromInline = Prefs.autoPiP
        }
        buildControls()
        buildBelow()
        layout()
        gestures()

        for (n, s) in [(Switcher.changed, #selector(refresh)), (Library.changed, #selector(refreshInfo)), (DeVig.changed, #selector(betsChanged)), (Images.loaded, #selector(refreshInfo))] {
            NotificationCenter.default.addObserver(self, selector: s, name: n, object: nil)
        }
        refresh()
        showControls()
    }

    override func viewWillAppear(_ a: Bool) {
        super.viewWillAppear(a)
        UIApplication.shared.isIdleTimerDisabled = true      // screen stays on while watching
        refresh()
        showControls()
    }
    override func viewDidDisappear(_ a: Bool) {
        super.viewDidDisappear(a)
        hideTimer?.invalidate()
        UIApplication.shared.isIdleTimerDisabled = false
        MiniBar.shared.refresh()
    }

    // MARK: orientation

    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .allButUpsideDown }
    override var prefersStatusBarHidden: Bool { isLandscape }
    override var prefersHomeIndicatorAutoHidden: Bool { isLandscape }
    override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
    override func viewWillTransition(to size: CGSize, with c: UIViewControllerTransitionCoordinator) {
        super.viewWillTransition(to: size, with: c)
        c.animate { _ in self.applyLayout(landscape: size.width > size.height) }
    }
    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        if (isLandscape && landscape.first?.isActive != true) || (!isLandscape && portrait.first?.isActive != true) { applyLayout(landscape: isLandscape) }
    }

    private func layout() {
        let g = view.safeAreaLayoutGuide
        portrait = [
            video.topAnchor.constraint(equalTo: g.topAnchor), video.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            video.trailingAnchor.constraint(equalTo: view.trailingAnchor), video.heightAnchor.constraint(equalTo: video.widthAnchor, multiplier: 9.0 / 16),
            below.topAnchor.constraint(equalTo: video.bottomAnchor)]
        landscape = [
            video.topAnchor.constraint(equalTo: view.topAnchor), video.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            video.leadingAnchor.constraint(equalTo: view.leadingAnchor), video.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            below.topAnchor.constraint(equalTo: view.bottomAnchor)]
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: video.centerXAnchor), spinner.centerYAnchor.constraint(equalTo: video.centerYAnchor),
            controls.topAnchor.constraint(equalTo: video.topAnchor), controls.bottomAnchor.constraint(equalTo: video.bottomAnchor),
            controls.leadingAnchor.constraint(equalTo: video.leadingAnchor), controls.trailingAnchor.constraint(equalTo: video.trailingAnchor),
            below.leadingAnchor.constraint(equalTo: view.leadingAnchor), below.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            below.bottomAnchor.constraint(equalTo: view.bottomAnchor)])
        applyLayout(landscape: isLandscape)
    }

    private func applyLayout(landscape l: Bool) {
        NSLayoutConstraint.deactivate(l ? portrait : landscape)
        NSLayoutConstraint.activate(l ? landscape : portrait)
        below.isHidden = l
        scoreBox.isHidden = !l || scoreBox.text?.isEmpty != false
        setNeedsStatusBarAppearanceUpdate(); setNeedsUpdateOfHomeIndicatorAutoHidden()
        view.layoutIfNeeded()
    }

    // MARK: controls over the video

    private func buildControls() {
        controls.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(controls)
        let shade = UIView(); shade.backgroundColor = UIColor.black.withAlphaComponent(0.3); shade.isUserInteractionEnabled = false
        shade.translatesAutoresizingMaskIntoConstraints = false; controls.addSubview(shade)

        close.addAction(UIAction { [weak self] _ in self?.dismissPlayer() }, for: .touchUpInside)
        pipB.addAction(UIAction { [weak self] _ in self?.togglePiP() }, for: .touchUpInside)
        pipB.isHidden = pip == nil
        route.tintColor = .white; route.activeTintColor = S.accent; route.prioritizesVideoDevices = true
        route.backgroundColor = UIColor.black.withAlphaComponent(0.5); route.layer.cornerRadius = 20
        route.translatesAutoresizingMaskIntoConstraints = false
        route.widthAnchor.constraint(equalToConstant: 40).isActive = true; route.heightAnchor.constraint(equalToConstant: 40).isActive = true

        flipB.configuration?.image = icon("arrow.left.arrow.right", 13)
        flipB.configuration?.imagePadding = 6; flipB.configuration?.cornerStyle = .capsule
        flipB.configuration?.baseBackgroundColor = UIColor.black.withAlphaComponent(0.5); flipB.configuration?.baseForegroundColor = .white
        flipB.configuration?.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { var a = $0; a.font = S.font(13, .semibold); return a }
        flipB.addAction(UIAction { _ in Switcher.flip(1) }, for: .touchUpInside)
        flipB.accessibilityLabel = "Next pick"

        macB.addAction(UIAction { [weak self] _ in self?.sendToMac() }, for: .touchUpInside)
        macB.isHidden = !(MacLink.paired && MacLink.found)
        NotificationCenter.default.addObserver(forName: MacLink.changed, object: nil, queue: .main) { [weak self] _ in self?.macB.isHidden = !(MacLink.paired && MacLink.found) }
        titleL.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        subL.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        titleL.lineBreakMode = .byTruncatingTail; subL.lineBreakMode = .byTruncatingTail
        optionsB.showsMenuAsPrimaryAction = true
        let top = hstack([close, vstack([titleL, subL], 1), flipB, route, optionsB], 8)
        top.translatesAutoresizingMaskIntoConstraints = false; controls.addSubview(top)

        pauseB.tintColor = .white; pauseB.backgroundColor = UIColor(white: 1, alpha: 0.18); pauseB.layer.cornerRadius = 32
        pauseB.addAction(UIAction { [weak self] _ in Switcher.setPaused(!Switcher.paused); self?.showControls() }, for: .touchUpInside)
        back.tintColor = .white; back.setImage(icon("gobackward.10", 26), for: .normal); back.accessibilityLabel = "Back 10 seconds"
        back.addAction(UIAction { [weak self] _ in Switcher.current?.skip(-10) { ok in self?.flash(ok ? "Seeked" : "Rewind unavailable") } }, for: .touchUpInside)
        liveB.tintColor = .white; liveB.setTitle("Go live ›", for: .normal); liveB.titleLabel?.font = S.font(14, .bold)
        liveB.addAction(UIAction { [weak self] _ in Switcher.current?.goLive(); self?.showControls() }, for: .touchUpInside)
        let mid = hstack([back, pauseB, liveB], 28)
        back.widthAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        back.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        liveB.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
        mid.translatesAutoresizingMaskIntoConstraints = false; controls.addSubview(mid)

        scoreBox.inset = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14)
        scoreBox.font = S.mono(16, .bold); scoreBox.textColor = .white
        scoreBox.backgroundColor = UIColor(argb: 0xD10A0C10); scoreBox.layer.cornerRadius = 14; scoreBox.clipsToBounds = true
        scoreBox.translatesAutoresizingMaskIntoConstraints = false; controls.addSubview(scoreBox)

        toast.font = S.font(15, .bold); toast.textColor = .white; toast.backgroundColor = UIColor.black.withAlphaComponent(0.6)
        toast.inset = UIEdgeInsets(top: 8, left: 14, bottom: 8, right: 14); toast.layer.cornerRadius = 16; toast.clipsToBounds = true; toast.alpha = 0
        toast.translatesAutoresizingMaskIntoConstraints = false; view.addSubview(toast)

        let sg = controls.safeAreaLayoutGuide
        NSLayoutConstraint.activate([
            shade.topAnchor.constraint(equalTo: controls.topAnchor), shade.bottomAnchor.constraint(equalTo: controls.bottomAnchor),
            shade.leadingAnchor.constraint(equalTo: controls.leadingAnchor), shade.trailingAnchor.constraint(equalTo: controls.trailingAnchor),
            top.topAnchor.constraint(equalTo: sg.topAnchor, constant: 10), top.leadingAnchor.constraint(equalTo: sg.leadingAnchor, constant: 12),
            top.trailingAnchor.constraint(equalTo: sg.trailingAnchor, constant: -12),
            mid.centerXAnchor.constraint(equalTo: controls.centerXAnchor), mid.centerYAnchor.constraint(equalTo: controls.centerYAnchor, constant: 10),
            pauseB.widthAnchor.constraint(equalToConstant: 64), pauseB.heightAnchor.constraint(equalToConstant: 64),
            scoreBox.leadingAnchor.constraint(equalTo: sg.leadingAnchor, constant: 12), scoreBox.bottomAnchor.constraint(equalTo: sg.bottomAnchor, constant: -14),
            toast.centerXAnchor.constraint(equalTo: video.centerXAnchor), toast.topAnchor.constraint(equalTo: video.topAnchor, constant: 70)])
    }

    private func showControls() {
        UIView.animate(withDuration: 0.2) { self.controls.alpha = 1 }
        hideTimer?.invalidate()
        hideTimer = Timer.scheduledTimer(withTimeInterval: 4, repeats: false) { [weak self] _ in
            guard let self, !Switcher.paused else { return }
            UIView.animate(withDuration: 0.3) { self.controls.alpha = 0 }
        }
    }
    private func toggleControls() { controls.alpha > 0.5 ? UIView.animate(withDuration: 0.2) { self.controls.alpha = 0 } : showControls() }

    /// Hand the game to the Mac: it plays there, and the phone pauses.
    private func sendToMac() {
        guard let c = Switcher.current?.channel else { return }
        Haptic.tick()
        MacLink.send(c) { [weak self] ok in
            guard let self else { return }
            if ok { Switcher.setPaused(true); self.flash("On your Mac") } else { self.flash("Mac didn't answer") }
        }
    }

    private func flash(_ t: String) {
        toast.text = t
        toast.layer.removeAllAnimations()
        toast.alpha = 1
        UIView.animate(withDuration: 0.4, delay: 0.8, options: [.beginFromCurrentState]) { self.toast.alpha = 0 }
    }

    // MARK: gestures

    private var panMode = 0, panStart: CGFloat = 0, panValue: Float = 0
    private func gestures() {
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped(_:)))
        let dbl = UITapGestureRecognizer(target: self, action: #selector(doubleTapped(_:))); dbl.numberOfTapsRequired = 2
        tap.require(toFail: dbl)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(panned(_:)))
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(pinched(_:)))
        // On the whole screen, not on `controls`: once the controls fade to alpha 0, UIKit stops sending them touches,
        // so a tap could never bring them back. Only touches over the video count, and buttons keep their own taps.
        [tap, dbl, pan, pinch].forEach { $0.delegate = self; view.addGestureRecognizer($0) }
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive t: UITouch) -> Bool {
        var target = t.view
        while let v = target {
            if v is UIControl || v is AVRoutePickerView { return false }
            target = v.superview
        }
        return video.frame.contains(t.location(in: view))
    }

    @objc private func tapped(_ g: UITapGestureRecognizer) { toggleControls() }

    /// Double-tap the left or right edge: back / ahead 10 s.
    @objc private func doubleTapped(_ g: UITapGestureRecognizer) {
        let x = g.location(in: controls).x, w = controls.bounds.width
        if x < w * 0.35 { Switcher.current?.skip(-10) { [weak self] ok in self?.flash(ok ? "Seeked" : "Rewind unavailable") } }
        else if x > w * 0.65 { Switcher.current?.skip(10) { [weak self] ok in self?.flash(ok ? "Seeked" : "Forward seek unavailable") } }
        else { toggleFill() }
    }

    @objc private func pinched(_ g: UIPinchGestureRecognizer) {
        guard g.state == .ended else { return }
        if (g.scale > 1.08 && !Prefs.fill) || (g.scale < 0.92 && Prefs.fill) { toggleFill() }
    }
    private func toggleFill() {
        Prefs.fill.toggle()
        video.playerLayer.videoGravity = Prefs.fill ? .resizeAspectFill : .resizeAspect
        Haptic.tick(); flash(Prefs.fill ? "Fill" : "Fit")
    }

    /// Sideways = flip picks; down = close; up/down on the left edge = brightness, right edge = volume (full screen).
    @objc private func panned(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: controls), v = g.velocity(in: controls)
        switch g.state {
        case .began:
            let x = g.location(in: controls).x, w = controls.bounds.width
            if abs(v.x) > abs(v.y) { panMode = 1 }
            else if isLandscape && x < w * 0.25 { panMode = 2; panValue = Float(UIScreen.main.brightness) }
            else if isLandscape && x > w * 0.75 { panMode = 3; panValue = AVAudioSession.sharedInstance().outputVolume }
            else { panMode = v.y > 0 ? 4 : 0 }
        case .changed:
            let d = Float(-t.y / max(160, controls.bounds.height * 0.7))
            if panMode == 2 { let b = max(0, min(1, panValue + d)); UIScreen.main.brightness = CGFloat(b); flash("☀︎ \(Int(b * 100))%") }
            if panMode == 3 { let vol = max(0, min(1, panValue + d)); setVolume(vol); flash("🔊 \(Int(vol * 100))%") }
            if panMode == 4 && !isLandscape { view.transform = CGAffineTransform(translationX: 0, y: max(0, t.y)) }
        case .ended, .cancelled:
            if panMode == 1 && abs(t.x) > 50 { Switcher.flip(t.x < 0 ? 1 : -1) }
            if panMode == 4 {
                if t.y > 120 || v.y > 900 { dismissPlayer() } else { UIView.animate(withDuration: 0.25) { self.view.transform = .identity } }
            }
            panMode = 0
        default: break
        }
    }

    private func setVolume(_ v: Float) {
        (volume.subviews.first { $0 is UISlider } as? UISlider)?.value = v
    }

    private func togglePiP() {
        guard let pip else { return }
        pip.isPictureInPictureActive ? pip.stopPictureInPicture() : pip.startPictureInPicture()
    }
    func pictureInPictureControllerDidStartPictureInPicture(_ p: AVPictureInPictureController) { pipActive = true }
    func pictureInPictureControllerDidStopPictureInPicture(_ p: AVPictureInPictureController) { pipActive = false }
    func pictureInPictureController(_ p: AVPictureInPictureController, restoreUserInterfaceForPictureInPictureStopWithCompletionHandler done: @escaping (Bool) -> Void) {
        if presentingViewController == nil { PlayerVC.open() }
        done(true)
    }

    private func dismissPlayer() {
        view.transform = .identity
        if isLandscape {
            // back to portrait first so the app underneath isn't sideways
            view.window?.windowScene?.requestGeometryUpdate(.iOS(interfaceOrientations: .portrait))
        }
        dismiss(animated: true) { MiniBar.shared.refresh() }
    }

    // MARK: below the video (portrait)

    private func buildBelow() {
        below.alwaysBounceVertical = true
        below.translatesAutoresizingMaskIntoConstraints = false
        belowStack.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(below); below.addSubview(belowStack)
        NSLayoutConstraint.activate([
            belowStack.topAnchor.constraint(equalTo: below.contentLayoutGuide.topAnchor, constant: 16),
            belowStack.bottomAnchor.constraint(equalTo: below.contentLayoutGuide.bottomAnchor, constant: -24),
            belowStack.leadingAnchor.constraint(equalTo: below.frameLayoutGuide.leadingAnchor, constant: 16),
            belowStack.trailingAnchor.constraint(equalTo: below.frameLayoutGuide.trailingAnchor, constant: -16)])
        below.backgroundColor = S.bg
    }

    @objc func refresh() {
        guard isViewLoaded else { return }
        guard let s = Switcher.current else { if presentingViewController != nil { dismissPlayer() }; return }
        if video.playerLayer.player !== s.player {
            video.playerLayer.player = s.player
            statusObs = s.player.observe(\.timeControlStatus, options: [.initial]) { [weak self] p, _ in
                DispatchQueue.main.async { p.timeControlStatus == .waitingToPlayAtSpecifiedRate ? self?.spinner.startAnimating() : self?.spinner.stopAnimating() }
            }
            if Switcher.slots.count > 1 { flash("\(Switcher.active + 1) · \(s.game?.matchup ?? s.channel.name)") }
        }
        pip?.canStartPictureInPictureAutomaticallyFromInline = Prefs.autoPiP
        pauseB.setImage(icon(Switcher.paused ? "play.fill" : "pause.fill", 26), for: .normal)
        pauseB.accessibilityLabel = Switcher.paused ? "Play" : "Pause"
        flipB.isHidden = Switcher.slots.count < 2
        flipB.configuration?.title = "\(Switcher.active + 1)/\(Switcher.slots.count)"
        var actions = [UIAction(title: Prefs.fill ? "Fit video" : "Fill screen", image: icon("arrow.up.left.and.arrow.down.right")) { [weak self] _ in self?.toggleFill(); self?.refresh() }]
        if pip != nil { actions.append(UIAction(title: "Picture in picture", image: icon("pip.enter")) { [weak self] _ in self?.togglePiP() }) }
        if MacLink.paired && MacLink.found { actions.append(UIAction(title: "Send to Mac", image: icon("desktopcomputer")) { [weak self] _ in self?.sendToMac() }) }
        optionsB.menu = UIMenu(children: actions)
        refreshInfo()
    }

    @objc func refreshInfo() {
        guard isViewLoaded, let s = Switcher.current else { return }
        if s.game == nil || !(s.game!.live(nowMs())) { s.game = Library.games.first { $0.live(nowMs()) && $0.channels.contains(s.channel) } ?? s.game }
        if let g = s.game, let fresh = Library.games.first(where: { $0.key == g.key }) { s.game = fresh }
        let g = s.game
        titleL.text = g?.matchup ?? s.channel.name
        subL.text = g != nil ? s.channel.name + (Switcher.slots.count > 1 ? " · swipe sideways to flip" : "") : (Library.epg.nowTitle(s.channel) ?? s.channel.group)
        let bets = g.map(DeVig.bets(for:)) ?? []
        scoreBox.text = [g?.scoreLine, g?.statusText, bets.first.map { "\($0.won)/\($0.n) legs" }].compactMap { $0 }.joined(separator: "   ")
        scoreBox.isHidden = !isLandscape || g?.scoreLine == nil
        Switcher.nowPlaying()

        belowStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        if s.failed {
            let c = Card(); c.backgroundColor = UIColor(argb: 0xFF2A1414)
            c.stack.addArrangedSubview(label("This stream isn't loading", S.font(15, .semibold)))
            c.stack.addArrangedSubview(label("The channel may be down, or your provider limits how many streams play at once. Try removing a pick.", S.font(13), S.dim, lines: 0))
            c.stack.addArrangedSubview(SetupVC.small("arrow.clockwise", "Try again") { Switcher.retryCurrent() })
            belowStack.addArrangedSubview(c)
        }
        if let g { belowStack.addArrangedSubview(scoreCard(g)) }
        else if let nn = Library.epg.nowNext(s.channel) {
            let c = Card()
            c.stack.addArrangedSubview(label(s.channel.name, S.font(13, .semibold), S.dim))
            if let n = nn.now { c.stack.addArrangedSubview(label(n.title, S.font(18, .bold), lines: 2)); if let d = n.desc { c.stack.addArrangedSubview(label(d, S.font(13), S.dim, lines: 3)) } }
            if let n = nn.next { c.stack.addArrangedSubview(label("Next at \(timeText(n.start)): \(n.title)", S.font(13), S.ink2, lines: 2)) }
            belowStack.addArrangedSubview(c)
        }
        belowStack.addArrangedSubview(section("Game switcher · \(Switcher.slots.count) of \(Switcher.max)"))
        belowStack.addArrangedSubview(picksRow())
        belowStack.addArrangedSubview(label("Swipe sideways or tap a pick to switch. Long-press to replace or remove. Background picks stay warm when your connection and settings allow.", S.font(12), S.faint, lines: 0))
        if !bets.isEmpty {
            belowStack.addArrangedSubview(section("DeVig · \(bets.count)"))
            for b in bets { belowStack.addArrangedSubview(BetCard(b)) }
        }
    }

    private func scoreCard(_ g: Game) -> UIView {
        let c = Card()
        func side(_ name: String, _ logo: String?, _ short: String, _ score: String?) -> UIView {
            let l = Logo(size: CGSize(width: 40, height: 40), round: true); l.set(logo, fallback: short)
            let n = label(name, S.font(13, .semibold), S.ink2); n.textAlignment = .center
            return vstack([l, n], 6, align: .center)
        }
        let m = g.match
        let mid = vstack([label(m.map { "\($0.away.score) – \($0.home.score)" } ?? "vs", S.mono(30, .heavy)), label(g.statusText, S.font(12, .bold), g.live(nowMs()) ? S.live : S.dim)], 2, align: .center)
        let row = hstack([side(g.nickAway, g.awayLogo, g.awayShort, m?.away.score), mid, side(g.nickHome, g.homeLogo, g.homeShort, m?.home.score)], 8)
        row.distribution = .equalCentering
        c.stack.addArrangedSubview(row)
        if Spoilers.delay > 0 { c.stack.addArrangedSubview(label("Score waits \(Spoilers.label) so it doesn't beat the stream", S.font(11), S.faint)) }
        return c
    }

    private func picksRow() -> UIView {
        var items: [UIView] = []
        for (i, s) in Switcher.slots.enumerated() {
            let on = i == Switcher.active
            let n = label("\(i + 1)", S.font(12, .heavy), on ? UIColor.white : S.dim)
            let t = label(s.game.map { "\($0.awayShort) @ \($0.homeShort)" } ?? s.channel.name, S.font(13, .semibold), on ? UIColor.white : S.ink)
            let st = label(s.failed ? "Not loading" : (s.game?.scoreLine ?? (s.running ? (on ? "Watching" : "Warm") : "Paused")), S.font(11), on ? UIColor.white.withAlphaComponent(0.85) : (s.failed ? S.live : S.dim))
            let body = vstack([n, t, st], 2)
            let b = RowButton(body, insets: UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
            b.backgroundColor = on ? S.accent : S.card; b.layer.borderWidth = 1 / UIScreen.main.scale; b.layer.borderColor = S.line.cgColor; b.layer.cornerRadius = 14; b.layer.cornerCurve = .continuous
            b.tap = { Switcher.select(i) }
            b.accessibilityLabel = "Pick \(i + 1), \(t.text ?? "")"
            b.addInteraction(UIContextMenuInteraction(delegate: SlotMenu.shared))
            b.tag = i
            items.append(b)
        }
        if Switcher.slots.count < Switcher.max {
            let add = RowButton(vstack([UIImageView(image: icon("plus", 18)), label("Add", S.font(13, .semibold))], 4, align: .center), insets: UIEdgeInsets(top: 10, left: 12, bottom: 10, right: 12))
            add.tintColor = S.accent; add.layer.cornerRadius = 14; add.layer.borderWidth = 1.5; add.layer.borderColor = S.faint.cgColor
            add.tap = { [weak self] in self?.choose(nil) }
            add.accessibilityLabel = "Add a pick"
            items.append(add)
        }
        let row = UIStackView(arrangedSubviews: items); row.spacing = 8; row.distribution = .fillEqually
        return row
    }

    /// Channel chooser for adding or replacing a pick.
    func choose(_ slot: Int?) {
        let vc = ChannelsVC()
        vc.title = slot == nil ? "Add a pick" : "Replace pick \(slot! + 1)"
        vc.onPick = { [weak self] c, g in
            if let slot { Switcher.replace(slot, with: c, game: g) } else { Switcher.add(c, game: g) }
            Haptic.tick(); self?.dismiss(animated: true)
        }
        let nav = UINavigationController(rootViewController: vc)
        vc.navigationItem.leftBarButtonItem = UIBarButtonItem(systemItem: .cancel, primaryAction: UIAction { [weak self] _ in self?.dismiss(animated: true) })
        present(nav, animated: true)
    }

    /// A bet leg hit → solid haptic thump.
    @objc private func betsChanged() {
        var hit = false
        for b in DeVig.bets {
            if let w = lastWon[b.id], b.won > w { hit = true }
            lastWon[b.id] = b.won
        }
        if hit { Haptic.thump(); if viewIfLoaded?.window != nil { flash("✓ Leg hit") } }
        refreshInfo()
    }
}

/// Long-press a pick: replace or remove.
final class SlotMenu: NSObject, UIContextMenuInteractionDelegate {
    static let shared = SlotMenu()
    func contextMenuInteraction(_ i: UIContextMenuInteraction, configurationForMenuAtLocation l: CGPoint) -> UIContextMenuConfiguration? {
        guard let slot = i.view?.tag else { return nil }
        return UIContextMenuConfiguration(identifier: nil, previewProvider: nil) { _ in
            UIMenu(children: [
                UIAction(title: "Replace", image: icon("arrow.triangle.2.circlepath", 14)) { _ in PlayerVC.shared?.choose(slot) },
                UIAction(title: "Remove", image: icon("trash", 14), attributes: .destructive) { _ in Switcher.remove(slot) }])
        }
    }
}
