import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("What is new since the last refresh")
struct NewsWatchTests {
    private let start = Date(timeIntervalSince1970: 1_700_000_000)
    private let reviews = SavedList(
        id: "reviews", title: "Reviews Requested", query: "review-requested:@me",
        content: .pullRequests
    )

    private func pull(
        _ number: Int, mine: Bool = false, checks: ChecksStatus = .pending,
        head: String = "a", reviews: ReviewTally = .none, created: Date? = nil
    ) -> PullRequestItem {
        PullRequestItem(
            id: "PR_\(number)", number: number, title: "Change \(number)",
            repository: "octo/server", author: "ada", authorAvatarURL: nil,
            url: URL(string: "https://github.com/octo/server/pull/\(number)")!, isDraft: false,
            createdAt: created ?? start, updatedAt: start, reviewDecision: .none, checks: checks,
            headCommit: head, viewerDidAuthor: mine, reviews: reviews
        )
    }

    private func mention(_ id: String, at date: Date) -> NotificationItem {
        NotificationItem(
            id: id, title: "A question", repository: "octo/server", avatarURL: nil,
            reason: .mention, updatedAt: date, subjectType: "Issue", latestCommentAPIURL: nil,
            subjectAPIURL: nil
        )
    }

    private func look(
        _ watch: inout NewsWatch, _ items: [PullRequestItem], after minutes: Double = 0,
        list: SavedList? = nil, watched: Set<String> = ["reviews"], cutShort: Bool = false,
        mentions: [NotificationItem] = []
    ) -> [News] {
        watch.look(
            at: [.init(list: list ?? reviews, pullRequests: items, isCutShort: cutShort)],
            mentions: mentions, watched: watched, at: start.addingTimeInterval(minutes * 60)
        )
    }

    @Test("The first answer is what there is, not what is new")
    func baseline() {
        var watch = NewsWatch()
        #expect(look(&watch, [pull(1), pull(2)]).isEmpty)
        #expect(look(&watch, [pull(1), pull(2)], after: 5).isEmpty)
    }

    @Test("A review newly asked for is said once, and opens the review")
    func arrival() {
        var watch = NewsWatch()
        _ = look(&watch, [pull(1)])
        let news = look(&watch, [pull(1), pull(2)], after: 5)
        #expect(news.map(\.target) == [.review("PR_2")])
        #expect(news.first?.title == "Reviews Requested")
        #expect(look(&watch, [pull(1), pull(2)], after: 10).isEmpty)
    }

    @Test("Switched on later, a list speaks of what happens from then on")
    func switchedOn() {
        var watch = NewsWatch()
        _ = look(&watch, [pull(1)], watched: [])
        #expect(look(&watch, [pull(1), pull(2)], after: 5, watched: []).isEmpty)
        #expect(look(&watch, [pull(1), pull(2)], after: 10).isEmpty)
        #expect(look(&watch, [pull(1), pull(2), pull(3)], after: 15).count == 1)
    }

    @Test("A row that flickers is not new, one that was gone for a while is")
    func returning() {
        var watch = NewsWatch()
        _ = look(&watch, [pull(1)])
        _ = look(&watch, [], after: 5)
        #expect(look(&watch, [pull(1)], after: 10).isEmpty)
        _ = look(&watch, [], after: 15)
        _ = look(&watch, [], after: 30)
        #expect(look(&watch, [pull(1)], after: 45).count == 1)
    }

    @Test("One the reader brought back themselves is not announced to them")
    func expected() {
        var watch = NewsWatch()
        _ = look(&watch, [pull(1)])
        _ = look(&watch, [], after: 30)
        watch.expect("PR_1", at: start.addingTimeInterval(59 * 60))
        #expect(look(&watch, [pull(1)], after: 60).isEmpty)
    }

    @Test("A list asked something else starts over")
    func edited() {
        var watch = NewsWatch()
        _ = look(&watch, [pull(1)])
        var changed = reviews
        changed.includeDrafts = true
        #expect(look(&watch, [pull(1), pull(2)], after: 5, list: changed).isEmpty)
        #expect(look(&watch, [pull(1), pull(2), pull(3)], after: 10, list: changed).count == 1)
    }

    @Test("In a list cut short, only what was just opened is new")
    func cutShort() {
        var watch = NewsWatch()
        _ = look(&watch, [pull(1)], cutShort: true)
        let fresh = pull(3, created: start.addingTimeInterval(120))
        let news = look(&watch, [pull(1), pull(2), fresh], after: 5, cutShort: true)
        #expect(news.map(\.target) == [.review("PR_3")])
    }

    @Test("One's own pull request speaks of its reviews and its checks")
    func own() {
        var watch = NewsWatch()
        _ = look(&watch, [pull(1, mine: true)])
        let approved = pull(
            1, mine: true, checks: .failure,
            reviews: ReviewTally(accepted: 1, declined: 1, pending: 0)
        )
        let news = look(&watch, [approved], after: 5)
        #expect(news.map(\.title) == ["Changes requested", "Approved", "Checks failed"])
        #expect(news.allSatisfy { $0.target == .pullRequest("PR_1") })
        #expect(look(&watch, [approved], after: 10).isEmpty)
    }

    @Test("Checks failing again after a push are said again")
    func failingAgain() {
        var watch = NewsWatch()
        _ = look(&watch, [pull(1, mine: true, checks: .failure)])
        #expect(look(&watch, [pull(1, mine: true, checks: .failure)], after: 5).isEmpty)
        #expect(look(&watch, [pull(1, mine: true, checks: .failure, head: "b")], after: 10).count == 1)
    }

    @Test("Opening a pull request is not news to its author, and others' checks are nobody's")
    func notNews() {
        var watch = NewsWatch()
        _ = look(&watch, [pull(1)])
        #expect(look(&watch, [pull(1, checks: .failure), pull(2, mine: true)], after: 5).isEmpty)
    }

    @Test("A mention is new, and new again when the thread moves on")
    func mentions() {
        var watch = NewsWatch()
        let key: Set<String> = [ListVisibility.mentionsKey]
        #expect(look(&watch, [], watched: key, mentions: [mention("1", at: start)]).isEmpty)
        // Read, so gone from the list; then somebody writes again.
        #expect(look(&watch, [], after: 5, watched: key).isEmpty)
        #expect(look(&watch, [], after: 6, watched: key, mentions: [mention("1", at: start)]).isEmpty)
        let later = mention("1", at: start.addingTimeInterval(600))
        #expect(look(&watch, [], after: 15, watched: key, mentions: [later]).map(\.target)
            == [.mention("1")])
    }

    @Test("Many at once are said in one")
    func several() {
        var watch = NewsWatch()
        _ = look(&watch, [])
        let news = look(&watch, (1...7).map { pull($0) }, after: 5)
        #expect(news.count == 1)
        #expect(news.first?.title == "7 new things on GitHub")
        #expect(news.first?.body.contains("and 4 more") == true)
    }

    @Test("Where a notification leads survives being carried by it")
    func target() {
        for target: NewsTarget in [
            .review("a"), .pullRequest("b"), .issue("c"), .mention("d"), .window,
        ] {
            #expect(NewsTarget(stored: target.stored) == target)
        }
        #expect(NewsTarget(stored: ["kind": "other", "id": "x"]) == nil)
    }
}
