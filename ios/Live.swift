import UIKit
import WidgetKit
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Feeds the home screen widget (a snapshot in the App Group) and the live score on the Lock Screen / Dynamic Island.
enum Live {
    private static var lastReload = Date.distantPast
    private static var pending = false

    static func start() {
        for n in [Library.changed, DeVig.changed, Switcher.changed] {
            NotificationCenter.default.addObserver(forName: n, object: nil, queue: .main) { _ in schedule() }
        }
        schedule()
    }

    private static func schedule() {
        guard !pending else { return }
        pending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1) { pending = false; update() }
    }

    static func update() {
        writeSnapshot()
        if #available(iOS 16.1, *) { activity() }
    }

    // MARK: widget

    private static func writeSnapshot() {
        let now = nowMs()
        var games: [Shared.Game] = Library.games.filter { !$0.replay && $0.live(now) }.map { g in
            let m = g.match
            let has = m.map { ($0.live || $0.done) && !$0.away.score.isEmpty } ?? false
            return Shared.Game(away: g.awayShort, home: g.homeShort, awayScore: has ? m?.away.score : nil, homeScore: has ? m?.home.score : nil,
                               status: g.statusText, live: true, mine: DeVig.feedGame(for: g)?.mine ?? 0)
        }
        // DeVig games your bets ride on, even if your TV service doesn't list them.
        for f in DeVig.games where (f.mine ?? 0) > 0 && f.state != "post" && !games.contains(where: { $0.away == f.away && $0.home == f.home }) {
            games.append(Shared.Game(away: f.away, home: f.home, awayScore: f.as.map(String.init), homeScore: f.hs.map(String.init),
                                     status: f.detail ?? (f.state == "in" ? "Live" : ""), live: f.state == "in", mine: f.mine ?? 0))
        }
        games.sort { ($0.mine > 0 ? 0 : 1, $0.live ? 0 : 1) < ($1.mine > 0 ? 0 : 1, $1.live ? 0 : 1) }
        var s = Shared.Snapshot()
        s.games = Array(games.prefix(6))
        s.devig = DeVig.linked
        let open = DeVig.open
        s.openBets = open.count
        s.stake = open.compactMap(\.stake).reduce(0, +)
        s.pays = open.compactMap(\.pays).reduce(0, +)
        let legs = open.flatMap(\.legs)
        s.liveLegs = legs.filter { $0.state == "live" }.count
        s.wonLegs = legs.filter { $0.state == "won" }.count
        s.lostLegs = legs.filter { $0.state == "lost" }.count
        Shared.save(s)
        Shared.devigCode = DeVig.linked ? DeVig.code : nil
        if Date().timeIntervalSince(lastReload) > 60 {
            lastReload = Date()
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    // MARK: Lock Screen + Dynamic Island

    #if canImport(ActivityKit)
    @available(iOS 16.1, *)
    private static func activity() {
        let running = Activity<SlateActivity>.activities
        guard Prefs.liveScore, ActivityAuthorizationInfo().areActivitiesEnabled, let s = Switcher.current, let g = s.game else {
            for a in running { Task { await a.end(nil, dismissalPolicy: .immediate) } }
            return
        }
        let m = g.match
        let bets = DeVig.bets(for: g)
        let legs = bets.flatMap(\.legs)
        let legText = bets.isEmpty ? "" : "\(legs.filter { $0.state == "won" }.count) of \(legs.count) legs hit"
        let state = SlateActivity.ContentState(awayScore: m?.away.score ?? "", homeScore: m?.home.score ?? "",
                                               status: g.statusText, channel: s.channel.name, legs: legText)
        let attrs = SlateActivity(away: g.nickAway, home: g.nickHome)
        if let a = running.first(where: { $0.attributes.away == attrs.away && $0.attributes.home == attrs.home }) {
            for o in running where o.id != a.id { Task { await o.end(nil, dismissalPolicy: .immediate) } }
            if a.contentState != state { Task { await a.update(using: state) } }
        } else {
            for o in running { Task { await o.end(nil, dismissalPolicy: .immediate) } }
            _ = try? Activity.request(attributes: attrs, contentState: state, pushType: nil)
        }
    }
    #endif
}
