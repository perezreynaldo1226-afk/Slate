import AVFoundation
import UIKit

@main
final class AppDelegate: UIResponder, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]?) -> Bool {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        try? AVAudioSession.sharedInstance().setActive(true)
        Switcher.setup()
        if Demo.on { Demo.load() } else {
            if Playlist.link != nil { Library.start(file: nil) }
            DeVig.start()
        }
        if MacLink.paired { MacLink.start() }
        Live.start()
        return true
    }
    func application(_ application: UIApplication, configurationForConnecting s: UISceneSession, options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        UISceneConfiguration(name: "Default", sessionRole: s.role)
    }
}

final class SceneDelegate: UIResponder, UIWindowSceneDelegate {
    var window: UIWindow?
    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let ws = scene as? UIWindowScene else { return }
        let w = UIWindow(windowScene: ws)
        w.overrideUserInterfaceStyle = .dark
        w.tintColor = S.accent
        w.rootViewController = Demo.screen != "setup" && (Demo.on || Playlist.link != nil) ? Tabs() : UINavigationController(rootViewController: SetupVC())
        w.makeKeyAndVisible()
        if Demo.on, let t = w.rootViewController as? Tabs { Demo.go(t) }
        window = w
    }
    func sceneDidEnterBackground(_ scene: UIScene) { Switcher.enteredBackground(pip: PlayerVC.shared?.pipActive ?? false) }
    func sceneWillEnterForeground(_ scene: UIScene) { Switcher.enteredForeground(); if !Demo.on { DeVig.start() } }

    static func showTabs() {
        guard let w = UIApplication.shared.connectedScenes.compactMap({ ($0 as? UIWindowScene)?.windows.first }).first else { return }
        UIView.transition(with: w, duration: 0.3, options: .transitionCrossDissolve) { w.rootViewController = Tabs() }
    }
}

final class Tabs: UITabBarController {
    override var supportedInterfaceOrientations: UIInterfaceOrientationMask { .portrait }
    override func viewDidLoad() {
        super.viewDidLoad()
        func nav(_ vc: UIViewController, _ title: String, _ img: String) -> UINavigationController {
            vc.title = title
            let n = UINavigationController(rootViewController: vc)
            n.navigationBar.prefersLargeTitles = true
            n.tabBarItem = UITabBarItem(title: title, image: UIImage(systemName: img), tag: 0)
            return n
        }
        viewControllers = [nav(TonightVC(), "Tonight", "sportscourt"), nav(ChannelsVC(), "Channels", "square.grid.2x2"),
                           nav(BetsVC(), "Bets", "ticket"), nav(MoreVC(), "More", "ellipsis.circle")]
        let a = UITabBarAppearance(); a.configureWithDefaultBackground(); a.backgroundColor = S.bg.withAlphaComponent(0.85)
        tabBar.standardAppearance = a; tabBar.scrollEdgeAppearance = a
        selectedIndex = max(0, min(Prefs.tab, 3))
        delegate = self
        view.addSubview(MiniBar.shared)
        MiniBar.shared.attach(above: tabBar, in: view)
        restore()
    }

    /// Opens back to where you were: your picks come back warm, on screen you see the bar to tap back in.
    private func restore() {
        let urls = Prefs.lastWatched
        guard !urls.isEmpty, !Demo.on else { return }
        var tries = 0
        func go() {
            let chans = urls.compactMap { u in Playlist.channels.first { $0.url == u } }
            if chans.isEmpty { tries += 1; if tries < 20 { DispatchQueue.main.asyncAfter(deadline: .now() + 0.5, execute: go) }; return }
            Switcher.play(chans[0], game: nil)
            chans.dropFirst().forEach { Switcher.add($0, game: nil) }
            Switcher.setPaused(true)
        }
        go()
    }
}

extension Tabs: UITabBarControllerDelegate {
    func tabBarController(_ t: UITabBarController, didSelect vc: UIViewController) { Prefs.tab = t.selectedIndex }
}

/// "Now watching" bar above the tabs when the player is closed but picks exist.
final class MiniBar: UIControl {
    static let shared = MiniBar()
    private let title = label("", S.font(15, .semibold)), sub = label("", S.font(12), S.dim)
    private let play = UIButton(type: .system), close = UIButton(type: .system)
    private override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = S.cardHi; layer.cornerRadius = 14; layer.cornerCurve = .continuous
        play.tintColor = S.ink; close.tintColor = S.dim
        close.accessibilityLabel = "Close all picks"
        for button in [play, close] {
            button.widthAnchor.constraint(equalToConstant: 44).isActive = true
            button.heightAnchor.constraint(equalToConstant: 44).isActive = true
        }
        title.lineBreakMode = .byTruncatingTail
        sub.lineBreakMode = .byTruncatingTail
        title.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        sub.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        close.setImage(icon("xmark", 14), for: .normal)
        close.addAction(UIAction { _ in Switcher.closeAll() }, for: .touchUpInside)
        play.addAction(UIAction { _ in Switcher.setPaused(!Switcher.paused) }, for: .touchUpInside)
        let row = hstack([vstack([title, sub], 1), UIView(), play, close], 14)
        row.translatesAutoresizingMaskIntoConstraints = false
        addSubview(row)
        NSLayoutConstraint.activate([row.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 14), row.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -12),
                                     row.centerYAnchor.constraint(equalTo: centerYAnchor), heightAnchor.constraint(equalToConstant: 56)])
        addAction(UIAction { _ in PlayerVC.open() }, for: .touchUpInside)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Switcher.changed, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(refresh), name: Library.changed, object: nil)
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    func attach(above bar: UIView, in v: UIView) {
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([leadingAnchor.constraint(equalTo: v.leadingAnchor, constant: 8), trailingAnchor.constraint(equalTo: v.trailingAnchor, constant: -8),
                                     bottomAnchor.constraint(equalTo: bar.topAnchor, constant: -8)])
    }
    @objc func refresh() {
        guard let s = Switcher.current else { isHidden = true; return }
        isHidden = PlayerVC.shared?.viewIfLoaded?.window != nil
        title.text = s.game?.matchup ?? s.channel.name
        sub.text = [s.game?.scoreLine, s.channel.name, Switcher.slots.count > 1 ? "\(Switcher.slots.count) picks" : nil].compactMap { $0 }.joined(separator: " · ")
        play.accessibilityLabel = Switcher.paused ? "Resume playback" : "Pause playback"
        play.setImage(icon(Switcher.paused ? "play.fill" : "pause.fill", 18), for: .normal)
    }
}
