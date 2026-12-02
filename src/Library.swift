import Foundation

/// Playlist → guide → games → ESPN scores/logos, same pipeline as the TV app. UI listens to `changed`.
enum Library {
    static let changed = Notification.Name("LibraryChanged")
    static let epg = Epg()
    static var games: [Game] = []
    static var status = ""
    private static var computing = false, guideLoading = false
    private static var timer: Timer?

    static func post() { NotificationCenter.default.post(name: changed, object: nil) }

    static func start(file: String?) {
        Playlist.load(file: file) { onPlaylist() }
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { _ in tick() }
    }

    private static var ticks = 0
    private static func tick() {
        ticks += 1
        if ticks % 10 == 0 { computeGames() }       // every 5 min: live/up-next shift, ESPN-only NFL games
        else { refreshScores() }
        if !epg.isEmpty && nowMs() - epg.loadedAt > 4 * 3600_000 { loadGuide() }
        post()
    }

    static func onPlaylist() {
        post()
        if epg.isEmpty && epg.restore() { computeGames() }
        if epg.isEmpty || nowMs() - epg.loadedAt > 4 * 3600_000 { loadGuide() }
        else if games.isEmpty { computeGames() }
    }

    static func reloadPlaylist(done: (() -> Void)? = nil) {
        Playlist.load { onPlaylist(); done?() }
    }

    static func loadGuide() {
        guard !guideLoading, let u = Playlist.guideLink, !Playlist.channels.isEmpty else {
            if Playlist.guideLink == nil && !Playlist.channels.isEmpty { status = "No guide link · Settings ▸ Guide link"; post() }
            return
        }
        guideLoading = true
        status = epg.isEmpty ? "Loading the guide…" : status
        post()
        let wanted = Set(Playlist.channels.compactMap(\.guideId))
        epg.load(url: u, wanted: wanted) { ok in
            guideLoading = false
            status = ok ? "" : (epg.isEmpty ? "Couldn't load the guide" : "")
            if ok { computeGames() } else { post() }
        }
    }

    static func computeGames() {
        guard !computing, !Playlist.channels.isEmpty, !epg.isEmpty else { return }
        computing = true
        let chans = Playlist.channels, guide = epg.byChannel, nfl = Scores.matches("football/nfl/scoreboard")
        let old = games
        DispatchQueue.global(qos: .utility).async {
            let g = Games.find(channels: chans, guide: guide, nfl: nfl)
            DispatchQueue.main.async {
                for n in g { if let o = old.first(where: { $0.match != nil && $0.start == n.start && $0.matchup == n.matchup }) { n.match = o.match } }
                games = g
                computing = false
                Scores.attach(g)
                Games.markPlayed(g)
                post()
                refreshScores()
            }
        }
    }

    static func refreshScores() {
        let g = games
        guard !g.isEmpty else { return }
        TeamLogos.ensure(Set(g.map(\.sport))) {
            var dupes = Set<ObjectIdentifier>()
            let key = { (x: Game) in Set([Scores.norm(x.away), Scores.norm(x.home)]) }
            for x in g where x.sport == "Other" {
                guard let sp = TeamLogos.sport(of: x.away, x.home) else { continue }
                x.sport = sp
                if x.league == "Other" { x.league = sp }
                // the same game on another feed (French, Spanish…): one card with every channel on it
                if let y = g.first(where: { $0 !== x && !dupes.contains(ObjectIdentifier($0)) && $0.replay == x.replay
                                           && abs($0.start - x.start) <= 15 * 60_000 && key($0) == key(x) }) {
                    for c in x.channels where !y.channels.contains(c) { y.channels.append(c) }
                    dupes.insert(ObjectIdentifier(x))
                }
            }
            if !dupes.isEmpty { games.removeAll { dupes.contains(ObjectIdentifier($0)) } }
            post()
            let g = games
            Scores.refresh(g) { Games.markPlayed(g); post() }
        }
    }
}
