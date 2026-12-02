import AppKit
import UserNotifications

/// Read-only link to DeVig: the same /api/tv feed the Onn's score dock reads, keyed by the TV code from the
/// phone (Profile → TV). Nothing is sent except that code; nothing is ever written back.
enum DeVig {
    static let changed = Notification.Name("devig.changed")
    private static let feedURL = "https://devigai.pages.dev/api/tv?key="

    struct Leg: Decodable { let label: String; let kind: String?; let game: String?; let state: String?; let note: String?
        let who: String?; let unit: String?; let strike: Double?; let now: Double? }
    struct Bet: Decodable { let id: String; let label: String; let stake: Double?; let pays: Double?; let n: Int; let won: Int; let lost: Int
        let done: String?; let legs: [Leg] }
    struct FGame: Decodable { let key: String; let sport: String; let away: String; let home: String; let `as`: Int?; let hs: Int?
        let state: String; let detail: String?; let kickoff: String?; let mine: Int?; let fav: Bool? }
    struct Feed: Decodable { let games: [FGame]?; let bets: [Bet]? }

    private(set) static var bets: [Bet] = []
    private(set) static var games: [FGame] = []
    private(set) static var error: String?
    private static var timer: Timer?
    private static var lastStates: [String: String] = [:]   // "betId|legIndex" → state, for alerts
    private static var lastDone: Set<String> = []
    private static var closeSent: Set<String> = []
    private static var primed = false

    static var code: String {
        get { Secrets.get("devig_code") ?? "" }
        set {
            Secrets.set("devig_code", newValue.lowercased().filter { $0.isLetter || $0.isNumber })
            bets = []; games = []; error = nil; primed = false
            NotificationCenter.default.post(name: changed, object: nil)
            start()
        }
    }
    static var linked: Bool { !code.isEmpty }
    static var open: [Bet] { bets.filter { $0.done == nil } }
    static var anyLive: Bool { games.contains { $0.state == "in" && ($0.mine ?? 0) > 0 } }

    static func start() {
        timer?.invalidate()
        guard linked else { return }
        poll()
    }

    private static func schedule() {
        timer?.invalidate()
        let every: TimeInterval = anyLive ? 10 : 120
        timer = Timer.scheduledTimer(withTimeInterval: every, repeats: false) { _ in poll() }
    }

    static func poll() {
        guard linked, let u = URL(string: feedURL + code) else { return }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        r.setValue("Slate", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { d, resp, _ in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let f = d.flatMap { try? JSONDecoder().decode(Feed.self, from: $0) }
            DispatchQueue.main.async {
                if status == 404 { error = "That TV code isn't linked" }
                else if let f, status == 200 {
                    error = nil
                    let apply = {
                        games = f.games ?? []
                        bets = f.bets ?? []
                        alerts()
                        NotificationCenter.default.post(name: changed, object: nil)
                    }
                    // same wait as the scores, so a leg never "hits" before you've seen it on the stream
                    if primed && Spoilers.delay > 0 && anyLive { DispatchQueue.main.asyncAfter(deadline: .now() + Spoilers.delay, execute: apply) } else { apply() }
                    schedule()
                    return
                } else { error = "Can't reach DeVig" }
                NotificationCenter.default.post(name: changed, object: nil)
                schedule()
            }
        }.resume()
    }

    /// --shots: show a made-up feed without touching the network.
    static func inject(_ d: Data) {
        guard let f = try? JSONDecoder().decode(Feed.self, from: d) else { NSLog("inject: bad feed"); return }
        timer?.invalidate()
        games = f.games ?? []; bets = f.bets ?? []; primed = true
        NotificationCenter.default.post(name: changed, object: nil)
    }

    // MARK: matching DeVig's games to Slate's

    private static func n(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber || $0 == " " }
    }
    private static func same(_ a: String, _ b: String) -> Bool {
        let x = n(a), y = n(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let lx = x.split(separator: " ").last.map(String.init) ?? x, ly = y.split(separator: " ").last.map(String.init) ?? y
        return (x.hasSuffix(" " + y) || y.hasSuffix(" " + x)) || (lx == ly && lx.count >= 4)
    }
    private static func names(_ g: Game) -> ([String], [String]) {
        var a = [g.away], h = [g.home]
        if let m = g.match { a += [m.away.name, m.away.abbr]; h += [m.home.name, m.home.abbr] }
        return (a.filter { !$0.isEmpty }, h.filter { !$0.isEmpty })
    }
    static func feedGame(for g: Game) -> FGame? {
        let (a, h) = names(g)
        return games.first { f in a.contains { same($0, f.away) } && h.contains { same($0, f.home) } }
    }
    static func game(for f: FGame) -> Game? {
        Library.games.filter { !$0.replay }.first { g in
            let (a, h) = names(g)
            return a.contains { same($0, f.away) } && h.contains { same($0, f.home) }
        }
    }

    /// Open bets with a leg in this game.
    static func bets(for g: Game) -> [Bet] {
        guard let f = feedGame(for: g) else { return [] }
        return open.filter { $0.legs.contains { $0.game == f.key } }
    }
    static func legs(for g: Game) -> [Leg] {
        guard let f = feedGame(for: g) else { return [] }
        return open.flatMap(\.legs).filter { $0.game == f.key }
    }

    // MARK: alerts

    static func setUpAlerts() {
        let c = UNUserNotificationCenter.current()
        c.delegate = AlertDelegate.shared
        c.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    private static func alerts() {
        var now: [String: String] = [:]
        for b in bets { for (i, l) in b.legs.enumerated() { now[b.id + "|\(i)"] = l.state ?? "" } }
        let doneNow = Set(bets.filter { $0.done != nil }.map(\.id))
        defer { lastStates = now; lastDone = doneNow; primed = true }
        guard primed else { return }       // the first read only learns where things stand
        for b in bets {
            if b.done != nil, !lastDone.contains(b.id) {
                let won = b.done == "won"
                post(won ? "Bet won · \(b.label)" : "Bet lost · \(b.label)",
                     won ? (b.pays.map { "Pays " + money($0) } ?? "All \(b.n) hit") : "\(b.won) of \(b.n) hit", game: nil, live: false)
                continue
            }
            for (i, l) in b.legs.enumerated() {
                let was = lastStates[b.id + "|\(i)"], st = l.state ?? ""
                guard was != nil, was != st else { continue }
                if st == "won" { post("Leg hit · \(l.label)", "\(b.label) · \(b.won) of \(b.n)", game: l.game, live: true) }
                if st == "lost" { post("Leg missed · \(l.label)", b.label, game: l.game, live: true) }
            }
        }
        // a close finish in a game you have money on
        for f in games where (f.mine ?? 0) > 0 && f.state == "in" && !closeSent.contains(f.key) {
            if let g = game(for: f), Scores.close(g) {
                closeSent.insert(f.key)
                post("Close finish · \(f.away) \(f.as ?? 0) – \(f.hs ?? 0) \(f.home)", (f.detail ?? "") + " · you have a bet on this", game: f.key, live: true)
            }
        }
    }

    static func money(_ v: Double) -> String { v >= 100 ? "$\(Int(v.rounded()))" : String(format: "$%.2f", v) }

    private static func post(_ title: String, _ body: String, game: String?, live: Bool) {
        // quiet hours: only a bet that's still going makes noise; the rest wait silently in Notification Center
        let hush = Quiet.now && !live
        // in the app: a toast; outside it: a system notification that opens the game
        if NSApp.isActive, !hush, let root = (NSApp.delegate as? AppDelegate)?.root { root.toast(title) }
        let c = UNMutableNotificationContent()
        c.title = title
        c.body = body
        c.sound = hush ? nil : .default
        if hush { c.interruptionLevel = .passive }
        if let game { c.userInfo = ["game": game] }
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: c, trigger: nil))
    }
}

/// Clicking an alert brings Slate forward on that game.
final class AlertDelegate: NSObject, UNUserNotificationCenterDelegate {
    static let shared = AlertDelegate()
    func userNotificationCenter(_ c: UNUserNotificationCenter, willPresent n: UNNotification,
                                withCompletionHandler done: @escaping (UNNotificationPresentationOptions) -> Void) {
        done(NSApp.isActive ? [] : [.banner, .sound])
    }
    func userNotificationCenter(_ c: UNUserNotificationCenter, didReceive r: UNNotificationResponse, withCompletionHandler done: @escaping () -> Void) {
        let key = r.notification.request.content.userInfo["game"] as? String
        DispatchQueue.main.async {
            NSApp.activate(ignoringOtherApps: true)
            if let key, let f = DeVig.games.first(where: { $0.key == key }), let g = DeVig.game(for: f),
               let root = (NSApp.delegate as? AppDelegate)?.root { root.play(g) }
            done()
        }
    }
}
