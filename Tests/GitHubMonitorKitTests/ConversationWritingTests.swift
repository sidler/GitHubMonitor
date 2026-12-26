import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Writing in a conversation")
@MainActor
struct ConversationWritingTests {
    private func node(own: Bool, may: Bool = true) -> [String: Any] {
        [
            "id": "C1", "createdAt": "2026-07-26T10:00:00Z", "body": "Looks odd",
            "author": ["login": "mira"], "viewerDidAuthor": own, "viewerCanUpdate": may,
        ]
    }

    @Test("Only one's own comments can be changed, each kind its own way")
    func ownership() {
        #expect(IssueParser.comment(from: node(own: true))?.editing == .conversation)
        #expect(IssueParser.comment(from: node(own: true), as: .review)?.editing == .review)
        // A maintainer may rewrite anybody's on GitHub. Not here.
        #expect(IssueParser.comment(from: node(own: false))?.editing == nil)
        // One's own in a locked conversation.
        #expect(IssueParser.comment(from: node(own: true, may: false))?.editing == nil)
    }

    private func comment(_ id: String, _ body: String) -> IssueComment {
        IssueComment(
            id: id, author: "mira", avatarURL: nil, createdAt: .distantPast, body: body,
            editing: .conversation
        )
    }

    private func detail(_ comments: [IssueComment], subject: String? = nil) -> IssueDetail {
        IssueDetail(
            body: "", comments: comments, totalComments: comments.count + 3, subjectID: subject
        )
    }

    @Test("A comment that went out appears in every pane showing that conversation")
    func appended() {
        let state = AppState(settings: Settings(store: TestDefaults.make()))
        state.issueDetails["I1"] = .loaded(detail([]))
        state.issueDetails["I2"] = .loaded(detail([]))
        state.notificationThreads["N1"] = .loaded(detail([], subject: "I1"))

        state.append(comment("C9", "On it"), to: "I1")

        #expect(state.issueDetails["I1"]?.comments == ["On it"])
        #expect(state.issueDetails["I2"]?.comments == [])
        #expect(state.notificationThreads["N1"]?.comments == ["On it"])
        guard case .loaded(let issue) = state.issueDetails["I1"] else { return }
        #expect(issue.totalComments == 4)
    }

    @Test("A changed comment changes wherever it is shown")
    func rewritten() {
        let state = AppState(settings: Settings(store: TestDefaults.make()))
        state.issueDetails["I1"] = .loaded(detail([comment("C1", "teh"), comment("C2", "b")]))
        state.notificationThreads["N1"] = .loaded(detail([comment("C1", "teh")], subject: "I1"))

        state.rewrite("C1", to: "the")

        #expect(state.issueDetails["I1"]?.comments == ["the", "b"])
        #expect(state.notificationThreads["N1"]?.comments == ["the"])
    }

    @Test("Assigning keeps everything else the pane knows")
    func assigned() {
        let before = IssueDetail(
            body: "text", comments: [comment("C1", "a")], totalComments: 1,
            assignees: ["mira"], subjectID: "I1", abilities: IssueAbilities(canClose: true)
        )
        let after = before.withAssignees(["jonas"])
        #expect(after.assignees == ["jonas"])
        #expect(after.body == "text")
        #expect(after.abilities.canClose)
        #expect(after.comments.count == 1)
    }

    @Test("Those an issue may go to are read from their own connection")
    func assignable() throws {
        let people = try ReviewerQuery.catalogue(
            from: ["repository": ["assignableUsers": [
                "totalCount": 80, "nodes": [["id": "U1", "login": "mira"]],
            ]]],
            in: "assignableUsers"
        )
        #expect(people.candidates.map(\.login) == ["mira"])
        #expect(!people.isComplete)
    }
}

extension IssueDetailState {
    fileprivate var comments: [String]? {
        guard case .loaded(let detail) = self else { return nil }
        return detail.comments.map(\.body)
    }
}
