import GawportCore
import UserNotifications

/// Repeats the guest's notifications on the Mac.
@MainActor
final class NotificationRelay: NSObject {
    /// Someone clicked a notification of this instance and app.
    var onOpen: ((_ instance: String, _ package: String) -> Void)?
    /// What each instance showed last time, by key.
    private var shown: [String: [String: GuestNotification]] = [:]
    private lazy var center: UNUserNotificationCenter = {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        return center
    }()

    /// Asks macOS, which passes the question on once. Throws a `NotificationRefusal`.
    func allow() async throws {
        if (try? await center.requestAuthorization(options: [.alert, .sound])) == true { return }
        let status = await center.notificationSettings().authorizationStatus
        throw NotificationRefusal(isUndecided: status == .notDetermined)
    }

    /// Passes on what is new since the last call. The first call only learns
    /// what is there, so switching this on does not repeat old notifications.
    func update(_ instance: Instance, _ now: [GuestNotification]) {
        let before = shown[instance.id], current = Dictionary(now.map { ($0.key, $0) }) { $1 }
        shown[instance.id] = current
        guard let before else { return }
        for notification in now where before[notification.key] != notification {
            let content = UNMutableNotificationContent()
            content.title = notification.title
            content.subtitle = instance.name
            content.body = notification.text
            content.userInfo = ["instance": instance.id, "package": notification.package]
            center.add(UNNotificationRequest(identifier: id(instance, notification), content: content, trigger: nil))
        }
        // Dismissed in the guest: gone here too.
        center.removeDeliveredNotifications(withIdentifiers: before.values.filter { current[$0.key] == nil }.map { id(instance, $0) })
    }

    func forget(_ instance: Instance) { shown[instance.id] = nil }

    private func id(_ instance: Instance, _ notification: GuestNotification) -> String { instance.id + notification.key }
}

extension NotificationRelay: UNUserNotificationCenterDelegate {
    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async
        -> UNNotificationPresentationOptions { [.banner, .sound] }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let info = response.notification.request.content.userInfo
        guard let instance = info["instance"] as? String, let package = info["package"] as? String else { return }
        await MainActor.run { onOpen?(instance, package) }
    }
}
