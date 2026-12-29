import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Which version is newer")
struct AppVersionTests {
    @Test("Compared by number, not as text")
    func newer() {
        #expect(AppVersion.isNewer("2.10.0", than: "2.9.1"))
        #expect(AppVersion.isNewer("3.0", than: "2.20.1"))
        #expect(!AppVersion.isNewer("2.9.1", than: "2.10.0"))
        #expect(!AppVersion.isNewer("2.20.1", than: "2.20.1"))
        #expect(!AppVersion.isNewer("2.20", than: "2.20.0"))
    }

    @Test("A tag that is not a version is none")
    func tags() {
        #expect(AppVersion.version(fromTag: "v2.21.0") == "2.21.0")
        #expect(AppVersion.version(fromTag: "2.21.0") == "2.21.0")
        #expect(AppVersion.version(fromTag: "nightly") == nil)
        #expect(AppVersion.version(fromTag: "v2.21.0/../../x") == nil)
        #expect(AppVersion.version(fromTag: "v2..1") == nil)
        #expect(AppVersion.version(fromTag: "") == nil)
    }
}

@MainActor
@Suite("Looking for an update")
struct UpdateCheckTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func checker(_ settings: Settings, _ stub: StubGitHub.Stub) -> UpdateChecker {
        UpdateChecker(
            settings: settings,
            client: GitHubClient(token: nil, session: stub.session, retryDelays: []),
            running: "2.20.1"
        )
    }

    private func release(_ tag: String) -> StubGitHub.Answer {
        .init(body: Data(#"{"tag_name":"\#(tag)"}"#.utf8))
    }

    @Test("It asks without a token, and at most once a day")
    func daily() async {
        let settings = Settings(store: TestDefaults.make())
        let stub = StubGitHub.answering([release("v2.21.0"), release("v2.22.0")])
        let checker = checker(settings, stub)

        await checker.checkIfDue(now: now)
        #expect(settings.latestVersion == "2.21.0")
        #expect(stub.sent.count == 1)
        #expect(stub.sent.first?.value(forHTTPHeaderField: "Authorization") == nil)

        await checker.checkIfDue(now: now.addingTimeInterval(23 * 3600))
        #expect(stub.sent.count == 1)

        await checker.checkIfDue(now: now.addingTimeInterval(24 * 3600))
        #expect(stub.sent.count == 2)
        #expect(settings.latestVersion == "2.22.0")
    }

    @Test("Switched off, nothing is sent")
    func off() async {
        let settings = Settings(store: TestDefaults.make())
        settings.checksForUpdates = false
        let stub = StubGitHub.answering([release("v2.21.0")])

        await checker(settings, stub).checkIfDue(now: now)
        #expect(stub.sent.isEmpty)
    }

    @Test("No answer leaves what was known, and the next look tries again")
    func failure() async {
        let settings = Settings(store: TestDefaults.make())
        settings.latestVersion = "2.21.0"
        let stub = StubGitHub.answering([500])

        await checker(settings, stub).checkIfDue(now: now)
        #expect(settings.latestVersion == "2.21.0")
        #expect(settings.lastUpdateCheck == nil)
    }

    @Test("Asked by hand, it asks whatever the time and the switch say")
    func byHand() async {
        let settings = Settings(store: TestDefaults.make())
        settings.lastUpdateCheck = now
        settings.checksForUpdates = false
        settings.skippedVersion = "2.21.0"
        let stub = StubGitHub.answering([release("v2.21.0"), release("v2.20.1")])
        let checker = checker(settings, stub)

        await checker.checkNow(now: now)
        #expect(checker.answer == .newer("2.21.0"))
        #expect(settings.latestVersion == "2.21.0")
        #expect(settings.skippedVersion == nil)

        await checker.checkNow(now: now)
        #expect(checker.answer == .upToDate)
        #expect(stub.sent.count == 2)
        #expect(!checker.isChecking)
    }

    @Test("Asked by hand, a failure is said, and the next daily check clears it")
    func byHandFailing() async {
        let settings = Settings(store: TestDefaults.make())
        settings.skippedVersion = "2.21.0"
        let stub = StubGitHub.answering([
            .init(status: 500), release("nightly"), release("v2.21.0"),
        ])
        let checker = checker(settings, stub)

        for _ in 0..<2 {
            await checker.checkNow(now: now)
            guard case .failed(let why) = checker.answer else {
                Issue.record("expected a failure")
                return
            }
            #expect(!why.isEmpty)
        }
        #expect(settings.skippedVersion == "2.21.0")

        await checker.checkIfDue(now: now.addingTimeInterval(24 * 3600))
        #expect(checker.answer == nil)
    }

    @Test("A clock put back does not hold the next check off")
    func clock() {
        #expect(UpdateChecker.isDue(last: now.addingTimeInterval(3600), now: now))
    }

    @Test("Only a newer version is pointed at, and not one that was skipped")
    func offered() {
        let settings = Settings(store: TestDefaults.make())
        #expect(settings.availableUpdate(running: "2.20.1") == nil)

        settings.latestVersion = "2.21.0"
        #expect(settings.availableUpdate(running: "2.20.1") == "2.21.0")
        #expect(settings.availableUpdate(running: "2.21.0") == nil)
        #expect(settings.availableUpdate(running: nil) == nil)

        settings.skippedVersion = "2.21.0"
        #expect(settings.availableUpdate(running: "2.20.1") == nil)
        settings.latestVersion = "2.22.0"
        #expect(settings.availableUpdate(running: "2.20.1") == "2.22.0")

        settings.checksForUpdates = false
        #expect(settings.availableUpdate(running: "2.20.1") == nil)
    }

    @Test("All of it survives a restart")
    func stored() {
        let store = TestDefaults.make()
        #expect(Settings(store: store).checksForUpdates)

        let settings = Settings(store: store)
        settings.checksForUpdates = false
        settings.latestVersion = "2.21.0"
        settings.skippedVersion = "2.21.0"
        settings.lastUpdateCheck = now

        let again = Settings(store: store)
        #expect(!again.checksForUpdates)
        #expect(again.latestVersion == "2.21.0")
        #expect(again.skippedVersion == "2.21.0")
        #expect(again.lastUpdateCheck == now)
    }
}
