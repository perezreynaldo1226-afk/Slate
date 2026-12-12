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
        for n in [Library.changed, Switcher.changed] {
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
        let games: [Shared.Game] = Library.games.filter { !$0.replay && $0.live(now) }.map { g in
            let m = g.match
            let has = m.map { ($0.live || $0.done) && !$0.away.score.isEmpty } ?? false
            return Shared.Game(away: g.awayShort, home: g.homeShort, awayScore: has ? m?.away.score : nil, homeScore: has ? m?.home.score : nil,
                               status: g.statusText, live: true)
        }
        var s = Shared.Snapshot()
        s.games = Array(games.prefix(6))
        Shared.save(s)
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
            for a in running { Task { await a.end(dismissalPolicy: .immediate) } }
            return
        }
        let m = g.match
        let state = SlateActivity.ContentState(awayScore: m?.away.score ?? "", homeScore: m?.home.score ?? "",
                                               status: g.statusText, channel: s.channel.name)
        let attrs = SlateActivity(away: g.nickAway, home: g.nickHome)
        if let a = running.first(where: { $0.attributes.away == attrs.away && $0.attributes.home == attrs.home }) {
            for o in running where o.id != a.id { Task { await o.end(dismissalPolicy: .immediate) } }
            if a.contentState != state { Task { await a.update(using: state) } }
        } else {
            for o in running { Task { await o.end(dismissalPolicy: .immediate) } }
            _ = try? Activity.request(attributes: attrs, contentState: state, pushType: nil)
        }
    }
    #endif
}
