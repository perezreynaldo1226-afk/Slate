import UIKit

/// Screenshot mode for the README: made-up teams, free test video, no real logos or links.
/// Launch with `-demo tonight|player|channels|more|setup|pick` (the CI screenshot job does this in the simulator).
enum Demo {
    static let screen: String? = {
        let a = ProcessInfo.processInfo.arguments
        guard let i = a.firstIndex(of: "-demo"), i + 1 < a.count else { return nil }
        return a[i + 1]
    }()
    static var on: Bool { screen != nil }

    // Free sports clips cut from Wikimedia Commons (sources and licenses: .github/demo-media.txt), built by the demo-media workflow.
    private static let media = "https://perezreynaldo1226-afk.github.io/Slate/demo/"
    private static let streams = ["basketball", "rugby", "soccer", "touch"].map { media + $0 + ".mp4" }

    private struct G { let sport, league, away, aShort, home, hShort, as_, hs, detail: String; let ch: Int; let liveMin: Int }
    private static let games: [G] = [
        G(sport: "Basketball", league: "Demo League", away: "Harbor City Hawks", aShort: "HCH", home: "Ridgeline Bears", hShort: "RDB", as_: "88", hs: "91", detail: "4th · 3:12", ch: 0, liveMin: -95),
        G(sport: "Football", league: "Demo League", away: "Coastal Pilots", aShort: "CSP", home: "Iron Valley Miners", hShort: "IVM", as_: "17", hs: "20", detail: "3rd · 8:40", ch: 1, liveMin: -80),
        G(sport: "Soccer", league: "Demo Cup", away: "Northgate FC", aShort: "NGT", home: "Lakeside United", hShort: "LKU", as_: "1", hs: "1", detail: "67'", ch: 2, liveMin: -70),
        G(sport: "Rugby", league: "Demo League", away: "Summit Peaks", aShort: "SUM", home: "Bayview Tides", hShort: "BAY", as_: "24", hs: "19", detail: "2nd half · 61'", ch: 3, liveMin: -50),
        G(sport: "Football", league: "Demo League", away: "Prairie Storm", aShort: "PRS", home: "Granite Rams", hShort: "GRR", as_: "", hs: "", detail: "", ch: 4, liveMin: 75),
        G(sport: "Soccer", league: "Demo Cup", away: "Westbrook Rovers", aShort: "WBR", home: "Old Mill Athletic", hShort: "OMA", as_: "", hs: "", detail: "", ch: 5, liveMin: 140),
    ]

    static func load() {
        let names = ["Slate Sports 1", "Slate Sports 2", "Slate Sports 3", "Slate Sports 4", "Slate Sports 5", "Slate Sports 6",
                     "Open Movies", "Nature HD", "News Now", "Kids Zone", "Music Live", "Cooking Channel", "Travel Plus", "Classic Films"]
        let groups = ["Sports", "Sports", "Sports", "Sports", "Sports", "Sports", "Movies", "Documentary", "News", "Kids", "Music", "Lifestyle", "Lifestyle", "Movies"]
        let chans = names.enumerated().map { i, n in Channel(name: n, group: groups[i], url: streams[i % streams.count] + "#\(i)", logo: nil, tvgId: nil, index: i) }
        Playlist.channels = chans
        var seen: [String] = []
        for g in groups where !seen.contains(g) { seen.append(g) }
        Playlist.groups = seen.map { g in (g, chans.filter { $0.group == g }) }

        let now = nowMs()
        Library.games = games.map { d in
            let start = now + Int64(d.liveMin) * 60_000
            let g = Game(d.sport, d.away, d.home, " vs ", d.league, Show(start: start, stop: start + 180 * 60_000, title: d.away + " vs " + d.home, sub: nil, desc: nil))
            g.channels = [chans[d.ch]]
            let live = d.liveMin < 0
            g.match = Scores.Match(away: .init(name: d.away, logo: nil, score: d.as_, abbr: d.aShort, keys: []),
                                   home: .init(name: d.home, logo: nil, score: d.hs, abbr: d.hShort, keys: []),
                                   state: live ? "in" : "pre", detail: live ? d.detail : "", start: start)
            return g
        }
    }

    static func go(_ tabs: Tabs) {
        Prefs.previews = true
        switch screen {
        case "channels": tabs.selectedIndex = 1
        case "more": tabs.selectedIndex = 2
        case "player":
            tabs.selectedIndex = 0
            let gs = Library.games
            Switcher.play(gs[0].channels[0], game: gs[0])
            Switcher.add(gs[1].channels[0], game: gs[1])
            Switcher.add(gs[3].channels[0], game: gs[3])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { PlayerVC.open() }
        case "pick":
            tabs.selectedIndex = 0
            let gs = Library.games
            Switcher.play(gs[0].channels[0], game: gs[0])
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { PlayerVC.open() }
            DispatchQueue.main.asyncAfter(deadline: .now() + 2) { PlayerVC.shared?.choose(nil) }
        default: tabs.selectedIndex = 0
        }
    }
}
