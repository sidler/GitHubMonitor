import Foundation
import Observation

/// Asks GitHub once a day, or when told to, whether there is a newer release of this app.
///
/// It only finds out; installing stays with Homebrew or whoever fetched the
/// zip. Without the account's token: releases are public, and the question
/// is the app's own rather than the reader's.
@MainActor
@Observable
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

    /// What came of a check somebody asked for.
    enum Answer: Equatable {
        case upToDate
        case newer(String)
        case failed(String)
    }

    private(set) var isChecking = false
    /// Kept until the next check of either kind: "up to date" said this
    /// morning must not stand beside a release found this afternoon.
    private(set) var answer: Answer?

    private let settings: Settings
    private let client: GitHubClient
    private let running: String?
    private var timer: Task<Void, Never>?

    init(settings: Settings, client: GitHubClient, running: String? = AppVersion.running) {
        self.running = running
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
            !isChecking,
            settings.checksForUpdates,
            Self.isDue(last: settings.lastUpdateCheck, now: now),
            (try? await ask(now: now)) != nil
        else { return }
        answer = nil
    }

    /// The button: whatever the time and the switch say, and with an answer
    /// either way. A version skipped earlier is offered again, since asking
    /// by hand is wanting to know.
    func checkNow(now: Date = .now) async {
        guard !isChecking else { return }
        answer = nil
        do {
            let version = try await ask(now: now)
            settings.skippedVersion = nil
            let isNewer = running.map { AppVersion.isNewer(version, than: $0) } ?? false
            answer = isNewer ? .newer(version) : .upToDate
        } catch {
            answer = .failed(error.localizedDescription)
        }
    }

    private func ask(now: Date) async throws -> String {
        isChecking = true
        defer { isChecking = false }

        let (data, _) = try await client.get(Self.latest)
        settings.lastUpdateCheck = now
        guard
            let release = try? JSONDecoder().decode(Release.self, from: data),
            let version = AppVersion.version(fromTag: release.tag_name)
        else { throw GitHubError.decoding("the latest release names no version") }
        settings.latestVersion = version
        return version
    }

    /// A last check in the future is a clock that was put back, and must
    /// not keep the next one away until it is reached again.
    static func isDue(last: Date?, now: Date) -> Bool {
        guard let last, last <= now else { return true }
        return now.timeIntervalSince(last) >= interval
    }
}
