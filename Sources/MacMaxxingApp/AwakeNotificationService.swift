import Foundation
@preconcurrency import UserNotifications

final class AwakeNotificationService {
    func send(title: String, body: String, identifier: String = UUID().uuidString) {
        let center = UNUserNotificationCenter.current()
        center.getNotificationSettings { settings in
            switch settings.authorizationStatus {
            case .authorized, .provisional:
                Self.deliver(center: center, title: title, body: body, identifier: identifier)
            case .notDetermined:
                center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    guard granted else { return }
                    Self.deliver(center: center, title: title, body: body, identifier: identifier)
                }
            default:
                break
            }
        }
    }

    private static func deliver(
        center: UNUserNotificationCenter,
        title: String,
        body: String,
        identifier: String
    ) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        center.add(UNNotificationRequest(identifier: identifier, content: content, trigger: nil))
    }
}
