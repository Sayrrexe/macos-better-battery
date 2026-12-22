import Foundation

/// One confirmed interval, without process paths, arguments or window titles.
struct DrainEvent: Codable, Equatable {
    let timestamp: Date
    let averageWatts: Double
    let minutes: Int
    var possibleCause: String?
    var isSystem = false
}

struct BatteryStats: Equatable {
    var sinceUnplugged: TimeInterval?
    var spentLastHourPercent: Double?
    var averageDrainPercentPerHour: Double?
    var historyEstimatedTimeRemainingMinutes: Int?
    var screenOnSinceUnplugged: TimeInterval?
    var usableSampleCount: Int = 0

    static let empty = BatteryStats()
}
