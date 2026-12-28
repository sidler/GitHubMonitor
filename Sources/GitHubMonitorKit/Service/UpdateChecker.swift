import Foundation

/// Asks GitHub once a day whether there is a newer release of this app.
///
/// It only finds out; installing stays with Homebrew or whoever fetched the
/// zip. Without the account's token: releases are public, and the question
/// is the app's own rather than the reader's.
@MainActor
final class UpdateChecker {
    static let interval: TimeInterval = 24 * 60 * 60

    /// How often to look whether a day has passed. Also how long until a
    /// check that got no answer is tried again.
    static let pause: Duration = .seconds(60 * 60)

    private static let latest =
        URL(string: "https://api.github.com/repos/sidler/GitHubMonitor/releases/latest")!

    private struct Release: Decodable {
        let tag_name: String
    }

    private let settings: Settings
    private let client: GitHubClient
    private var timer: Task<Void, Never>?

    init(settings: Settings, client: GitHubClient) {
        self.settings = settings
        self.client = client
    }

    func start() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                await self?.checkIfDue()
                try? await Task.sleep(for: Self.pause)
            }
        }
    }

    func stop() {
        timer?.cancel()
        timer = nil
    }

    /// Says nothing when it fails. Nobody asked for this request, so
    /// nobody is waiting for it, and the Requests tab has what went wrong.
    func checkIfDue(now: Date = .now) async {
        guard
            settings.checksForUpdates,
            Self.isDue(last: settings.lastUpdateCheck, now: now),
            let (data, _) = try? await client.get(Self.latest)
        else { return }

        settings.lastUpdateCheck = now
        if let release = try? JSONDecoder().decode(Release.self, from: data),
            let version = AppVersion.version(fromTag: release.tag_name) {
            settings.latestVersion = version
        }
    }

    /// A last check in the future is a clock that was put back, and must
    /// not keep the next one away until it is reached again.
    static func isDue(last: Date?, now: Date) -> Bool {
        guard let last, last <= now else { return true }
        return now.timeIntervalSince(last) >= interval
    }
}
