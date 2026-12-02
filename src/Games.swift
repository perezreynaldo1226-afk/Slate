import Foundation

final class Rx {
    let r: NSRegularExpression
    init(_ p: String, ci: Bool = false) { r = try! NSRegularExpression(pattern: p, options: ci ? [.caseInsensitive] : []) }
    private func all(_ s: String) -> NSRange { NSRange(location: 0, length: (s as NSString).length) }
    func find(_ s: String) -> Bool { r.firstMatch(in: s, range: all(s)) != nil }
    func first(_ s: String) -> (g: [String], at: Int)? {
        guard let m = r.firstMatch(in: s, range: all(s)) else { return nil }
        let ns = s as NSString
        return ((0..<m.numberOfRanges).map { m.range(at: $0).location == NSNotFound ? "" : ns.substring(with: m.range(at: $0)) }, m.range.location)
    }
    func replace(_ s: String, _ t: String = "") -> String { r.stringByReplacingMatches(in: s, range: all(s), withTemplate: t) }
}

final class Game {
    let away, home, joiner: String
    var sport, league: String
    let start, stop: Int64
    let title: String
    var channels: [Channel] = []
    var match: Scores.Match?
    var replay = false
    init(_ sport: String, _ away: String, _ home: String, _ joiner: String, _ league: String, _ s: Show) {
        self.sport = sport; self.away = away; self.home = home; self.joiner = joiner; self.league = league
        start = s.start; stop = s.stop; title = s.title
    }
    var matchup: String { away + joiner + home }
    func live(_ now: Int64) -> Bool { start <= now && stop > now }
    var kickoff: Int64 { (!replay ? match?.start : nil) ?? start }
    var awayLogo: String? { TeamLogos.find(sport, away) ?? match?.away.logo }
    var homeLogo: String? { TeamLogos.find(sport, home) ?? match?.home.logo }
}

/// Finds matchups ("Boston College at Miami") in the guide and sorts them by sport. Port of Games.java.
enum Games {
    static let sportsList: [[String]] = [
        ["College Football", "college football", "ncaa football", "ncaaf", "cfb", "fcs football", "bowl game"],
        ["NFL", "nfl", "monday night football", "sunday night football", "thursday night football"],
        ["College Basketball", "college basketball", "ncaa basketball", "ncaab", "ncaam", "ncaaw", "women's college basketball", "men's college basketball"],
        ["NBA", "nba", "wnba", "g league"],
        ["NHL", "nhl", "hockey", "ahl"],
        ["MLB", "mlb", "baseball"],
        ["Soccer", "soccer", "premier league", "la liga", "laliga", "serie a", "bundesliga", "ligue 1", "mls", "uefa",
         "champions league", "europa league", "liga mx", "fútbol", "futbol", "fa cup", "efl", "copa", "concacaf", "fifa"],
        ["Fights", "ufc", "boxing", "mma", "pfl", "bellator"],
        ["Tennis", "tennis", "atp", "wta"],
        ["Rugby", "rugby", "premiership women's rugby", "pwr", "six nations", "super rugby", "nrl"],
        ["Cricket", "cricket", "big bash", "t20", "odi", "ipl", "the ashes", "test match"],
        ["Football", "football"],
        ["Basketball", "basketball"],
    ]
    static let sportRx: [Rx] = sportsList.map { sp in
        Rx("(?<![\\p{L}])(?:" + sp.dropFirst().map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "|") + ")(?![\\p{L}])")
    }
    static let team = #"([\p{L}0-9.'&()# -]{2,42}?)"#
    static let VS = Rx("^" + team + #"\s+(vs\.?|v\.?|at|@)\s+"# + team + "$", ci: true)
    static let cap = #"((?:[\p{Lu}0-9][\p{L}0-9.'&-]*(?: |$)){1,5})"#
    static let VS_IN = Rx(cap.replacingOccurrences(of: "(?: |$)", with: " ") + #"(vs\.?|v\.?) "# + cap)
    static let TEST = Rx(#"\b\d(?:st|nd|rd|th) test\b"#, ci: true)
    static let ROUND = Rx(#"^(?:(?:Men's |Women's )?(?:Final|Semifinal|Semi-Final|Quarterfinal|Quarter-Final|Round of \d+|R\d+|First Round|Second Round|Third Round))\s*[:\-]?\s+"#, ci: true)
    static let VISIT = Rx(#"^(?:The )?(.{3,40}?) (visit|visits|travel to|head to|host|hosts|welcome|welcomes|take on|takes on|face|faces|meet|meets|battle|battles|square off against|play|plays) (?:the )?(.{3,40}?)(?= at | in | on | for |,|\.|;| as | from | to )"#)
    static let RANK = Rx(#"^(?:No\. ?\d+ |#\d+ )"#)
    static let JUNK = Rx(#"\b(highlights|preview|pregame|postgame|countdown|show|tonight|live from|best of|instant|rewind)\b"#, ci: true)
    static let REPLAY = Rx(#"\b(replay|encore|classic|rewind|re-air|rebroadcast|delayed)\b|\(r\)|^r: "#, ci: true)
    static let replayGap: Int64 = 90 * 60_000
    static let WS = Rx(#"\s+"#), WS2 = Rx(#"\s{2,}"#), BRACKETS = Rx(#"\[[^\]]*\]"#), SYMBOLS = Rx(#"[^\p{L}\p{N}\p{P}\p{Zs}]+"#)
    static let PAREN_END = Rx(#"\s*\([^)]*\)?\s*$"#), PARENS = Rx(#"\s*\([^)]*\)"#)
    static let LIVE_TAG = Rx(#"\s*\((?:[Ll]ive|LIVE|[Nn]ew|NEW|HD|[Ee]n [Vv]ivo)\)\s*"#)
    static let LIVE_PREFIX = Rx(#"^(?:LIVE|Live|NEW|New|En Vivo)\s*[:\-]?\s+"#)

    static func norm(_ s: String) -> String { String(s.lowercased().filter { $0.isLetter || $0.isNumber }) }
    private static func trim(_ s: String) -> String { s.trimmingCharacters(in: .whitespaces) }

    /// Live and upcoming matchups in the kept guide window. Runs in the background on snapshots.
    static func find(channels: [Channel], guide: [String: [Show]], nfl: [Scores.Match]) -> [Game] {
        let now = nowMs()
        var byKey: [String: Game] = [:], order: [String] = []
        var byId: [String: [Channel]] = [:]
        for c in channels { if let id = c.guideId { byId[id, default: []].append(c) } }
        for (id, chans) in byId {
            guard let shows = guide[id] else { continue }
            let sportsGroup = chans.contains { $0.group.lowercased().contains("sport") }
            for s in shows where s.stop > now {
                guard let g = parse(s, sportsGroup) else { continue }
                let slot = g.start / (45 * 60_000)
                let key = "\(norm(g.away))|\(norm(g.home))|\(slot)", swapped = "\(norm(g.home))|\(norm(g.away))|\(slot)"
                var have = byKey[key] ?? byKey[swapped]
                if have == nil { byKey[key] = g; order.append(key); have = g }
                else if !g.replay { have!.replay = false }
                for c in chans where !have!.channels.contains(c) { have!.channels.append(c) }
            }
        }
        var out = order.compactMap { byKey[$0] }
        mergeNicknames(&out)
        addFromEspn(&out, channels, nfl, now)
        var first: [String: Int64] = [:]
        func pair(_ g: Game) -> String { let a = norm(g.away), b = norm(g.home); return a < b ? a + "|" + b : b + "|" + a }
        for g in out { let k = pair(g); first[k] = min(first[k] ?? g.start, g.start) }
        for g in out where g.start - first[pair(g)]! > replayGap { g.replay = true }
        for g in out where g.channels.count > 1 { g.channels.sort { $0.index < $1.index } }
        out.sort { a, b in
            let la = a.live(now), lb = b.live(now)
            return la != lb ? la : a.start < b.start
        }
        return out
    }

    /// Sports that have games: those with live games first, then the usual order.
    static func sports(_ games: [Game], _ now: Int64) -> [String] {
        let order = sportsList.map { $0[0] } + ["Other"]
        let have = order.filter { sp in games.contains { $0.sport == sp } }
        func live(_ sp: String) -> Bool { games.contains { $0.sport == sp && $0.live(now) } }
        return have.sorted { a, b in live(a) != live(b) ? live(a) : order.firstIndex(of: a)! < order.firstIndex(of: b)! }
    }

    static func markPlayed(_ games: [Game]) {
        for g in games {
            if let m = g.match, g.start - m.start > replayGap || (m.done && g.start > m.start + 30 * 60_000) { g.replay = true }
            if !g.replay && g.match == nil && Scores.playedBefore(g, gap: replayGap) { g.replay = true }
        }
    }

    private static func clean(_ s: String?) -> String {
        guard let s else { return "" }
        return trim(LIVE_PREFIX.replace(LIVE_TAG.replace(s, " ")))
    }

    private static func sport(_ text: String) -> String? {
        let t = text.lowercased()
        for (i, rx) in sportRx.enumerated() where rx.find(t) { return sportsList[i][0] }
        return nil
    }

    private static func parse(_ s: Show, _ sportsGroup: Bool) -> Game? {
        var title = clean(s.title), sub = clean(s.sub)
        let desc = s.desc ?? ""
        if title.isEmpty || JUNK.find(title) || (!sub.isEmpty && JUNK.find(sub)) { return nil }
        let replay = s.rerun || REPLAY.find(title) || REPLAY.find(sub) || (!desc.isEmpty && REPLAY.find(String(desc.prefix(60))))
        title = trim(WS.replace(REPLAY.replace(title, " "), " "))
        sub = trim(WS.replace(REPLAY.replace(sub, " "), " "))
        if title.isEmpty { return nil }
        var sp = TEST.find(title) ? "Cricket" : sport(title + " " + sub)
        if sp == nil { sp = sport(String(desc.prefix(160))) }
        if sp == nil && !sportsGroup { return nil }
        let spt = sp ?? "Other"

        var m: [String]?
        if !sub.isEmpty { m = vs(sub) }
        if m == nil, let r = title.range(of: ": ", options: .backwards), r.lowerBound > title.startIndex { m = vs(String(title[r.upperBound...])) }
        if m == nil, let r = title.range(of: " - ", options: .backwards), r.lowerBound > title.startIndex { m = vs(String(title[r.upperBound...])) }
        if m == nil { m = vs(title) }
        if m == nil { m = inside(title) }
        if m == nil && !desc.isEmpty { m = fromDesc(desc) }
        guard let m else { return nil }
        if spt == "Other" && m[1].contains("@") { return nil }
        var league = title
        if m[0].count + m[2].count > title.count - 4 || title.lowercased().contains(m[0].lowercased()) {
            if let r = title.range(of: ": ", options: .backwards), r.lowerBound > title.startIndex { league = String(title[..<r.lowerBound]) } else { league = spt }
        }
        let g = Game(spt, m[0], m[2], m[1], league, s)
        g.replay = replay
        return g
    }

    private static func vs(_ s: String) -> [String]? {
        guard let m = VS.first(trim(s)), let a = teamName(m.g[1]), let b = teamName(m.g[3]) else { return nil }
        let j = m.g[2].lowercased()
        return [a, j == "at" || j == "@" ? "  @  " : "  vs  ", b]
    }

    private static func inside(_ t: String) -> [String]? {
        guard let m = VS_IN.first(t), let a = teamName(m.g[1]), let b = teamName(trimSport(m.g[3])) else { return nil }
        return [a, "  vs  ", b]
    }

    private static func trimSport(_ t: String) -> String {
        let low = t.lowercased()
        for rx in sportRx { if let m = rx.first(low), m.at > 0 { return (t as NSString).substring(to: m.at) } }
        return t
    }

    private static func fromDesc(_ d: String) -> [String]? {
        if let i = inside(d) { return i }
        guard let m = VISIT.first(d), let a = teamName(m.g[1]), let b = teamName(m.g[3]) else { return nil }
        let verb = m.g[2]
        if verb.hasPrefix("host") || verb.hasPrefix("welcome") { return [b, "  @  ", a] }
        if verb.hasPrefix("visit") || verb.hasPrefix("travel") || verb.hasPrefix("head") { return [a, "  @  ", b] }
        return [a, "  vs  ", b]
    }

    private static func teamName(_ t0: String) -> String? {
        var t = ROUND.replace(trim(t0))
        t = trim(WS2.replace(SYMBOLS.replace(BRACKETS.replace(t, " "), " "), " "))
        t = PARENS.replace(PAREN_END.replace(t))
        t = trim(RANK.replace(trim(t)))
        guard t.count >= 2, t.count <= 40, let c = t.first, c.isUppercase || c.isNumber else { return nil }
        return t
    }

    private static func nick(_ team: String) -> String { norm(team.split(separator: " ").last.map(String.init) ?? team) }
    private static func nameScore(_ g: Game) -> Int {
        var s = g.away.count + g.home.count
        if ["NFL ", "York ", "Orleans ", "England ", "Angeles "].contains(where: { g.away.hasPrefix($0) }) || g.home.hasPrefix("NFL ") { s -= 100 }
        return s
    }
    private static func mergeNicknames(_ out: inout [Game]) {
        var i = 0
        while i < out.count {
            var a = out[i]
            var j = out.count - 1
            while j > i {
                let b = out[j]
                if a.sport == b.sport && abs(a.start - b.start) <= 90 * 60_000 {
                    let a1 = nick(a.away), a2 = nick(a.home), b1 = nick(b.away), b2 = nick(b.home)
                    if !a1.isEmpty && !a2.isEmpty && ((a1 == b1 && a2 == b2) || (a1 == b2 && a2 == b1)) {
                        let sa = nameScore(a), sb = nameScore(b)
                        let keep = (sa != sb ? sa > sb : a.start <= b.start) ? a : b, drop = keep === a ? b : a
                        for c in drop.channels where !keep.channels.contains(c) { keep.channels.append(c) }
                        if !drop.replay { keep.replay = false }
                        out[i] = keep; out.remove(at: j); a = keep
                    }
                }
                j -= 1
            }
            i += 1
        }
    }

    private static let markets: [String: [String]] = [
        "ARI": ["phoenix", "arizona"], "ATL": ["atlanta"], "BAL": ["baltimore"], "BUF": ["buffalo"], "CAR": ["charlotte", "carolina"],
        "CHI": ["chicago"], "CIN": ["cincinnati"], "CLE": ["cleveland"], "DAL": ["dallas", "fort worth"], "DEN": ["denver"],
        "DET": ["detroit"], "GB": ["green bay", "milwaukee"], "HOU": ["houston"], "IND": ["indianapolis"], "JAX": ["jacksonville"],
        "KC": ["kansas city"], "LV": ["las vegas"], "LAC": ["los angeles"], "LAR": ["los angeles"], "MIA": ["miami"],
        "MIN": ["minneapolis", "minnesota", "twin cities"], "NE": ["boston", "new england"], "NO": ["new orleans"],
        "NYG": ["new york"], "NYJ": ["new york"], "PHI": ["philadelphia"], "PIT": ["pittsburgh"], "SF": ["san francisco", "bay area"],
        "SEA": ["seattle"], "TB": ["tampa"], "TEN": ["nashville", "tennessee"], "WSH": ["washington"]]

    /// Regional NFL games the guide only calls "NFL Football": list them on the local station of ESPN's network.
    private static func addFromEspn(_ out: inout [Game], _ channels: [Channel], _ ms: [Scores.Match], _ now: Int64) {
        for m in ms {
            if m.done || m.start > now + 30 * 60_000 || m.start < now - 5 * 3600_000 { continue }
            let a = Scores.norm(m.away.name), h = Scores.norm(m.home.name)
            if out.contains(where: { let x = nick($0.away), y = nick($0.home); return (x == a && y == h) || (x == h && y == a) }) { continue }
            let net = m.net.lowercased()
            let word = ["cbs", "fox", "nbc", "abc"].first { net.hasPrefix($0) }
            let nw = word.map { Rx("\\b\($0)\\b") }
            let cities = [m.home.abbr, m.away.abbr].flatMap { markets[$0] ?? [] }
            let an = m.away.name.lowercased(), hn = m.home.name.lowercased()
            var chans: [Channel] = []
            for c in channels {
                let n = c.name.lowercased()
                if n.contains(an) || n.contains(hn) { chans.append(c); continue }
                guard let nw, nw.find(n) else { continue }
                if cities.contains(where: { n.contains($0) }) { chans.append(c) }
            }
            if chans.isEmpty { continue }
            let s = Show(start: m.start, stop: m.start + 4 * 3600_000, title: m.away.name + " @ " + m.home.name, sub: nil, desc: nil)
            let g = Game("NFL", m.away.name, m.home.name, "  @  ", "NFL", s)
            g.channels = chans
            out.append(g)
        }
    }
}
