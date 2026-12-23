import Foundation
@preconcurrency import UserNotifications

@MainActor
protocol LowBatteryNotifying: AnyObject {
    /// Requests macOS notification access.
    func requestAuthorizationIfNeeded()
    /// Reports a crossed charge threshold.
    func showLowBatteryWarning(percent: Int)
    /// Reports a sustained high-drain interval.
    func showDrainWarning(_ event: DrainEvent)
}

/// Delivers charge and drain alerts through the same local notification center.
@MainActor
final class LowBatteryNotifier: NSObject, LowBatteryNotifying {
    private let notificationCenter: UNUserNotificationCenter
    private var hasRequestedAuthorization = false

    /// Receives foreground banners for this application.
    init(notificationCenter: UNUserNotificationCenter = .current()) {
        self.notificationCenter = notificationCenter
        super.init()
        notificationCenter.delegate = self
    }

    /// Asks for permission at most once per launch.
    func requestAuthorizationIfNeeded() {
        guard !hasRequestedAuthorization else { return }

        hasRequestedAuthorization = true
        notificationCenter.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    /// Notifies the user when the charge crosses a configured threshold.
    func showLowBatteryWarning(percent: Int) {
        let language = BattarySettings.language()
        let content = UNMutableNotificationContent()
        content.title = language == .russian ? "Осталось \(percent)%" : "\(percent)% Remaining"
        content.body = language == .russian ? "Подключите зарядку в ближайшее время." : "Connect your charger soon."
        deliver(content, id: AppMetadata.lowBatteryNotificationIdentifier(percent: percent))
    }

    /// Presents CPU attribution as a possibility, without claiming per-app power measurements.
    func showDrainWarning(_ event: DrainEvent) {
        let russian = BattarySettings.language() == .russian
        let content = UNMutableNotificationContent()
        content.title = russian ? "⚡ Повышенный расход батареи" : "⚡ High battery drain"
        let watts = String(format: "%.1f", event.averageWatts)
        content.body = russian
            ? "\(watts.replacingOccurrences(of: ".", with: ",")) Вт в течение \(event.minutes) мин"
            : "\(watts) W for \(event.minutes) min"
        if let name = event.possibleCause {
            let label = event.isSystem
                ? (russian ? "Активная служба" : "Active service")
                : (russian ? "Возможная причина" : "Possible cause")
            content.body += "\n\(label) — \(name)"
        }
        deliver(content, id: "\(AppMetadata.bundleIdentifier).highDrain")
    }

    /// Matches older alerts for this threshold or drain event, including legacy IDs.
    static func previousAlerts(for id: String, in identifiers: [String]) -> [String] {
        identifiers.filter { $0 == id || $0.hasPrefix(id + ".") }
    }

    /// Sends a new banner request before retiring the previous alert of the same kind.
    private func deliver(_ content: UNMutableNotificationContent, id: String) {
        if BattarySettings.notificationSoundEnabled() {
            content.sound = .default
        }
        // Reusing a delivered ID can silently update Notification Center history.
        let request = UNNotificationRequest(identifier: "\(id).\(UUID().uuidString)", content: content, trigger: nil)
        Task { [notificationCenter] in
            do {
                let settings = await notificationCenter.notificationSettings()
                switch settings.authorizationStatus {
                case .authorized, .provisional:
                    break
                case .notDetermined:
                    guard try await notificationCenter.requestAuthorization(options: [.alert, .sound]) else { return }
                default:
                    return
                }

                let delivered = await notificationCenter.deliveredNotifications()
                let previous = Self.previousAlerts(for: id, in: delivered.map(\.request.identifier))
                try await notificationCenter.add(request)
                if !previous.isEmpty {
                    notificationCenter.removeDeliveredNotifications(withIdentifiers: previous)
                }
            } catch {
                NSLog("Battery notification failed: %@", error.localizedDescription)
            }
        }
    }
}

extension LowBatteryNotifier: UNUserNotificationCenterDelegate {
    /// Allows the banner while the popover has focus.
    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .sound])
    }
}
