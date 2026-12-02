import Foundation

/// Read-only DeVig feed (same /api/tv the Onn dock and Mac Slate read), keyed by the TV code. Nothing is sent back.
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

    static var code: String {
        get { Secrets.get("devig_code") ?? "" }
        set { Secrets.set("devig_code", newValue.lowercased().filter { $0.isLetter || $0.isNumber }); bets = []; games = []; error = nil; post(); start() }
    }
    static var linked: Bool { demo || !code.isEmpty }
    private static var demo = false
    /// Screenshot mode (Demo.swift): a fixed feed, nothing fetched.
    static func loadDemo(_ d: Data) {
        guard let f = try? JSONDecoder().decode(Feed.self, from: d) else { return }
        demo = true; games = f.games ?? []; bets = f.bets ?? []; post()
    }
    static var open: [Bet] { bets.filter { $0.done == nil } }
    static var settled: [Bet] { bets.filter { $0.done != nil } }
    static var anyLive: Bool { games.contains { $0.state == "in" && ($0.mine ?? 0) > 0 } }
    private static func post() { NotificationCenter.default.post(name: changed, object: nil) }

    static func start() { timer?.invalidate(); if linked { poll() } }
    static func stop() { timer?.invalidate() }

    static func poll() {
        guard !demo, linked, let u = URL(string: feedURL + code) else { return }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 12)
        r.setValue("Slate", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { d, resp, _ in
            let status = (resp as? HTTPURLResponse)?.statusCode ?? 0
            let f = d.flatMap { try? JSONDecoder().decode(Feed.self, from: $0) }
            DispatchQueue.main.async {
                if status == 404 { error = "That TV code isn't linked" }
                else if let f, status == 200 { error = nil; games = f.games ?? []; bets = f.bets ?? [] }
                else { error = "Can't reach DeVig" }
                post()
                timer?.invalidate()
                timer = Timer.scheduledTimer(withTimeInterval: anyLive ? 10 : 120, repeats: false) { _ in poll() }
            }
        }.resume()
    }

    private static func n(_ s: String) -> String {
        s.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).filter { $0.isLetter || $0.isNumber || $0 == " " }
    }
    private static func same(_ a: String, _ b: String) -> Bool {
        let x = n(a), y = n(b)
        guard !x.isEmpty, !y.isEmpty else { return false }
        if x == y { return true }
        let lx = x.split(separator: " ").last.map(String.init) ?? x, ly = y.split(separator: " ").last.map(String.init) ?? y
        return x.hasSuffix(" " + y) || y.hasSuffix(" " + x) || (lx == ly && lx.count >= 4)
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
    static func game(for key: String?) -> Game? {
        guard let key, let f = games.first(where: { $0.key == key }) else { return nil }
        return Library.games.filter { !$0.replay }.first { g in
            let (a, h) = names(g); return a.contains { same($0, f.away) } && h.contains { same($0, f.home) }
        }
    }
    static func bets(for g: Game) -> [Bet] {
        guard let f = feedGame(for: g) else { return [] }
        return open.filter { $0.legs.contains { $0.game == f.key } }
    }
    static func money(_ v: Double) -> String { v >= 100 ? "$\(Int(v.rounded()))" : String(format: "$%.2f", v) }
}
