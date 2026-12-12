import Foundation
import UserNotifications

/// Says that something which took minutes has finished.
///
/// Only for what somebody started and then walked away from -- a full
/// review is the first such thing in this app. Everything else it has to
/// say is in the menu bar, where it already is.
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
        guard canPost else { return }
        let subtitle = "\(item.repository) #\(item.number) \u{2014} \(item.title)"
        let identifier = "full-review-\(item.id)"
        // Asked here, the first time there is something to say, rather
        // than at launch: a permission prompt for a feature somebody has
        // not used yet is a prompt they decline.
        UNUserNotificationCenter.current().requestAuthorization(
            options: [.alert, .sound]
        ) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.subtitle = subtitle
            content.body = body
            content.sound = .default
            UNUserNotificationCenter.current().add(
                UNNotificationRequest(identifier: identifier, content: content, trigger: nil)
            )
        }
    }
}
