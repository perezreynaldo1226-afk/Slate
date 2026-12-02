import SwiftUI
import WidgetKit
import ActivityKit

private extension Color {
    init(_ hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    static let bg = Color(0x0B0C0F), card = Color(0x15171C), ink = Color(0xF3F4F6), dim = Color(0x9AA3B2), faint = Color(0x5A6377)
    static let live = Color(0xFF453A), win = Color(0x3DDC84), amber = Color(0xFFB547)
}

@main
struct SlateWidgets: WidgetBundle {
    var body: some Widget {
        TonightWidget()
        LiveScoreActivity()
    }
}

// MARK: home screen / lock screen widget

struct Entry: TimelineEntry { let date: Date; let s: Shared.Snapshot }

struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: Date(), s: sample) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        let s = Shared.load()
        completion(Entry(date: Date(), s: context.isPreview && s.games.isEmpty ? sample : s))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        Feed.refresh { s in
            let live = s.games.contains { $0.live } || s.liveLegs > 0
            completion(Timeline(entries: [Entry(date: Date(), s: s)], policy: .after(Date().addingTimeInterval(live ? 300 : 1800))))
        }
    }
    private var sample: Shared.Snapshot {
        var s = Shared.Snapshot()
        s.games = [.init(away: "BOS", home: "NYK", awayScore: "88", homeScore: "91", status: "Q4 4:12", live: true, mine: 1),
                   .init(away: "KC", home: "BUF", awayScore: "17", homeScore: "14", status: "3rd 9:40", live: true, mine: 0),
                   .init(away: "LAD", home: "SD", awayScore: nil, homeScore: nil, status: "9:10 PM", live: false, mine: 0)]
        s.devig = true; s.openBets = 2; s.liveLegs = 2; s.wonLegs = 1; s.stake = 20; s.pays = 74
        return s
    }
}

/// The widget can pull bets and scores from DeVig itself when the app has linked a TV code.
enum Feed {
    struct FGame: Decodable { let away: String; let home: String; let `as`: Int?; let hs: Int?; let state: String; let detail: String?; let mine: Int? }
    struct Leg: Decodable { let state: String? }
    struct Bet: Decodable { let stake: Double?; let pays: Double?; let done: String?; let legs: [Leg] }
    struct Data: Decodable { let games: [FGame]?; let bets: [Bet]? }

    static func refresh(_ done: @escaping (Shared.Snapshot) -> Void) {
        var s = Shared.load()
        guard let code = Shared.devigCode, !code.isEmpty, let u = URL(string: "https://devigai.pages.dev/api/tv?key=" + code) else { done(s); return }
        var r = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        r.setValue("Slate", forHTTPHeaderField: "User-Agent")
        URLSession.shared.dataTask(with: r) { d, _, _ in
            guard let d, let f = try? JSONDecoder().decode(Data.self, from: d) else { done(s); return }
            let open = (f.bets ?? []).filter { $0.done == nil }
            let legs = open.flatMap(\.legs)
            s.devig = true; s.openBets = open.count
            s.stake = open.compactMap(\.stake).reduce(0, +); s.pays = open.compactMap(\.pays).reduce(0, +)
            s.liveLegs = legs.filter { $0.state == "live" }.count
            s.wonLegs = legs.filter { $0.state == "won" }.count
            s.lostLegs = legs.filter { $0.state == "lost" }.count
            let fresh = (f.games ?? []).filter { $0.state == "in" || ($0.mine ?? 0) > 0 && $0.state != "post" }.map {
                Shared.Game(away: $0.away, home: $0.home, awayScore: $0.as.map(String.init), homeScore: $0.hs.map(String.init),
                            status: $0.detail ?? ($0.state == "in" ? "Live" : ""), live: $0.state == "in", mine: $0.mine ?? 0)
            }
            if !fresh.isEmpty || Date().timeIntervalSince(s.at) > 3600 {
                s.games = fresh.sorted { ($0.mine > 0 ? 0 : 1, $0.live ? 0 : 1) < ($1.mine > 0 ? 0 : 1, $1.live ? 0 : 1) }
            }
            s.at = Date()
            done(s)
        }.resume()
    }
}

struct TonightWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SlateTonight", provider: Provider()) { e in TonightView(s: e.s).widgetBackground() }
            .configurationDisplayName("Slate · Tonight")
            .description("Live scores, and your DeVig bets if you link them.")
            .supportedFamilies([.systemSmall, .systemMedium, .accessoryRectangular])
    }
}

struct TonightView: View {
    let s: Shared.Snapshot
    @Environment(\.widgetFamily) var family

    var body: some View {
        switch family {
        case .accessoryRectangular: lockScreen
        case .systemSmall: small
        default: medium
        }
    }

    private var lockScreen: some View {
        VStack(alignment: .leading, spacing: 1) {
            if let g = s.games.first {
                Text("\(g.away) \(g.awayScore ?? "") – \(g.homeScore ?? "") \(g.home)").font(.headline).monospacedDigit().lineLimit(1)
                Text(g.status).font(.caption).lineLimit(1)
            } else { Text("Slate").font(.headline); Text("Nothing live").font(.caption) }
            if s.openBets > 0 { Text(betLine).font(.caption2).lineLimit(1) }
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if s.games.isEmpty { Spacer(); Text("Nothing live right now").font(.system(size: 13, weight: .semibold)).foregroundColor(.dim); Spacer() }
            ForEach(s.games.prefix(s.openBets > 0 ? 2 : 3), id: \.self) { row($0, compact: true) }
            Spacer(minLength: 0)
            if s.openBets > 0 { bets }
        }
    }

    private var medium: some View {
        HStack(alignment: .top, spacing: 14) {
            VStack(alignment: .leading, spacing: 7) {
                header
                if s.games.isEmpty { Spacer(); Text("Nothing live right now").font(.system(size: 14, weight: .semibold)).foregroundColor(.dim); Spacer() }
                ForEach(s.games.prefix(3), id: \.self) { row($0, compact: false) }
                Spacer(minLength: 0)
            }
            if s.devig {
                VStack(alignment: .leading, spacing: 4) {
                    Text("BETS").font(.system(size: 10, weight: .heavy)).foregroundColor(.amber)
                    if s.openBets == 0 { Text("No open bets").font(.system(size: 13, weight: .semibold)).foregroundColor(.dim) }
                    else {
                        Text(Self.money(s.pays)).font(.system(size: 22, weight: .bold)).foregroundColor(.ink).monospacedDigit()
                        Text("to win on \(Self.money(s.stake))").font(.system(size: 11)).foregroundColor(.dim)
                        Spacer(minLength: 0)
                        legs
                    }
                    Spacer(minLength: 0)
                }
                .frame(width: 104, alignment: .leading)
            }
        }
    }

    private var header: some View {
        HStack(spacing: 5) {
            Text("SLATE").font(.system(size: 11, weight: .heavy)).foregroundColor(.ink)
            if s.games.contains(where: { $0.live }) { Circle().fill(Color.live).frame(width: 6, height: 6); Text("LIVE").font(.system(size: 10, weight: .heavy)).foregroundColor(.live) }
            Spacer()
        }
    }

    private func row(_ g: Shared.Game, compact: Bool) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text(g.away).foregroundColor(.ink)
                Text(g.awayScore ?? "").foregroundColor(.ink).monospacedDigit()
                Text("–").foregroundColor(.faint)
                Text(g.homeScore ?? "").foregroundColor(.ink).monospacedDigit()
                Text(g.home).foregroundColor(.ink)
                if g.mine > 0 { Image(systemName: "dollarsign.circle.fill").foregroundColor(.amber).font(.system(size: 11)) }
            }
            .font(.system(size: compact ? 13 : 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(g.status).font(.system(size: 11)).foregroundColor(g.live ? .live : .dim).lineLimit(1)
        }
    }

    private var bets: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("\(s.openBets) bet\(s.openBets == 1 ? "" : "s") · \(Self.money(s.pays))").font(.system(size: 12, weight: .bold)).foregroundColor(.amber)
            legs
        }
    }

    private var legs: some View {
        HStack(spacing: 6) {
            if s.wonLegs > 0 { Label("\(s.wonLegs)", systemImage: "checkmark").foregroundColor(.win) }
            if s.liveLegs > 0 { Label("\(s.liveLegs)", systemImage: "dot.radiowaves.left.and.right").foregroundColor(.ink) }
            if s.lostLegs > 0 { Label("\(s.lostLegs)", systemImage: "xmark").foregroundColor(.live) }
        }
        .font(.system(size: 11, weight: .semibold)).labelStyle(TightLabel())
    }

    private var betLine: String { "\(s.openBets) bet\(s.openBets == 1 ? "" : "s") · \(s.wonLegs) hit · \(s.liveLegs) live" }
    static func money(_ v: Double) -> String { v >= 100 ? "$\(Int(v.rounded()))" : String(format: "$%.2f", v) }
}

struct TightLabel: LabelStyle {
    func makeBody(configuration: Configuration) -> some View { HStack(spacing: 2) { configuration.icon; configuration.title } }
}

private extension View {
    @ViewBuilder func widgetBackground() -> some View {
        if #available(iOS 17.0, *) { containerBackground(Color.bg, for: .widget) } else { padding().background(Color.bg) }
    }
}

// MARK: Lock Screen + Dynamic Island

struct LiveScoreActivity: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: SlateActivity.self) { ctx in
            HStack(spacing: 12) {
                team(ctx.attributes.away, ctx.state.awayScore)
                VStack(spacing: 3) {
                    Text(ctx.state.status).font(.system(size: 13, weight: .bold)).foregroundColor(.live).lineLimit(1)
                    Text(ctx.state.channel).font(.system(size: 11)).foregroundColor(.dim).lineLimit(1)
                    if !ctx.state.legs.isEmpty { Text(ctx.state.legs).font(.system(size: 11, weight: .semibold)).foregroundColor(.amber).lineLimit(1) }
                }
                .frame(maxWidth: .infinity)
                team(ctx.attributes.home, ctx.state.homeScore)
            }
            .padding(16)
            .activityBackgroundTint(Color.bg)
            .activitySystemActionForegroundColor(.ink)
        } dynamicIsland: { ctx in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) { team(ctx.attributes.away, ctx.state.awayScore).padding(.leading, 4) }
                DynamicIslandExpandedRegion(.trailing) { team(ctx.attributes.home, ctx.state.homeScore).padding(.trailing, 4) }
                DynamicIslandExpandedRegion(.center) {
                    Text(ctx.state.status).font(.system(size: 13, weight: .bold)).foregroundColor(.live).lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    Text([ctx.state.channel, ctx.state.legs].filter { !$0.isEmpty }.joined(separator: " · "))
                        .font(.system(size: 12)).foregroundColor(.dim).lineLimit(1)
                }
            } compactLeading: {
                Text("\(short(ctx.attributes.away)) \(ctx.state.awayScore)").font(.system(size: 13, weight: .bold)).monospacedDigit()
            } compactTrailing: {
                Text("\(ctx.state.homeScore) \(short(ctx.attributes.home))").font(.system(size: 13, weight: .bold)).monospacedDigit()
            } minimal: {
                Text("\(ctx.state.awayScore)-\(ctx.state.homeScore)").font(.system(size: 11, weight: .bold)).monospacedDigit()
            }
            .keylineTint(.live)
        }
    }

    private func team(_ name: String, _ score: String) -> some View {
        VStack(spacing: 2) {
            Text(score.isEmpty ? "–" : score).font(.system(size: 30, weight: .bold)).foregroundColor(.ink).monospacedDigit()
            Text(name).font(.system(size: 12, weight: .semibold)).foregroundColor(.dim).lineLimit(1).minimumScaleFactor(0.7)
        }
        .frame(minWidth: 70)
    }
    private func short(_ s: String) -> String { String(s.split(separator: " ").last ?? Substring(s)).prefix(4).uppercased() }
}
