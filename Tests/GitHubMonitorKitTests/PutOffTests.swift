import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Putting pull requests off")
@MainActor
struct PutOffTests {
    private func pull(_ number: Int = 1, commit: String? = "abc") -> PullRequestItem {
        PullRequestItem(
            id: "PR_\(number)", number: number, title: "t", repository: "octo/server",
            author: "ada", authorAvatarURL: nil,
            url: URL(string: "https://github.com/octo/server/pull/\(number)")!, isDraft: false,
            state: .open, updatedAt: .now, reviewDecision: .none, checks: .none,
            headCommit: commit
        )
    }

    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }

    private func date(_ day: Int, _ hour: Int) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 7, day: day, hour: hour))!
    }

    @Test("It comes back with the working day")
    func morning() throws {
        // The 23rd of July 2026 is a Thursday.
        let evening = date(23, 22)
        let tomorrow = try #require(
            PutOff.Choice.tomorrow.putOff(pull(), at: evening, calendar: calendar)
        )
        #expect(tomorrow.until == date(24, 9))
        #expect(tomorrow.hides(pull(), at: date(24, 8)))
        #expect(!tomorrow.hides(pull(), at: date(24, 9)))

        let week = PutOff.Choice.nextWeek.putOff(pull(), at: evening, calendar: calendar)
        #expect(week?.until == date(27, 9))
        // On a Monday morning next week is not later the same day.
        let monday = PutOff.Choice.nextWeek.putOff(pull(), at: date(27, 10), calendar: calendar)
        #expect(monday?.until == calendar.date(byAdding: .day, value: 7, to: date(27, 9)))
    }

    @Test("Or with the next push")
    func push() throws {
        let putOff = try #require(PutOff.Choice.nextPush.putOff(pull()))
        #expect(putOff.hides(pull()))
        #expect(!putOff.hides(pull(commit: "def")))
        #expect(PutOff.Choice.nextPush.putOff(pull(commit: nil)) == nil)
    }

    @Test("It leaves the list and its count, and the list knows what it is short of")
    func hidden() {
        let state = AppState(settings: Settings(store: TestDefaults.make()))
        let list = SavedList(
            id: "mine", title: "Mine", query: "is:open", content: .pullRequests
        )
        state.listPullRequests = ["mine": [pull(1), pull(2)]]
        state.settings.putOff = ["PR_1": PutOff(since: .now, commit: "abc")]

        #expect(state.pullRequests(in: list).map(\.number) == [2])
        #expect(state.count(of: list) == 1)
        #expect(state.selectedPutOff(in: list).map(\.number) == [1])
        // Hidden from the lists, not from the app: its review may be open.
        #expect(state.pullRequest(withID: "PR_1") != nil)
    }

    @Test("What has come back is forgotten, what is merely out of sight is not")
    func pruned() {
        let now = date(23, 12)
        let records = [
            "PR_1": PutOff(since: now, commit: "abc"),
            "PR_2": PutOff(since: now, commit: "old"),
            "PR_3": PutOff(since: now, until: date(23, 9)),
            "gone": PutOff(since: now, commit: "abc"),
            "long gone": PutOff(since: now.addingTimeInterval(-100 * 86400), commit: "abc"),
        ]
        let left = records.pruned(knowing: [pull(1), pull(2), pull(3)], at: now)
        #expect(Set(left.keys) == ["PR_1", "gone"])
    }

    @Test("It survives a restart")
    func stored() {
        let store = TestDefaults.make()
        let settings = Settings(store: store)
        settings.putOff = ["PR_1": PutOff(since: date(23, 9), until: date(24, 9))]
        #expect(Settings(store: store).putOff == settings.putOff)
    }
}
