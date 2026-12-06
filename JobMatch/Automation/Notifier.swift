import Foundation
import UserNotifications

/// 알림 보내기. 테스트에서는 가짜로 바꿔 끼운다.
nonisolated protocol RecommendationNotifier: Sendable {
    func requestAuthorization() async -> Bool
    func post(title: String, body: String) async
}

nonisolated struct SystemNotifier: RecommendationNotifier {
    func requestAuthorization() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }

    func post(title: String, body: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        let request = UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil)
        try? await UNUserNotificationCenter.current().add(request)
    }
}

/// 앱이 앞에 떠 있을 때도 알림 배너를 보여준다 (기본값은 숨김).
final class ForegroundNotificationPresenter: NSObject, UNUserNotificationCenterDelegate {
    static let shared = ForegroundNotificationPresenter()

    nonisolated func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }
}
