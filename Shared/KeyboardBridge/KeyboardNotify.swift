#if os(iOS)
import Foundation
import UserNotifications

/// Local notifications are the only way a keyboard extension can bring the app
/// forward without the user hunting for it in the app switcher: iOS refuses both
/// the microphone and `openURL` for keyboards, but a notification banner tapped
/// by the user launches Aurink in the foreground, where the mic is allowed.
///
/// Permission belongs to the containing app (an extension cannot ask), so the
/// settings screen owns the request and the keyboard only schedules when the
/// answer is already yes.
enum KeyboardNotify {
    static var isAllowed: Bool {
        get async {
            let settings = await UNUserNotificationCenter.current().notificationSettings()
            return settings.authorizationStatus == .authorized
                || settings.authorizationStatus == .provisional
        }
    }

    static func ask() async -> Bool {
        (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
    }
}
#endif
