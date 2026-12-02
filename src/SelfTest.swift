import AppKit
import AVFoundation

/// `DeVigTV --selftest`: times how fast channels open (cold, warm, multiview) without touching the keyboard
/// or taking focus, logs the numbers, and quits. Never logs stream links.
enum SelfTest {
    static var on: Bool { CommandLine.arguments.contains("--selftest") || shots }
    static var shots: Bool { CommandLine.arguments.contains("--shots") }

    /// `--shots`: takes window screenshots of each screen into the temp folder, then quits. No keys, no focus.
    static func runShots(_ root: Root) {
        Task { @MainActor in
            func snap(_ name: String) async {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let w = root.window?.windowNumber else { return }
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l", "\(w)", NSTemporaryDirectory() + "slate-\(name).png"]
                try? p.run(); p.waitUntilExit()
            }
            // --limit N: fewer streams while the real Slate is also open (the plan allows 4 in all)
            let args = CommandLine.arguments
            Pool.testLimit = args.firstIndex(of: "--limit").flatMap { $0 + 1 < args.count ? Int(args[$0 + 1]) : nil } ?? 3
            var peak = 0
            Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in peak = max(peak, Pool.open) }
            let saved = root.window?.frame
            if let w = root.window, let sc = w.screen { w.setFrame(NSRect(x: sc.visibleFrame.minX + 40, y: sc.visibleFrame.maxY - 900, width: 1440, height: 900), display: true) }
            for _ in 0..<120 where Library.games.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
            try? await Task.sleep(nanoseconds: 9_000_000_000)   // scores + hero preview
            await snap("tonight")
            if let sp = Games.sports(Library.games.filter { !$0.replay }, nowMs()).first { root.sport = sp; root.show(.tonight); await snap("league") }
            root.sport = nil
            root.show(.upcoming); await snap("upcoming")
            if let w = root.window, let sc = w.screen { NSLog("screen %.0f", sc.visibleFrame.width); w.setFrame(NSRect(x: sc.visibleFrame.minX, y: sc.visibleFrame.maxY - 900, width: min(1440, sc.visibleFrame.width), height: 900), display: true) }
            root.setMode(.tv); try? await Task.sleep(nanoseconds: 9_000_000_000); await snap("tv"); root.show(.guide); await snap("guide")
            root.setMode(.sports); root.openSearch(); await snap("palette")
            let team = Library.games.first { $0.live(nowMs()) && !$0.replay }?.home.split(separator: " ").last.map(String.init) ?? "espn"
            root.palette.type(team.lowercased()); await snap("palette-team")
            root.palette.type("espn"); await snap("palette-espn")
            root.palette.close()
            root.setMode(.sports)
            // DeVig: a made-up feed on tonight's live games (no network, nothing real)
            let lg = Library.games.filter { $0.live(nowMs()) && !$0.replay && $0.match != nil }
            if lg.count >= 2 {
                let a = lg[0].match!, b = lg[1].match!
                func fg(_ k: String, _ m: Scores.Match) -> [String: Any] {
                    ["key": k, "sport": "NBA", "away": m.away.name, "home": m.home.name, "as": Int(m.away.score) ?? 0, "hs": Int(m.home.score) ?? 0, "state": "in", "detail": m.detail, "mine": 2]
                }
                let feed: [String: Any] = ["games": [fg("t:1", a), fg("t:2", b)], "bets": [
                    ["id": "p:1", "label": "3-leg parlay", "stake": 10, "pays": 58.4, "n": 3, "won": 1, "lost": 0, "legs": [
                        ["label": "\(a.home.name) to win", "kind": "game", "game": "t:1", "state": "live", "note": "down 6"],
                        ["label": "Over 221.5 total", "kind": "total", "game": "t:1", "state": "won", "note": "hit"],
                        ["label": "\(b.away.name) +4.5", "kind": "spread", "game": "t:2", "state": "live", "note": "covering by 10"]]],
                    ["id": "b:2", "label": "\(b.home.name) ML · DraftKings", "stake": 25, "pays": 47.5, "n": 1, "won": 0, "lost": 0, "legs": [
                        ["label": "\(b.home.name) to win", "kind": "game", "game": "t:2", "state": "live", "note": "down 14"]]],
                    ["id": "b:3", "label": "\(a.away.name) +3.5 · FanDuel", "stake": 20, "pays": 38.2, "n": 1, "won": 1, "lost": 0, "done": "won", "legs": [
                        ["label": "\(a.away.name) +3.5", "kind": "spread", "game": "t:1", "state": "won", "note": "covered"]]]]]
                if let d = try? JSONSerialization.data(withJSONObject: feed) { DeVig.inject(d) }
                root.show(.tonight); await snap("bets-tonight")
                root.showBets(); await snap("bets")
                root.betsView.close()
            }
            // hover scrub on the first live card
            root.show(.tonight)
            _ = root.tonight.testHover(nil)
            for _ in 0..<30 where !root.tonight.testHover(nil) { try? await Task.sleep(nanoseconds: 500_000_000) }
            if root.tonight.testHover(nil) {
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                _ = root.tonight.testHover(0.35)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                if let pl = root.tonight.hoverPlayer, let i = pl.currentItem, let r = i.seekableTimeRanges.last?.timeRangeValue {
                    NSLog("scrub: channel keeps %.1fs, plays %.1fs behind the newest → %.1fs to skim", r.duration.seconds, Tile.margin(i), max(0, r.duration.seconds - Tile.margin(i) - 0.5))
                }
                await snap("scrub")
                _ = root.tonight.testHover(1)
            } else { NSLog("scrub: preview never started") }
            // a score that just changed (made up: marks the top live game as ticked)
            if let g = Library.games.first(where: { $0.live(nowMs()) && !$0.replay && $0.match?.live == true }), let m = g.match {
                root.show(.tonight)
                Scores.tickedAt[Scores.key(m)] = Date().addingTimeInterval(-0.2)
                root.tonight.animateTicks(); await snap("tick")
            }
            root.settings(); await snap("settings"); root.sheet.close()
            let br = Library.games.filter { $0.live(nowMs()) && !$0.replay && Breaks.on($0) }
            NSLog("on a break now: %@", br.map { $0.matchup + " (" + ($0.match?.detail ?? "") + ")" }.joined(separator: ", "))
            let live = Library.games.filter { $0.live(nowMs()) && !$0.replay }.compactMap { $0.channels.first }
            if live.count >= 3 {
                root.watchAlone(live[0], zap: live)      // not the saved multiview, so your slots stay as they are
                root.player.load(Array(live.prefix(3)))
                try? await Task.sleep(nanoseconds: 14_000_000_000)
                await snap("watch")
                // back to live: rewind the big screen 15 s
                let t0 = root.player.tiles[0]
                if let i = t0.player?.currentItem, let r = i.seekableTimeRanges.last?.timeRangeValue {
                    NSLog("live: behind=%.1fs window=%.1fs margin=%.1fs atEnd-%.1f", t0.behindLive, r.duration.seconds, Tile.margin(i), CMTimeRangeGetEnd(r).seconds - i.currentTime().seconds)
                }
                let ok = t0.skip(-15)
                try? await Task.sleep(nanoseconds: 3_000_000_000)
                NSLog("rewind ok=%d behind=%.1fs", ok ? 1 : 0, t0.behindLive)
                await snap("live-pill")
                t0.goLive()
                try? await Task.sleep(nanoseconds: 2_000_000_000)
                NSLog("after L: behind=%.1fs", t0.behindLive)
                root.closePlayer()                 // saves each screen's last picture
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                let n = (try? FileManager.default.contentsOfDirectory(atPath: Playlist.dir.appendingPathComponent("frames").path).count) ?? 0
                NSLog("frames saved: %d", n)
                Pool.drain()                       // cold open: shows the still and the loading line
                root.watchAlone(live[0], zap: live)
                try? await Task.sleep(nanoseconds: 100_000_000)
                await snap("still")
                root.closePlayer()
                // halftime nudge: pretend the first live game with a score is on a break
                let fakeG = br.first ?? Library.games.first { $0.live(nowMs()) && !$0.replay && $0.match?.live == true }
                if br.isEmpty, let m = fakeG?.match { Breaks.fake = Scores.key(m) }
                if let b = fakeG?.channels.first {
                    let others = live.filter { $0 != b }.prefix(2)
                    root.watchAlone(b, zap: live)
                    root.player.load([b] + others)
                    try? await Task.sleep(nanoseconds: 10_000_000_000)
                    await snap("nudge")
                    root.closePlayer()
                    root.watchAlone(b, zap: live)
                    try? await Task.sleep(nanoseconds: 4_000_000_000)
                    await snap("nudge-single")
                    root.closePlayer()
                    Breaks.fake = nil
                }
            }
            var have = 0, miss: [String] = []
            for g in Library.games where !g.replay {
                for (l, n) in [(g.awayLogo, g.away), (g.homeLogo, g.home)] {
                    if l != nil || Flags.emoji(n) != nil { have += 1 } else { miss.append(g.sport + ": " + n) }
                }
            }
            NSLog("logos %d of %d; missing: %@", have, have + miss.count, Array(Set(miss)).sorted().joined(separator: " | "))
            if let saved { root.window?.setFrame(saved, display: false) }
            NSLog("most streams open at once: %d (limit %d)", peak, Pool.limit)
            NSLog("shots done")
            Pool.drain()
            NSApp.terminate(nil)
        }
    }
    private static var out: [String] = []

    static func run(_ root: Root) {
        Task { @MainActor in
            for _ in 0..<40 where Playlist.channels.isEmpty { try? await Task.sleep(nanoseconds: 500_000_000) }
            func find(_ n: String) -> Channel? { Playlist.channels.first { $0.name.uppercased().hasPrefix(n) } }
            let picks = ["CBS", "NBC", "ABC", "FOX"].compactMap(find)
            guard picks.count >= 3 else { finish("not enough test channels (\(picks.count))"); return }
            let (a, b, c) = (picks[0], picks[1], picks[2])

            @MainActor func wait(_ tile: @escaping () -> Tile?, _ label: String) async {
                let t0 = Date()
                while Date().timeIntervalSince(t0) < 30 {
                    if let t = tile(), let f = t.firstFrame { log("\(label): \(f == 0 ? "instant (warm)" : String(format: "%.1f s", f))  [\(t.statsLine)]"); return }
                    try? await Task.sleep(nanoseconds: 100_000_000)
                }
                log("\(label): no picture after 30 s")
            }
            let tile0 = { root.player.tiles.first }

            root.watchAlone(a, zap: picks)
            await wait(tile0, "1. \(a.name) cold")
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            root.closePlayer()
            try? await Task.sleep(nanoseconds: 2_000_000_000)
            root.watchAlone(a, zap: picks)
            await wait(tile0, "2. \(a.name) again after closing")

            Pool.warm(b.url, inUse: [a.url])
            try? await Task.sleep(nanoseconds: 9_000_000_000)
            root.player.tiles.first?.play(b)
            await wait(tile0, "3. switch to \(b.name) after resting on it")

            root.player.tiles.first?.play(a)
            await wait(tile0, "4. back to \(a.name)")

            root.player.load([a, b, c])
            for i in 0..<3 { await wait({ root.player.tiles.count > i ? root.player.tiles[i] : nil }, "5. multiview tile \(i + 1)") }
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if let w = root.window?.windowNumber {
                let p = Process(); p.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                p.arguments = ["-x", "-o", "-l", "\(w)", NSTemporaryDirectory() + "devig-selftest.png"]
                try? p.run(); p.waitUntilExit()
            }
            var ru = rusage(); getrusage(RUSAGE_SELF, &ru)
            log("6. 3 games for 10 s: " + root.player.tiles.map { $0.statsLine }.joined(separator: " | "))
            finish(String(format: "cpu time so far %.1f s", Double(ru.ru_utime.tv_sec) + Double(ru.ru_utime.tv_usec) / 1e6))
        }
    }

    private static func log(_ s: String) { out.append(s); NSLog("selftest %@", s) }
    private static func finish(_ s: String) {
        log(s)
        let path = (NSHomeDirectory() as NSString).appendingPathComponent("Library/Application Support/DeVigTV/selftest.txt")
        try? out.joined(separator: "\n").write(toFile: path, atomically: true, encoding: .utf8)
        Pool.drain()
        NSApp.terminate(nil)
    }
}
