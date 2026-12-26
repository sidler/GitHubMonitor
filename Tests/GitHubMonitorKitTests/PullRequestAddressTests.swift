import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Opening a pull request by its address")
struct PullRequestAddressTests {
    private let wanted = PullRequestAddress(repository: "octo/server", number: 12)

    @Test("Any page of a pull request names it", arguments: [
        "https://github.com/octo/server/pull/12",
        "https://github.com/octo/server/pull/12/files#diff-0a1b",
        "https://github.com/octo/server/pull/12#discussion_r99",
        "https://www.github.com/octo/server/pull/12?w=1",
        "http://GitHub.com/octo/server/pull/12/",
        "github.com/octo/server/pull/12",
        "octo/server/pull/12",
        "octo/server#12",
        "  <https://github.com/octo/server/pull/12>\n",
    ])
    func links(_ text: String) {
        #expect(PullRequestAddress.read(text) == wanted)
    }

    @Test("What is not a pull request is not guessed at", arguments: [
        "", "server", "octo/server", "https://github.com/octo/server/issues/12",
        "https://example.com/octo/server/pull/12", "octo/server#", "octo/server#x",
        "octo/server#0", "https://github.com/octo/server/pull/new", "a/b/c#12",
        "octo/server pull 12", "../server#12?",
    ])
    func others(_ text: String) {
        #expect(PullRequestAddress.read(text) == nil)
    }

    @Test("A number alone is one in the repository on screen")
    func bare() {
        #expect(PullRequestAddress.read("#12", in: "octo/server") == wanted)
        #expect(PullRequestAddress.read("12", in: "octo/server") == wanted)
        #expect(PullRequestAddress.read("12") == nil)
    }

    @Test("The app's own links carry a GitHub one", arguments: [
        "githubmonitor://open?url=https%3A%2F%2Fgithub.com%2Focto%2Fserver%2Fpull%2F12%2Ffiles",
        "githubmonitor://open?url=https://github.com/octo/server/pull/12",
        "githubmonitor://github.com/octo/server/pull/12",
    ])
    func scheme(_ text: String) throws {
        #expect(PullRequestAddress.read(opened: try #require(URL(string: text))) == wanted)
    }

    @Test("A notification about a pull request leads to its review")
    func notification() {
        func item(_ type: String, _ path: String) -> NotificationItem {
            NotificationItem(
                id: "1", title: "t", repository: "octo/server", avatarURL: nil, reason: .mention,
                updatedAt: .now, subjectType: type, latestCommentAPIURL: nil,
                subjectAPIURL: URL(string: "https://api.github.com/repos/octo/server/\(path)")
            )
        }
        #expect(item("PullRequest", "pulls/12").pullRequest == wanted)
        #expect(item("Issue", "issues/12").pullRequest == nil)
    }

    @Test("It arrives as the row a list would have made of it")
    func parsed() {
        let node: [String: Any] = [
            "id": "PR_1", "number": 12, "title": "Rework", "headRefOid": "abc",
            "url": "https://github.com/octo/server/pull/12", "state": "OPEN",
            "repository": ["nameWithOwner": "octo/server"],
        ]
        let item = VisitQuery.item(from: ["repository": ["pullRequest": node]])
        #expect(item?.repository == "octo/server")
        #expect(item?.headCommit == "abc")
        #expect(VisitQuery.item(from: ["repository": ["pullRequest": NSNull()]]) == nil)
        #expect(VisitQuery.items(from: ["nodes": [node, NSNull()]]).map(\.id) == ["PR_1"])
    }

    @Test("While it is visited it counts as one the app knows")
    @MainActor
    func visiting() {
        let state = AppState(settings: Settings(store: TestDefaults.make()))
        let item = PullRequestItem(
            id: "PR_1", number: 12, title: "t", repository: "octo/server", author: "ada",
            authorAvatarURL: nil, url: URL(string: "https://github.com/octo/server/pull/12")!,
            isDraft: false, state: .open, updatedAt: .now, reviewDecision: .none, checks: .none
        )
        state.visiting = [item]
        #expect(state.pullRequest(withID: "PR_1") == item)
        // In a list as well, it is still one pull request.
        state.listPullRequests = ["reviews": [item]]
        #expect(state.allPullRequests.count == 1)
    }
}
