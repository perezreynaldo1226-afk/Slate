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
    }
    struct Snapshot: Codable {
        var at = Date()
        var games: [Game] = []
        static let empty = Snapshot()
    }

    static func save(_ s: Snapshot) { defaults.set(try? JSONEncoder().encode(s), forKey: "snapshot") }
    static func load() -> Snapshot { (defaults.data(forKey: "snapshot")).flatMap { try? JSONDecoder().decode(Snapshot.self, from: $0) } ?? .empty }
}

#if canImport(ActivityKit)
@available(iOS 16.1, *)
struct SlateActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var awayScore: String
        var homeScore: String
        var status: String
        var channel: String
    }
    var away: String
    var home: String
}
#endif
