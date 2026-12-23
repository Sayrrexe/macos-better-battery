
/// The menu button test never opens the popover.
struct BatteryPopoverView: View {
    let monitor: BatteryMonitor
    var body: some View { EmptyView() }
}

/// Supplies minute samples without reading the Mac's battery.
private final class MenuReader: BatterySnapshotReading {
    var sample = BatterySnapshot(powerSource: .battery, stateOfChargePercent: 30,
                                 currentPowerW: 15, isExternalPowerConnected: false)

    /// Returns a controlled discharge reading.
    func readSnapshot(depth: BatteryReadDepth) -> BatterySnapshot { sample }
}

@main
struct StatusBarRegression {
    /// Exercises the real status button without sending notifications or using app history.
    @MainActor static func main() {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.accessory)
        BattarySettings.registerDefaults()
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: file) }
        let reader = MenuReader()
        let monitor = BatteryMonitor(reader: reader, historyStore: BatteryHistoryStore(fileURL: file),
                                     startsAutomatically: false)
        let controller = StatusBarController(monitor: monitor)
        monitor.setSleeping(true)
        monitor.setSleeping(false)
        controller.checkUpdates(reader)
        print("Status image reuse, appearance and high-drain indicator passed")
    }
}

extension StatusBarController {
    /// Repeats the callback that previously forced a new image on every redraw.
    fileprivate func checkUpdates(_ reader: MenuReader) {
        let button = statusItem.button!
        button.appearance = NSAppearance(named: .aqua)
        refreshStatusImage()
        let light = button.image!
        for _ in 0..<100 { refreshStatusImage() }
        precondition(button.image === light)
        button.appearance = NSAppearance(named: .darkAqua)
        refreshStatusImage()
        let dark = button.image!
        precondition(dark !== light)
        for _ in 0..<3 {
            reader.sample.timestamp.addTimeInterval(60)
            monitor.refresh(depth: .details, reason: .minute)
        }
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        let warning = button.image!
        precondition(monitor.hasHighDrain && warning !== dark)
        reader.sample.currentPowerW = 10
        reader.sample.timestamp.addTimeInterval(60)
        monitor.refresh(depth: .details, reason: .minute)
        RunLoop.main.run(until: Date().addingTimeInterval(0.1))
        precondition(!monitor.hasHighDrain && button.image !== warning)
    }
}
