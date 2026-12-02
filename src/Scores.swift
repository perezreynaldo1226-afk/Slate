import Foundation

/// Team logos and live scores from ESPN's public scoreboard (nothing about the user is sent).
enum Scores {
    static let base = "https://site.api.espn.com/apis/site/v2/sports/"

    struct Team { let name: String; let logo: String?; let score: String; let abbr: String; let keys: [String] }
    struct Match {
        let away, home: Team
        let state, detail: String
        let start: Int64
        var net = ""
        var live: Bool { state == "in" }
        var done: Bool { state == "post" }
    }

    private static var byFeed: [String: [Match]] = [:]   // main thread only
    private static var fetchedAt: [String: Int64] = [:]

    static func matches(_ feed: String) -> [Match] { byFeed[feed] ?? [] }

    // MARK: score ticks (the number lights up when it changes)
    static let ticked = Notification.Name("scores.ticked")
    static var tickedAt: [String: Date] = [:]
    static func key(_ m: Match) -> String { m.away.name + "|" + m.home.name }
    /// Seconds since this game's score changed, while it's still worth showing (under 2.5 s).
    static func tickAge(_ g: Game?) -> Double? {
        guard let m = g?.match, let t = tickedAt[key(m)] else { return nil }
        let a = Date().timeIntervalSince(t)
        return a < 2.5 ? a : nil
    }
    static func ticked(_ g: Game?) -> Bool {
        guard let m = g?.match, let t = tickedAt[key(m)] else { return false }
        return Date().timeIntervalSince(t) < 8
    }

    static func feeds(_ sport: String) -> [String] {
        switch sport {
        case "College Football": return ["football/college-football/scoreboard?groups=80&limit=300", "football/college-football/scoreboard?groups=81&limit=300"]
        case "NFL": return ["football/nfl/scoreboard"]
        case "Football": return ["football/nfl/scoreboard", "football/college-football/scoreboard?groups=80&limit=300"]
        case "College Basketball": return ["basketball/mens-college-basketball/scoreboard?groups=50&limit=400", "basketball/womens-college-basketball/scoreboard?groups=50&limit=400"]
        case "NBA": return ["basketball/nba/scoreboard", "basketball/wnba/scoreboard"]
        case "Basketball": return ["basketball/nba/scoreboard", "basketball/mens-college-basketball/scoreboard?groups=50&limit=400"]
        case "NHL": return ["hockey/nhl/scoreboard"]
        case "MLB": return ["baseball/mlb/scoreboard"]
        case "Soccer": return ["eng.1", "esp.1", "ita.1", "ger.1", "fra.1", "usa.1", "mex.1", "uefa.champions", "uefa.europa", "eng.fa", "eng.league_cup"].map { "soccer/\($0)/scoreboard" }
        default: return []
        }
    }

    /// Fetches what these games need (live feeds every 60 s, others every 5 min), then attaches matches. Main thread in/out.
    static func refresh(_ games: [Game], done: @escaping () -> Void) {
        let now = nowMs()
        var need: [String] = []
        for sp in Set(games.map(\.sport)) { for f in feeds(sp) where !need.contains(f) { need.append(f) } }
        need.append("football/nfl/scoreboard")
        let stale = need.filter { f in
            let live = (byFeed[f] ?? []).contains { $0.live || ($0.start <= now && !$0.done) }
            guard let at = fetchedAt[f] else { return true }
            return now - at >= (live ? 60_000 : 300_000)
        }
        let g = DispatchGroup()
        var got: [String: [Match]] = [:]
        let lock = NSLock()
        for f in Set(stale) {
            g.enter()
            get(base + f) { data in
                if let data, let ms = parse(data) { lock.lock(); got[f] = ms; lock.unlock() }
                g.leave()
            }
        }
        g.notify(queue: .main) {
            for f in got.keys { fetchedAt[f] = nowMs() }
            let apply = {
                for (f, ms) in got { byFeed[f] = ms }
                attach(games)
                done()
            }
            // the stream runs behind live: hold new scores back the same amount (not on the first load)
            let seen = !got.isEmpty && got.keys.allSatisfy { byFeed[$0] != nil }
            if seen && Spoilers.delay > 0 { DispatchQueue.main.asyncAfter(deadline: .now() + Spoilers.delay, execute: apply) } else { apply() }
        }
    }

    static func attach(_ games: [Game]) {
        var any = false
        for g in games {
            var best: Match?
            outer: for f in feeds(g.sport) { for m in byFeed[f] ?? [] where fits(g, m) { best = m; break outer } }
            if let o = g.match, let b = best, !o.away.score.isEmpty, key(o) == key(b),
               o.away.score != b.away.score || o.home.score != b.home.score {
                if tickedAt[key(b)].map({ Date().timeIntervalSince($0) > 3 }) ?? true { tickedAt[key(b)] = Date(); any = true }
            }
            if best != nil || g.match == nil { g.match = best }
        }
        if any { NotificationCenter.default.post(name: ticked, object: nil) }
    }

    static func playedBefore(_ g: Game, gap: Int64) -> Bool {
        for f in feeds(g.sport) {
            for m in byFeed[f] ?? [] {
                let teams = (same(g.away, m.away) && same(g.home, m.home)) || (same(g.away, m.home) && same(g.home, m.away))
                if teams && g.start - m.start > gap { return true }
            }
        }
        return false
    }

    private static func fits(_ g: Game, _ m: Match) -> Bool {
        if abs(m.start - g.start) > 3 * 3600_000 { return false }
        return (same(g.away, m.away) && same(g.home, m.home)) || (same(g.away, m.home) && same(g.home, m.away))
    }

    static func same(_ epgName: String, _ t: Team) -> Bool {
        let e = norm(epgName)
        if e.count < 2 { return false }
        for k in t.keys where !k.isEmpty && e == k { return true }
        for i in 0..<2 { let k = t.keys[i]; if k.count >= 5 && (e.hasSuffix(k) || e.hasPrefix(k)) { return true } }
        if e.count < 5 { return false }
        let full = t.keys[0]
        return full.hasSuffix(e) || (full.hasPrefix(e) && full.count - e.count > 3) || (e.hasPrefix(t.keys[1]) && t.keys[1].count >= 5)
    }

    static func norm(_ s: String?) -> String {
        guard let s else { return "" }
        let f = s.folding(options: .diacriticInsensitive, locale: nil).lowercased().replacingOccurrences(of: "saint", with: "st")
        return String(f.unicodeScalars.filter { ($0 >= "a" && $0 <= "z") || ($0 >= "0" && $0 <= "9") }.map(Character.init))
    }

    static func small(_ logo: String?) -> String? {
        guard let logo, !logo.isEmpty else { return nil }
        let pre = "https://a.espncdn.com/i/"
        return logo.hasPrefix(pre) ? "https://a.espncdn.com/combiner/i?img=/i/" + logo.dropFirst(pre.count) + "&h=96&w=96" : logo
    }

    private static func parse(_ data: Data) -> [Match]? {
        guard let d = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        let iso = DateFormatter(); iso.locale = Locale(identifier: "en_US_POSIX"); iso.timeZone = TimeZone(identifier: "UTC")
        iso.dateFormat = "yyyy-MM-dd'T'HH:mm'Z'"
        var out: [Match] = []
        for e in d["events"] as? [[String: Any]] ?? [] {
            guard let comp = (e["competitions"] as? [[String: Any]])?.first,
                  let cs = comp["competitors"] as? [[String: Any]] else { continue }
            var home: Team?, away: Team?
            for c in cs {
                guard let t = c["team"] as? [String: Any] else { continue }
                let s = { (k: String) in t[k] as? String ?? "" }
                let tm = Team(name: s("shortDisplayName").isEmpty ? s("displayName") : s("shortDisplayName"), logo: small(t["logo"] as? String),
                              score: c["score"] as? String ?? "", abbr: s("abbreviation"),
                              keys: [norm(s("displayName")), norm(s("shortDisplayName")), norm(s("location")), norm(s("name")), norm(s("abbreviation"))])
                if c["homeAway"] as? String == "home" { home = tm } else { away = tm }
            }
            guard let home, let away, let st = (e["status"] as? [String: Any])?["type"] as? [String: Any],
                  let ds = e["date"] as? String, let date = iso.date(from: ds) else { continue }
            var m = Match(away: away, home: home, state: st["state"] as? String ?? "", detail: st["shortDetail"] as? String ?? "",
                          start: Int64(date.timeIntervalSince1970 * 1000))
            if let bc = (comp["broadcasts"] as? [[String: Any]])?.first, let names = bc["names"] as? [String], let n = names.first { m.net = n }
            out.append(m)
        }
        return out
    }

    static func get(_ url: String, done: @escaping (Data?) -> Void) {
        guard let u = URL(string: url) else { done(nil); return }
        var req = URLRequest(url: u, timeoutInterval: 15)
        req.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: req) { d, r, _ in
            done((r as? HTTPURLResponse)?.statusCode == 200 ? d : nil)
        }.resume()
    }

    // MARK: excitement (same rules as the TV)

    private static func scoreOf(_ t: Team) -> Int { Int(t.score.trimmingCharacters(in: .whitespaces)) ?? -1 }
    private static func margin(_ sport: String) -> Int {
        switch sport {
        case "College Football", "NFL", "Football": return 8
        case "College Basketball", "NBA", "Basketball": return 6
        case "MLB": return 2
        case "NHL", "Soccer": return 1
        default: return 3
        }
    }
    static func late(_ g: Game) -> Bool {
        guard let m = g.match, m.live else { return false }
        let d = " " + m.detail.lowercased() + " "
        if d.range(of: #"\b(ot|\dot|overtime|shootout|extra)\b"#, options: .regularExpression) != nil { return true }
        if d.contains("4th") || d.contains("2nd half") { return true }
        if g.sport == "NHL" && d.contains("3rd") { return true }
        if g.sport == "MLB" && (d.contains("8th") || d.contains("9th")) { return true }
        if g.sport == "Soccer", let r = d.range(of: #"(\d+)'"#, options: .regularExpression), let n = Int(d[r].dropLast()), n >= 70 { return true }
        return false
    }
    static func gap(_ g: Game) -> Double {
        guard let m = g.match, m.live else { return -1 }
        let a = scoreOf(m.away), h = scoreOf(m.home)
        if a < 0 || h < 0 { return -1 }
        return Double(abs(a - h)) / Double(margin(g.sport))
    }
    static func close(_ g: Game) -> Bool { let x = gap(g); return x >= 0 && x <= 1 && late(g) }
    static func excitement(_ g: Game) -> Double { let x = gap(g); return x < 0 ? 99 : x + (late(g) ? 0 : 1.5) }
}

/// Every team's logo from ESPN's public team lists (one per league, refreshed weekly). Prefers dark-background logos.
enum TeamLogos {
    private static let maxAge: TimeInterval = 7 * 24 * 3600
    private static var mem: [String: [Scores.Team]] = [:]
    private static var found: [String: String] = [:]
    private static let alias: [String: String] = [
        "sheff utd": "Sheffield United", "sheff wed": "Sheffield Wednesday", "n.forest": "Nottingham Forest", "nottm forest": "Nottingham Forest",
        "man utd": "Manchester United", "man united": "Manchester United", "man city": "Manchester City", "spurs": "Tottenham Hotspur",
        "wolves": "Wolverhampton Wanderers", "qpr": "Queens Park Rangers", "west brom": "West Bromwich Albion", "psg": "Paris Saint-Germain",
        "inter": "Internazionale", "atletico": "Atlético Madrid", "atlético de madrid": "Atlético Madrid", "barca": "Barcelona",
        "bayern": "Bayern Munich", "dortmund": "Borussia Dortmund", "leverkusen": "Bayer Leverkusen", "gladbach": "Borussia Mönchengladbach",
        "brighton": "Brighton & Hove Albion", "newcastle": "Newcastle United"]

    static func lists(_ sport: String) -> [String] {
        switch sport {
        case "NFL": return ["football/nfl"]
        case "College Football": return ["football/college-football"]
        case "Football": return ["football/nfl", "football/college-football"]
        case "NBA": return ["basketball/nba", "basketball/wnba"]
        case "College Basketball": return ["basketball/mens-college-basketball", "basketball/womens-college-basketball"]
        case "Basketball": return ["basketball/nba", "basketball/mens-college-basketball"]
        case "NHL": return ["hockey/nhl"]
        case "MLB": return ["baseball/mlb"]
        case "Soccer": return ["eng.1", "eng.2", "eng.3", "eng.4", "esp.1", "esp.2", "ita.1", "ger.1", "fra.1", "usa.1", "mex.1", "sco.1", "por.1", "ned.1", "bra.1", "arg.1",
                               "uefa.champions", "uefa.europa", "usa.nwsl", "eng.w.1"].map { "soccer/" + $0 }
        case "Other": return ["College Basketball", "College Football", "NBA", "NFL", "NHL", "MLB", "Soccer"].flatMap(lists)
        default: return []
        }
    }

    private static func file(_ l: String) -> URL {
        let d = Playlist.dir.appendingPathComponent("teams", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d.appendingPathComponent(l.replacingOccurrences(of: "/", with: "_") + ".json")
    }

    /// Downloads missing/old team lists. Main thread in/out.
    static func ensure(_ sports: Set<String>, done: @escaping () -> Void) {
        let want = Set(sports.flatMap(lists)).filter { l in
            let f = file(l)
            guard let a = try? FileManager.default.attributesOfItem(atPath: f.path), let m = a[.modificationDate] as? Date else { return true }
            return Date().timeIntervalSince(m) > maxAge
        }
        if want.isEmpty { done(); return }
        let g = DispatchGroup()
        for l in want {
            g.enter()
            Scores.get(Scores.base + l + "/teams?limit=1000") { data in
                defer { g.leave() }
                guard let data, let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                      let sp = (root["sports"] as? [[String: Any]])?.first, let lg = (sp["leagues"] as? [[String: Any]])?.first,
                      let teams = lg["teams"] as? [[String: Any]] else { return }
                var out: [[String: String]] = []
                for w in teams {
                    guard let t = w["team"] as? [String: Any], let logo = pick(t["logos"] as? [[String: Any]]) else { continue }
                    let s = { (k: String) in t[k] as? String ?? "" }
                    out.append(["d": s("displayName"), "s": s("shortDisplayName"), "l": s("location"), "n": s("name"), "a": s("abbreviation"), "logo": logo])
                }
                if let j = try? JSONSerialization.data(withJSONObject: out) { try? j.write(to: file(l), options: .atomic) }
            }
        }
        g.notify(queue: .main) { mem = [:]; found = found.filter { !$0.value.isEmpty }; done() }
    }

    private static func pick(_ logos: [[String: Any]]?) -> String? {
        var def: String?, dark: String?
        for o in logos ?? [] {
            let rel = o["rel"] as? [String] ?? []
            guard let href = o["href"] as? String, !href.isEmpty, !rel.contains("scoreboard") else { continue }
            if rel.contains("dark") && dark == nil { dark = href }
            if rel.contains("default") && def == nil { def = href }
        }
        return Scores.small(dark ?? def)
    }

    private static func teams(_ l: String) -> [Scores.Team] {
        if let t = mem[l] { return t }
        guard let d = try? Data(contentsOf: file(l)), let a = try? JSONSerialization.jsonObject(with: d) as? [[String: String]] else { return [] }
        let t = a.map { o in Scores.Team(name: o["s"] ?? "", logo: o["logo"], score: "", abbr: o["a"] ?? "",
                                         keys: ["d", "s", "l", "n", "a"].map { Scores.norm(o[$0]) }) }
        mem[l] = t
        return t
    }

    /// The sport of a game the guide couldn't place ("Virginia vs Syracuse"): the first league whose team list
    /// has both names exactly. Women's lists come after men's, so a shared school lands on the men's sport name,
    /// which is the same sidebar row anyway.
    static func sport(of away: String, _ home: String) -> String? {
        let a = Scores.norm(alias[away.lowercased()] ?? away), h = Scores.norm(alias[home.lowercased()] ?? home)
        guard a.count >= 3, h.count >= 3 else { return nil }
        for sp in ["College Basketball", "College Football", "NBA", "NFL", "NHL", "MLB", "Soccer"] {
            for l in lists(sp) {
                let ts = teams(l)
                let has = { (n: String) in ts.contains { $0.keys[0] == n || $0.keys[1] == n } }
                if has(a) && has(h) { return sp }
            }
        }
        return nil
    }

    static func find(_ sport: String, _ name: String) -> String? {
        let k = sport + "|" + name
        if let hit = found[k] { return hit.isEmpty ? nil : hit }
        var loose: Scores.Team?, url: String?
        let n = Scores.norm(alias[name.trimmingCharacters(in: .whitespaces).lowercased()] ?? name)
        let other = sport == "Other"
        outer: for l in lists(sport) {
            for t in teams(l) {
                if t.keys[0] == n || t.keys[1] == n { url = t.logo; break outer }
                if !other && loose == nil && Scores.same(name, t) { loose = t }
            }
        }
        url = url ?? loose?.logo
        found[k] = url ?? ""
        return url
    }
}
