import AppKit
import Foundation
import UserNotifications

/// Says what somebody would want to hear about without looking.
///
/// Two kinds of thing: what they started and walked away from -- a full
/// review takes minutes -- and what happened in the lists they asked to
/// hear about. Everything else is in the menu bar, where it already is.
enum Notifier {
    /// Whether this process is an app that can post at all.
    ///
    /// The notification centre of a process with no bundle -- a test run,
    /// `swift run` -- does not return nil, it traps. So the question is
    /// asked of the bundle before the centre is touched.
    private static var canPost: Bool {
        Bundle.main.bundleIdentifier != nil && Bundle.main.bundleURL.pathExtension == "app"
    }

    static func say(_ title: String, about item: PullRequestItem, saying body: String) {
        post([News(
            id: "full-review.\(item.id)", title: title,
            subtitle: "\(item.repository) #\(item.number) \u{2014} \(item.title)",
            body: body, target: .review(item.id)
        )])
    }

    static func post(_ news: [News]) {
        guard canPost, !news.isEmpty else { return }
        // Asked here, the first time there is something to say, rather
        // than at launch: a permission prompt for a feature somebody has
        // not used yet is a prompt they decline.
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound]
        ) { granted, _ in
            guard granted else { return }
            for item in news {
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.subtitle = item.subtitle
                content.body = item.body
                content.sound = .default
                content.userInfo = item.target.stored
                UNUserNotificationCenter.current().add(
                    UNNotificationRequest(identifier: item.id, content: content, trigger: nil)
                )
            }
        }
    }

    /// Asks macOS for leave to post, at the moment somebody switches a list
    /// on, and says whether it was given. A switch that is on while macOS
    /// keeps everything back would look like a switch that does not work.
    static func requestPermission(_ answer: @escaping @MainActor @Sendable (Bool) -> Void) {
        guard canPost else { return }
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound]
        ) { granted, _ in
            DispatchQueue.main.async { MainActor.assumeIsolated { answer(granted) } }
        }
    }

    @MainActor
    static func openSystemSettings() {
        guard let url = URL(
            string: "x-apple.systempreferences:com.apple.Notifications-Settings.extension"
        ) else { return }
        NSWorkspace.shared.open(url)
    }

    /// Hands every click to `responder`, for as long as the app runs.
    static func deliver(to responder: NotificationResponder) {
        guard canPost else { return }
        UNUserNotificationCenter.current().delegate = responder
    }
}

/// Takes the click on a notification back into the app.
final class NotificationResponder: NSObject, UNUserNotificationCenterDelegate, Sendable {
    private let open: @MainActor @Sendable (NewsTarget) -> Void

    init(open: @escaping @MainActor @Sendable (NewsTarget) -> Void) {
        self.open = open
    }

    /// Shown while the app is in front as well: the window may be on a list
    /// that has nothing to do with it.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter, willPresent notification: UNNotification,
        withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void
    ) {
        completionHandler([.banner, .list, .sound])
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
        withCompletionHandler completionHandler: @escaping () -> Void
    ) {
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier,
            let target = NewsTarget(stored: response.notification.request.content.userInfo) {
            DispatchQueue.main.async { [open] in
                MainActor.assumeIsolated { open(target) }
            }
        }
        completionHandler()
    }
}
