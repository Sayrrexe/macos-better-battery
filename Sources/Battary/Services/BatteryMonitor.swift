import AppKit
import Combine
import Foundation
import IOKit.ps

enum BatteryRefreshReason: Equatable {
    case startup
    case powerSourceChange
    case wake
    case fallback
    case minute
    case popoverOpened
    case manual
    case historyImported
}

protocol SystemHistoryReading {
    /// Reads recent charge and display events from macOS.
    func readRecentHistory(since cutoff: Date) -> PMSetImportedHistory
}

/// Coordinates battery readings, the popover and local notifications.
@MainActor
final class BatteryMonitor: ObservableObject {
    static let activeSampleInterval: TimeInterval = 60
    static let fallbackSampleInterval: TimeInterval = 60 * 60
    private static let systemHistoryImportInterval: TimeInterval = 5 * 60
    private static let systemHistoryImportWindow: TimeInterval = 48 * 60 * 60

    @Published private(set) var snapshot: BatterySnapshot = .placeholder
    @Published private(set) var stats: BatteryStats = .empty
    @Published private(set) var topProcesses: [ProcessUsage] = []
    @Published private(set) var drainEvents: [DrainEvent]
    @Published private(set) var hasHighDrain = false
    @Published private(set) var processSampleFailed = false

    private var drainSettings: DrainSettings
    private var detector = DrainDetector()
    private var lastProcessSample: ProcessSample?
    private var processTask: Task<Void, Never>?
    private(set) var isMonitoringDrain = false
    private var isSleeping = false
    private var isScreenAwake = true
    private let reader: any BatterySnapshotReading
    private let historyStore: any BatteryHistoryStoring
    private let pmsetLogReader: any SystemHistoryReading
    private let lowBatteryNotifier: any LowBatteryNotifying
    private let usesSystemScheduling: Bool

    private var fallbackTimer: Timer?
    private var minuteTimer: Timer?
    private var powerSourceRunLoopSource: CFRunLoopSource?
    private var workspaceObservers: [NSObjectProtocol] = []
    private var isPopoverVisible = false
    private var hasPublishedSnapshot = false
    private var shownLowBatteryThresholds = Set<Int>()
    private var lastSystemHistoryImportAt: Date?
    private var isImportingSystemHistory = false

    /// Starts with the saved history and establishes the first battery baseline.
    init(
        reader: any BatterySnapshotReading = IOKitBatteryReader(),
        historyStore: any BatteryHistoryStoring = BatteryHistoryStore(),
        pmsetLogReader: any SystemHistoryReading = PMSetLogReader(),
        lowBatteryNotifier: (any LowBatteryNotifying)? = nil,
        drainSettings: DrainSettings = DrainSettings(),
        startsAutomatically: Bool = true
    ) {
        self.reader = reader
        self.historyStore = historyStore
        self.drainEvents = historyStore.drainEvents
        self.drainSettings = drainSettings
        self.pmsetLogReader = pmsetLogReader
        if let lowBatteryNotifier {
            self.lowBatteryNotifier = lowBatteryNotifier
        } else if startsAutomatically {
            self.lowBatteryNotifier = LowBatteryNotifier()
        } else {
            self.lowBatteryNotifier = NoOpLowBatteryNotifier()
        }
        self.usesSystemScheduling = startsAutomatically

        if startsAutomatically, BattarySettings.notificationsEnabled() || (drainSettings.enabled && drainSettings.alerts) {
            self.lowBatteryNotifier.requestAuthorizationIfNeeded()
        }

        refresh(depth: .summary, reason: .startup)

        guard startsAutomatically else { return }

        startPowerSourceNotifications()
        startWorkspaceNotifications()
        scheduleFallbackTimer()
    }

    deinit {
        fallbackTimer?.invalidate()
        minuteTimer?.invalidate()
        processTask?.cancel()

        if let powerSourceRunLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), powerSourceRunLoopSource, .defaultMode)
        }

        for observer in workspaceObservers {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
        }
    }

    /// Keeps minute samples independent of UI refreshes and cached display values.
    @discardableResult
    func refresh(
        depth requestedDepth: BatteryReadDepth? = nil,
        reason: BatteryRefreshReason = .manual
    ) -> BatterySnapshot {
        guard !isSleeping else { return snapshot }
        var depth = requestedDepth ?? (isPopoverVisible ? .details : .summary)
        var raw = reader.readSnapshot(depth: depth)
        if depth == .summary, drainSettings.enabled, !isMonitoringDrain, raw.canMonitorDrain {
            depth = .details
            raw = reader.readSnapshot(depth: depth)
        }
        updateDrainMonitoring(raw, reason: reason, depth: depth)
        let nextSnapshot = snapshotForPublishing(raw, depth: depth)
        let nextStats = historyStore.record(nextSnapshot)
        let shouldPublishSnapshot = shouldPublish(nextSnapshot, depth: depth)
        let shouldPublishStats = isPopoverVisible || shouldPublishSnapshot

        handleLowBatteryWarning(for: nextSnapshot)

        if shouldPublishSnapshot {
            snapshot = nextSnapshot
            hasPublishedSnapshot = true
        }

        if shouldPublishStats, stats != nextStats {
            stats = nextStats
        }

        updateMinuteTimer()
        return nextSnapshot
    }

    /// Shares the minute timer with the popover while monitoring on battery.
    func setPopoverVisible(_ isVisible: Bool) {
        guard isPopoverVisible != isVisible else { return }

        isPopoverVisible = isVisible

        if isVisible {
            refresh(depth: .details, reason: .popoverOpened)
            importSystemHistoryIfNeeded()
        } else {
            updateMinuteTimer()
        }
    }

    /// Fills gaps in charge history without treating imports as power samples.
    func importSystemHistoryIfNeeded(force: Bool = false) {
        guard !isImportingSystemHistory else { return }

        let now = Date()
        if !force,
           let lastSystemHistoryImportAt,
           now.timeIntervalSince(lastSystemHistoryImportAt) < Self.systemHistoryImportInterval {
            return
        }

        isImportingSystemHistory = true
        let reader = pmsetLogReader
        let cutoff = now.addingTimeInterval(-Self.systemHistoryImportWindow)

        Task { [weak self, reader, cutoff] in
            let history = await Task.detached(priority: .utility) {
                reader.readRecentHistory(since: cutoff)
            }.value

            await MainActor.run {
                guard let self else { return }

                self.lastSystemHistoryImportAt = Date()
                self.isImportingSystemHistory = false
                let nextStats = self.historyStore.importSystemHistory(
                    history,
                    currentSnapshot: self.snapshot
                )

                if self.isPopoverVisible, self.stats != nextStats {
                    self.stats = nextStats
                }

                if self.isPopoverVisible {
                    self.refresh(depth: .details, reason: .historyImported)
                }
            }
        }
    }

    /// Applies low-charge thresholds and shared notification permissions.
    func applyNotificationSettings() {
        let currentThresholds = Set(BattarySettings.notificationThresholds())
        shownLowBatteryThresholds = shownLowBatteryThresholds.intersection(currentThresholds)

        if BattarySettings.notificationsEnabled() || (drainSettings.enabled && drainSettings.alerts) {
            lowBatteryNotifier.requestAuthorizationIfNeeded()
        }

        refresh(depth: .summary, reason: .manual)
    }

    /// Threshold changes start a new interval. Muting banners preserves the current one.
    func applyDrainSettings(_ settings: DrainSettings) {
        let previous = drainSettings
        drainSettings = settings
        if settings.enabled, settings.alerts {
            lowBatteryNotifier.requestAuthorizationIfNeeded()
        }
        if previous.enabled != settings.enabled || previous.watts != settings.watts
            || previous.minutes != settings.minutes {
            stopDrainMonitoring()
            refresh(depth: .details, reason: .manual)
        }
    }

    /// Discards the pre-sleep baseline so sleep time never counts towards a warning.
    func setSleeping(_ sleeping: Bool) {
        isSleeping = sleeping
        recordDisplayState(isOn: !sleeping)
        if sleeping {
            stopDrainMonitoring()
            updateMinuteTimer()
        } else {
            refresh(depth: .summary, reason: .wake)
        }
    }

    /// Cancels pending attribution when the Mac stops running on battery.
    private func stopDrainMonitoring() {
        isMonitoringDrain = false
        detector = DrainDetector()
        hasHighDrain = false
        processTask?.cancel()
        processTask = nil
        lastProcessSample = nil
        topProcesses = []
        processSampleFailed = false
    }

    /// Samples CPU counters only on battery entry and scheduled minute ticks.
    private func updateDrainMonitoring(_ raw: BatterySnapshot, reason: BatteryRefreshReason, depth: BatteryReadDepth) {
        guard drainSettings.enabled, raw.canMonitorDrain else {
            if isMonitoringDrain { stopDrainMonitoring() }
            return
        }
        guard depth == .details, !isMonitoringDrain || reason == .minute else { return }
        if !isMonitoringDrain {
            minuteTimer?.invalidate()
            minuteTimer = nil
        }
        isMonitoringDrain = true
        let event = detector.record(raw, settings: drainSettings)
        if hasHighDrain != detector.reported { hasHighDrain = detector.reported }
        guard usesSystemScheduling else {
            if let event { reportDrain(event) }
            return
        }

        processTask?.cancel()
        let previous = lastProcessSample
        processTask = Task { [weak self] in
            let (current, top) = await Task.detached(priority: .utility) {
                let sample = ProcessSample.capture()
                let usage = previous.flatMap { old in sample?.top(since: old) } ?? []
                return (sample, usage)
            }.value
            guard !Task.isCancelled, let self else { return }
            self.lastProcessSample = current
            self.processSampleFailed = current == nil
            self.topProcesses = top
            if let event { self.reportDrain(event) }
        }
    }

    /// Stores trusted app or service names only. Anonymous processes stay in memory.
    private func reportDrain(_ event: DrainEvent) {
        var event = event
        if let leader = topProcesses.first, leader.isApplication || leader.isSystem {
            event.possibleCause = leader.name
            event.isSystem = leader.isSystem
        }
        historyStore.recordDrainEvent(event)
        drainEvents = historyStore.drainEvents
        if drainSettings.alerts {
            lowBatteryNotifier.showDrainWarning(event)
        }
    }

    /// Responds to IOKit changes without polling while plugged in.
    private func startPowerSourceNotifications() {
        let context = UnsafeMutableRawPointer(Unmanaged.passUnretained(self).toOpaque())
        guard
            let source = IOPSNotificationCreateRunLoopSource({ context in
                guard let context else { return }
                let monitor = Unmanaged<BatteryMonitor>.fromOpaque(context).takeUnretainedValue()

                Task { @MainActor in
                    monitor.refresh(depth: .summary, reason: .powerSourceChange)
                }
            }, context)?.takeRetainedValue()
        else { return }

        CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
        powerSourceRunLoopSource = source
    }

    /// Observes system sleep separately from a sleeping display.
    private func startWorkspaceNotifications() {
        let center = NSWorkspace.shared.notificationCenter

        let wakeObserver = center.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.setSleeping(false)
                self?.importSystemHistoryIfNeeded()
            }
        }

        let sleepObserver = center.addObserver(
            forName: NSWorkspace.willSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.setSleeping(true)
            }
        }

        let screensWakeObserver = center.addObserver(
            forName: NSWorkspace.screensDidWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isScreenAwake = true
                self?.recordDisplayState(isOn: true)
                self?.importSystemHistoryIfNeeded()

                if self?.isPopoverVisible == true {
                    self?.refresh(depth: .details, reason: .wake)
                }
            }
        }

        let screensSleepObserver = center.addObserver(
            forName: NSWorkspace.screensDidSleepNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in
                self?.isScreenAwake = false
                self?.recordDisplayState(isOn: false)
                self?.updateMinuteTimer()
            }
        }

        workspaceObservers = [
            wakeObserver,
            sleepObserver,
            screensWakeObserver,
            screensSleepObserver
        ]
    }

    /// Updates the awake-time estimate independently of CPU sampling.
    private func recordDisplayState(isOn: Bool) {
        let nextStats = historyStore.recordDisplayState(
            DisplayStateEvent(timestamp: Date(), isOn: isOn),
            currentSnapshot: snapshot
        )

        if isPopoverVisible, stats != nextStats {
            stats = nextStats
        }
    }

    /// Refreshes charge data even if power source notifications are missed.
    private func scheduleFallbackTimer() {
        fallbackTimer?.invalidate()
        fallbackTimer = Timer.scheduledTimer(withTimeInterval: Self.fallbackSampleInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in
                self?.refresh(depth: .summary, reason: .fallback)
            }
        }
        fallbackTimer?.tolerance = Self.fallbackSampleInterval * 0.5
    }

    /// Keeps one timer for both the panel and background readings.
    private func updateMinuteTimer() {
        let retrySource = drainSettings.enabled && snapshot.powerSource == .unknown && !snapshot.isCharging
        guard usesSystemScheduling, !isSleeping,
              isMonitoringDrain || retrySource || (isPopoverVisible && isScreenAwake) else {
            minuteTimer?.invalidate()
            minuteTimer = nil
            return
        }
        guard minuteTimer == nil else { return }
        minuteTimer = Timer.scheduledTimer(withTimeInterval: Self.activeSampleInterval, repeats: false) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.minuteTimer != nil else { return }
                self.minuteTimer = nil
                let needsDetails = self.isMonitoringDrain || self.isPopoverVisible
                self.refresh(depth: needsDetails ? .details : .summary, reason: .minute)
            }
        }
        minuteTimer?.tolerance = 3
    }

    /// Reports each crossed charge threshold once until the charge recovers.
    private func handleLowBatteryWarning(for nextSnapshot: BatterySnapshot) {
        guard BattarySettings.notificationsEnabled() else {
            shownLowBatteryThresholds.removeAll()
            return
        }

        guard nextSnapshot.isOnBattery, let percent = nextSnapshot.stateOfChargePercent else {
            shownLowBatteryThresholds.removeAll()
            return
        }

        let thresholds = BattarySettings.notificationThresholds()
        let reachedThresholds = Set(thresholds.filter { percent <= $0 })
        shownLowBatteryThresholds = shownLowBatteryThresholds
            .intersection(Set(thresholds))
            .filter { percent <= $0 }

        guard !reachedThresholds.isEmpty else {
            return
        }

        let pendingThresholds = reachedThresholds.subtracting(shownLowBatteryThresholds)
        guard !pendingThresholds.isEmpty else { return }

        lowBatteryNotifier.showLowBatteryWarning(percent: percent)
        shownLowBatteryThresholds.formUnion(reachedThresholds)
    }

    /// Avoids unnecessary menu updates for equivalent background readings.
    private func shouldPublish(_ nextSnapshot: BatterySnapshot, depth: BatteryReadDepth) -> Bool {
        guard hasPublishedSnapshot else { return true }
        if isPopoverVisible || depth == .details { return true }
        return !snapshot.isBackgroundEquivalent(to: nextSnapshot)
    }

    /// Retains static details between reads, never substituting old watts for a missing reading.
    private func snapshotForPublishing(
        _ nextSnapshot: BatterySnapshot,
        depth: BatteryReadDepth
    ) -> BatterySnapshot {
        guard hasPublishedSnapshot else { return nextSnapshot }

        var merged = nextSnapshot
        let previous = snapshot

        switch depth {
        case .summary:
            merged.cycleCount = previous.cycleCount
            if nextSnapshot.powerSource == previous.powerSource, nextSnapshot.isCharging == previous.isCharging {
                merged.chargingPowerW = previous.chargingPowerW
                merged.currentPowerW = previous.currentPowerW
            }
            merged.healthDetails = previous.healthDetails
        case .details:
            merged.cycleCount = nextSnapshot.cycleCount ?? previous.cycleCount
            merged.healthDetails = nextSnapshot.healthDetails.fillingMissingValues(
                from: previous.healthDetails
            )

            if nextSnapshot.powerSource == previous.powerSource,
               nextSnapshot.isCharging == previous.isCharging {
                merged.chargingPowerW = nextSnapshot.chargingPowerW ?? previous.chargingPowerW
            }
        }

        return merged
    }
}

private extension BatterySnapshot {
    /// Compares the state relevant to the menu bar and power transitions.
    func isBackgroundEquivalent(to other: BatterySnapshot) -> Bool {
        powerSource == other.powerSource
            && isCharging == other.isCharging
            && isFastCharging == other.isFastCharging
            && isFull == other.isFull
            && stateOfChargePercent == other.stateOfChargePercent
            && isExternalPowerConnected == other.isExternalPowerConnected
    }
}

/// Suppresses system alerts for manual and regression runs.
@MainActor
private final class NoOpLowBatteryNotifier: LowBatteryNotifying {
    /// Skips authorization.
    func requestAuthorizationIfNeeded() {}
    /// Skips a low-charge alert.
    func showLowBatteryWarning(percent: Int) {}
    /// Skips a high-drain alert.
    func showDrainWarning(_ event: DrainEvent) {}
}
