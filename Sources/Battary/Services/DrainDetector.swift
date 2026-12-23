import Foundation

/// User preferences for minute sampling and sustained power warnings.
struct DrainSettings: Equatable {
    let enabled: Bool
    let alerts: Bool
    let watts: Int
    let minutes: Int

    /// Bounds externally edited preferences to the same ranges as the controls.
    init(defaults: UserDefaults = .standard) {
        enabled = defaults.bool(forKey: BattarySettings.drainEnabledKey)
        alerts = defaults.bool(forKey: BattarySettings.drainAlertsKey)
        let power = defaults.integer(forKey: BattarySettings.drainWattsKey)
        let duration = defaults.integer(forKey: BattarySettings.drainMinutesKey)
        watts = BattarySettings.drainWattRange.contains(power) ? power : 12
        minutes = BattarySettings.drainMinuteRange.contains(duration) ? duration : 3
    }
}

/// Current power band, independent of how long a warning takes to trigger.
enum DrainLevel {
    case normal, elevated, high

    /// The upper threshold is exclusive, so exactly 12 W is elevated by default.
    init(watts: Double, threshold: Int) {
        self = watts > Double(threshold) ? .high : watts >= 8 ? .elevated : .normal
    }
}

/// Tracks an uninterrupted run of fresh above-threshold battery readings.
struct DrainDetector {
    private var start: Date?
    private var last: Date?
    private var total = 0.0
    private var count = 0
    private(set) var reported = false

    /// Emits one event after the full duration, even when notifications are muted.
    mutating func record(_ sample: BatterySnapshot, settings: DrainSettings) -> DrainEvent? {
        guard settings.enabled, sample.canMonitorDrain,
              let watts = sample.currentPowerW, watts.isFinite,
              DrainLevel(watts: watts, threshold: settings.watts) == .high else {
            self = DrainDetector()
            return nil
        }

        let now = sample.timestamp
        if let last, !(0...90).contains(now.timeIntervalSince(last)) {
            self = DrainDetector()
        }
        last = now
        guard !reported else { return nil }

        total += watts
        count += 1
        guard let start else {
            start = now
            return nil
        }
        let minutes = Int(now.timeIntervalSince(start) / 60)
        guard minutes >= settings.minutes else { return nil }
        reported = true
        return DrainEvent(timestamp: now, averageWatts: total / Double(count), minutes: minutes)
    }
}

extension BatterySnapshot {
    var canMonitorDrain: Bool {
        powerSource == .battery && isOnBattery
    }
}
