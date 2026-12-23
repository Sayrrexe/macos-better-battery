import Foundation

/// Supplies controllable power and timestamps without altering the Mac's power state.
private final class Reader: BatterySnapshotReading {
    var sample = BatterySnapshot(timestamp: Date(timeIntervalSince1970: 0), powerSource: .battery,
                                 stateOfChargePercent: 90, currentPowerW: 15, isExternalPowerConnected: false)
    var reads = 0

    /// A summary deliberately lacks watts, like the real lightweight reader.
    func readSnapshot(depth: BatteryReadDepth) -> BatterySnapshot {
        reads += 1
        var reading = sample
        if depth == .summary { reading.currentPowerW = nil }
        return reading
    }
}

/// Records notification requests without asking macOS for permissions.
@MainActor
private final class Alerts: LowBatteryNotifying {
    var warnings: [DrainEvent] = []
    /// Ignores permission prompts.
    func requestAuthorizationIfNeeded() {}
    /// The simulated battery never reaches a low charge.
    func showLowBatteryWarning(percent: Int) { preconditionFailure("Unexpected low battery") }
    /// Captures the warning for later assertions.
    func showDrainWarning(_ event: DrainEvent) { warnings.append(event) }
}

/// Replays minute readings, display refreshes and power transitions.
@main
struct DrainMonitorRegression {
    /// Exercises the real monitor with isolated preferences and history.
    @MainActor static func main() throws {
        ProcessUsageRegression.run()
        let low = AppMetadata.lowBatteryNotificationIdentifier(percent: 20)
        let high = "\(AppMetadata.bundleIdentifier).highDrain"
        let delivered = [low, "\(low).old", "\(low)0", high, "\(high).old"]
        precondition(LowBatteryNotifier.previousAlerts(for: low, in: delivered) == [low, "\(low).old"])
        precondition(LowBatteryNotifier.previousAlerts(for: high, in: delivered) == [high, "\(high).old"])
        precondition(DrainLevel(watts: 7.99, threshold: 12) == .normal)
        precondition(DrainLevel(watts: 8, threshold: 12) == .elevated)
        precondition(DrainLevel(watts: 12, threshold: 12) == .elevated)
        precondition(DrainLevel(watts: 12.01, threshold: 12) == .high)
        let defaults = UserDefaults(suiteName: UUID().uuidString)!
        defaults.register(defaults: [BattarySettings.drainEnabledKey: true, BattarySettings.drainAlertsKey: true,
                                     BattarySettings.drainWattsKey: 12, BattarySettings.drainMinutesKey: 3])
        let reader = Reader()
        let alerts = Alerts()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let legacy = """
        {"samples":[{"timestamp":"1969-12-31T23:59:00Z","percent":91,"isOnBattery":true}],"displayEvents":[]}
        """
        try Data(legacy.utf8).write(to: file)
        let history = BatteryHistoryStore(fileURL: file)
        precondition(history.sampleCount == 1 && history.drainEvents.isEmpty)
        let monitor = BatteryMonitor(reader: reader, historyStore: history, lowBatteryNotifier: alerts,
                                     drainSettings: DrainSettings(defaults: defaults), startsAutomatically: false)

        /// Advances the sample clock without waiting for a real timer or sending a banner.
        func tick(_ watts: Double?, after seconds: Double = 60) {
            reader.sample.timestamp.addTimeInterval(seconds)
            reader.sample.currentPowerW = watts
            monitor.refresh(depth: .details, reason: .minute)
        }

        precondition(monitor.isMonitoringDrain && monitor.drainEvents.isEmpty)
        tick(13)
        reader.sample.currentPowerW = nil
        monitor.refresh(depth: .details, reason: .popoverOpened)
        tick(17)
        precondition(alerts.warnings.isEmpty && !monitor.hasHighDrain)
        tick(15)
        precondition(alerts.warnings.count == 1 && alerts.warnings.first?.averageWatts == 15)
        tick(15)
        tick(15)
        precondition(alerts.warnings.count == 1 && monitor.hasHighDrain)
        tick(12)
        precondition(!monitor.hasHighDrain)
        tick(16)
        tick(16)
        tick(nil)
        precondition(monitor.snapshot.currentPowerW == nil)
        tick(16)
        tick(16, after: 180)
        tick(16)
        precondition(alerts.warnings.count == 1)

        monitor.setSleeping(true)
        let reads = reader.reads
        tick(16, after: 3600)
        precondition(reader.reads == reads && !monitor.isMonitoringDrain)
        monitor.setSleeping(false)
        tick(16)
        tick(16)
        precondition(alerts.warnings.count == 1)
        reader.sample.isExternalPowerConnected = true
        reader.sample.powerSource = .powerAdapter
        monitor.refresh(depth: .summary, reason: .powerSourceChange)
        precondition(!monitor.isMonitoringDrain && monitor.topProcesses.isEmpty)
        reader.sample.isCharging = true
        tick(16)
        precondition(!monitor.isMonitoringDrain)
        reader.sample.isCharging = false
        reader.sample.isExternalPowerConnected = false
        reader.sample.powerSource = .battery
        monitor.refresh(depth: .summary, reason: .powerSourceChange)
        tick(16)
        tick(16)
        precondition(alerts.warnings.count == 1)
        tick(16)
        precondition(alerts.warnings.count == 2 && monitor.hasHighDrain)
        monitor.setSleeping(true)
        precondition(!monitor.hasHighDrain)
        monitor.setSleeping(false)

        defaults.register(defaults: [BattarySettings.drainAlertsKey: false, BattarySettings.drainWattsKey: 20,
                                     BattarySettings.drainMinutesKey: 1])
        monitor.applyDrainSettings(DrainSettings(defaults: defaults))
        tick(20)
        tick(21)
        precondition(monitor.drainEvents.count == 2)
        tick(21)
        precondition(monitor.drainEvents.count == 3 && alerts.warnings.count == 2 && monitor.hasHighDrain)
        defaults.register(defaults: [BattarySettings.drainEnabledKey: false])
        monitor.applyDrainSettings(DrainSettings(defaults: defaults))
        tick(25)
        tick(25)
        precondition(!monitor.isMonitoringDrain && !monitor.hasHighDrain && monitor.drainEvents.count == 3)
        precondition(BatteryHistoryStore(fileURL: file).drainEvents == monitor.drainEvents)
        for i in 1...6 {
            history.recordDrainEvent(DrainEvent(timestamp: Date(timeIntervalSince1970: Double(i)),
                                                averageWatts: 15, minutes: i))
        }
        precondition(BatteryHistoryStore(fileURL: file).drainEvents.map(\.minutes) == [6, 5, 4, 3, 2])
        print("Drain detection, power transitions, history, alerts and CPU grouping passed")
    }
}
