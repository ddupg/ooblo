import Foundation
import Observation
import OobloCore
import UserNotifications

@Observable @MainActor
final class SystemNotifications {
    private static let enabledKey = "SystemNotificationsEnabled"
    private let preferences: UserDefaults
    var isEnabled: Bool {
        didSet { preferences.set(isEnabled, forKey: Self.enabledKey) }
    }

    init(preferences: UserDefaults = .standard) {
        self.preferences = preferences
        isEnabled = preferences.bool(forKey: Self.enabledKey)
    }

    func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
    }

    func deliver(for account: NotificationAccount, activity: [InboxNotification]) async {
        guard !Task.isCancelled, isEnabled, let newest = activity.first else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard !Task.isCancelled, isEnabled,
            settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = activity.count == 1 ? newest.title : "\(activity.count) new notifications"
        content.subtitle = account.name
        if activity.count > 1 { content.body = newest.title }
        content.sound = .default
        content.threadIdentifier = "\(account.id.providerID.rawValue):\(account.id.stableID)"
        let id = UUID().uuidString
        try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        if Task.isCancelled || !isEnabled {
            center.removePendingNotificationRequests(withIdentifiers: [id])
            center.removeDeliveredNotifications(withIdentifiers: [id])
        }
    }
}
