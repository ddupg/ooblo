import OobloCore
import UserNotifications

@MainActor
final class SystemNotifications {
    var isEnabled = false

    func requestPermission() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) == true
    }

    func deliver(for account: NotificationAccount, activity: [InboxNotification]) async {
        guard isEnabled, let newest = activity.first else { return }
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        guard isEnabled, settings.authorizationStatus == .authorized || settings.authorizationStatus == .provisional
        else {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = activity.count == 1 ? newest.title : "\(activity.count) new notifications"
        content.subtitle = account.name
        if activity.count > 1 { content.body = newest.title }
        content.sound = .default
        content.threadIdentifier = "\(account.id.providerID.rawValue):\(account.id.stableID)"
        try? await center.add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }
}
