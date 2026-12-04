import Foundation

for count in 0...4 {
    for selected in -1...4 {
        for limit in 0...5 {
            let actual = PlaybackPolicy.allowed(count: count, selected: selected, limit: limit)
            if count == 0 || selected < 0 || selected >= count || limit == 0 {
                precondition(actual.isEmpty)
            } else {
                precondition(actual.count == min(count, limit))
                precondition(actual.contains(selected))
                precondition(actual.allSatisfy { (0..<count).contains($0) })
            }
        }
    }
}
print("Playback allocation: 180 cases passed")
