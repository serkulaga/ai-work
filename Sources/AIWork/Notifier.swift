import AppKit
import UserNotifications

/// Notifications and their buttons.
@MainActor
final class Notifier: NSObject, UNUserNotificationCenterDelegate {
    enum Kind: String, CaseIterable {
        case info, session, stuck, sleep

        var buttons: [Button] {
            switch self {
            case .info: return []
            case .session: return [.open]
            case .stuck: return [.keepWaiting, .open]
            case .sleep: return [.sleepNow, .stayAwake]
            }
        }
    }

    enum Button: String {
        case open = "Open"
        case keepWaiting = "Keep waiting"
        case sleepNow = "Sleep now"
        case stayAwake = "Stay awake"
    }

    /// The button and the session it is about. A click on the notification itself counts as `open`.
    var onButton: ((Button, String?) -> Void)?

    /// Only an app bundle can post notifications, so there are none with `swift run`.
    private let center: UNUserNotificationCenter? = Bundle.main.bundlePath.hasSuffix(".app") ? .current() : nil

    func start() {
        center?.delegate = self
        center?.setNotificationCategories(Set(Kind.allCases.map { kind in
            let actions = kind.buttons.map { UNNotificationAction(identifier: $0.rawValue, title: $0.rawValue, options: $0 == .open ? .foreground : []) }
            return UNNotificationCategory(identifier: kind.rawValue, actions: actions, intentIdentifiers: [])
        }))
        // Does nothing if the user already answered. The question disappears after a few seconds, so it comes back at the next start.
        Task { await ask() }
    }

    /// The user said no in macOS, or missed the question. `nil` if this copy of the app can't post any.
    func areOff() async -> Bool? {
        guard let center else { return nil }
        return await center.notificationSettings().authorizationStatus != .authorized
    }

    func turnOn() async {
        guard let center else { return }
        if await center.notificationSettings().authorizationStatus == .notDetermined {
            await ask()
        } else if let settings = URL(string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension?id=\(Bundle.main.bundleIdentifier ?? "")") {
            // macOS asks only once. After that only its own settings can change it.
            NSWorkspace.shared.open(settings)
        }
    }

    private func ask() async {
        do {
            _ = try await center?.requestAuthorization(options: [.alert, .sound])
        } catch {
            NSLog("AI Work: notifications: %@", error.localizedDescription)
        }
    }

    /// - Parameter about: what the notification is about. A newer one about the same thing replaces it.
    func post(_ kind: Kind, title: String, body: String, sessionID: String? = nil, about: String? = nil) {
        if TestMode.record("notify \(title): \(body)") { return }
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        content.categoryIdentifier = kind.rawValue
        if let sessionID { content.userInfo = ["session": sessionID] }
        center?.add(UNNotificationRequest(identifier: "\(kind.rawValue) \(sessionID ?? about ?? title)", content: content, trigger: nil))
    }

    func removeSleepWarning(title: String) {
        if TestMode.record("remove notification \(title)") { return }
        center?.removeDeliveredNotifications(withIdentifiers: ["\(Kind.sleep.rawValue) \(title)"])
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        [.banner, .sound]
    }

    nonisolated func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let sessionID = response.notification.request.content.userInfo["session"] as? String
        let isClick = response.actionIdentifier == UNNotificationDefaultActionIdentifier
        guard let button = isClick ? (sessionID == nil ? nil : .open) : Button(rawValue: response.actionIdentifier) else { return }
        await MainActor.run { onButton?(button, sessionID) }
    }
}
