import Foundation

enum PlaybackPolicy {
    static func allowed(count: Int, selected: Int, limit: Int) -> Set<Int> {
        guard count > 0, (0..<count).contains(selected), limit > 0 else { return [] }
        return Set(([selected] + (0..<count).filter { $0 != selected }).prefix(limit))
    }
}
