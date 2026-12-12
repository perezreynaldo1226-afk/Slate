import SwiftUI
import WidgetKit
import ActivityKit

private extension Color {
    init(_ hex: UInt32) { self.init(red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255) }
    static let bg = Color(0x0B0C0F), card = Color(0x15171C), ink = Color(0xF3F4F6), dim = Color(0x9AA3B2), faint = Color(0x5A6377)
    static let live = Color(0xFF453A)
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
        let s = Shared.load()
        let live = s.games.contains { $0.live }
        completion(Timeline(entries: [Entry(date: Date(), s: s)], policy: .after(Date().addingTimeInterval(live ? 300 : 1800))))
    }
    private var sample: Shared.Snapshot {
        var s = Shared.Snapshot()
        s.games = [.init(away: "BOS", home: "NYK", awayScore: "88", homeScore: "91", status: "Q4 4:12", live: true),
                   .init(away: "KC", home: "BUF", awayScore: "17", homeScore: "14", status: "3rd 9:40", live: true),
                   .init(away: "LAD", home: "SD", awayScore: nil, homeScore: nil, status: "9:10 PM", live: false)]
        return s
    }
}

struct TonightWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "SlateTonight", provider: Provider()) { e in TonightView(s: e.s).widgetBackground() }
            .configurationDisplayName("Slate · Tonight")
            .description("Live scores from Slate.")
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
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if s.games.isEmpty { Spacer(); Text("Nothing live right now").font(.system(size: 13, weight: .semibold)).foregroundColor(.dim); Spacer() }
            ForEach(s.games.prefix(3), id: \.self) { row($0, compact: true) }
            Spacer(minLength: 0)
        }
    }

    private var medium: some View {
        VStack(alignment: .leading, spacing: 7) {
            header
            if s.games.isEmpty { Spacer(); Text("Nothing live right now").font(.system(size: 14, weight: .semibold)).foregroundColor(.dim); Spacer() }
            ForEach(s.games.prefix(3), id: \.self) { row($0, compact: false) }
            Spacer(minLength: 0)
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
            }
            .font(.system(size: compact ? 13 : 14, weight: .bold)).lineLimit(1).minimumScaleFactor(0.7)
            Text(g.status).font(.system(size: 11)).foregroundColor(g.live ? .live : .dim).lineLimit(1)
        }
    }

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
                    Text(ctx.state.channel)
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
