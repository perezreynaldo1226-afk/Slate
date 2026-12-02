import Foundation
#if canImport(ActivityKit)
import ActivityKit
#endif

/// Shared by the app and the widget extension (compiled into both).
enum Shared {
    /// AltStore/SideStore add your team id to the bundle id and to the App Group the same way,
    /// so the group is always "group." + the app's bundle id (minus ".widget" inside the extension).
    static var group: String {
        var id = Bundle.main.bundleIdentifier ?? "app.slate.phone"
        if id.hasSuffix(".widget") { id = String(id.dropLast(".widget".count)) }
        return "group." + id
    }
    static var defaults: UserDefaults { UserDefaults(suiteName: group) ?? .standard }

    struct Game: Codable, Hashable {
        var away: String, home: String
        var awayScore: String?, homeScore: String?
        var status: String
        var live: Bool
        var mine: Int        // DeVig legs riding on it
    }
    struct Snapshot: Codable {
        var at = Date()
        var games: [Game] = []
        var openBets = 0, liveLegs = 0, wonLegs = 0, lostLegs = 0
        var stake: Double = 0, pays: Double = 0
        var devig = false
        static let empty = Snapshot()
    }

    static func save(_ s: Snapshot) { defaults.set(try? JSONEncoder().encode(s), forKey: "snapshot") }
    static func load() -> Snapshot { (defaults.data(forKey: "snapshot")).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } ?? .empty }
    /// Lets the widget refresh bets and scores itself between app launches.
    static var devigCode: String? {
        get { defaults.string(forKey: "devig_code") }
        set { defaults.set(newValue, forKey: "devig_code") }
    }
}

#if canImport(ActivityKit)
@available(iOS 16.1, *)
struct SlateActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var awayScore: String
        var homeScore: String
        var status: String
        var channel: String
        var legs: String      // "2 of 3 legs hit" or ""
    }
    var away: String
    var home: String
}
#endif
