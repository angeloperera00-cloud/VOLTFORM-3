import Combine
import Foundation
import UserNotifications

/// Receives notification taps (and foreground deliveries) and turns the
/// notification's deep link into a tab for MainTabView to open.
final class NotificationRouter: NSObject, ObservableObject, UNUserNotificationCenterDelegate {
    static let shared = NotificationRouter()

    @Published var destination: VoltTab?

    func activate() {
        let center = UNUserNotificationCenter.current()
        center.delegate = self
        let categories = PlannedNotificationKind.allIdentifiers.map {
            UNNotificationCategory(identifier: $0, actions: [], intentIdentifiers: [], options: [])
        }
        center.setNotificationCategories(Set(categories))
    }

    static func tab(for deeplink: String?) -> VoltTab? {
        switch deeplink {
        case "voltform://recovery": return .recovery
        case "voltform://twin": return .body
        case "voltform://workout": return .workout
        default: return nil
        }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let link = response.notification.request.content.userInfo["deeplink"] as? String
        DispatchQueue.main.async { self.destination = Self.tab(for: link) }
        completionHandler()
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .list, .sound])
    }
}

extension PlannedNotificationKind {
    static var allIdentifiers: [String] {
        [PlannedNotificationKind.ready, .inactive, .insufficientData].map { "voltform.recovery.\($0.rawValue)" }
    }
}
