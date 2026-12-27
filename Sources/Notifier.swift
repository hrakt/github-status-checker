import AppKit
import UserNotifications

final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    func start() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        center.requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }

    func post(_ change: Change, repo: String, detail: String?) {
        let content = UNMutableNotificationContent()
        content.title = change.title
        content.subtitle = change.body
        content.body = detail ?? repo
        content.sound = .default
        content.threadIdentifier = repo
        content.userInfo = ["url": change.url.absoluteString]
        UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: change.id, content: content, trigger: nil))
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        guard let url = webURL(response.notification.request.content.userInfo["url"] as? String) else { return }
        await MainActor.run { _ = NSWorkspace.shared.open(url) }
    }
}
