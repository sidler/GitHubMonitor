import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Acting on a pull request and its checks")
struct PullRequestActionTests {
    private func item(draft: Bool = false, state: PullRequestState = .open) -> PullRequestItem {
        PullRequestItem(
            id: "PR_1", number: 1, title: "t", repository: "octo/server", author: "ada",
            authorAvatarURL: nil, url: URL(string: "https://github.com/octo/server/pull/1")!,
            isDraft: draft, state: state, updatedAt: .now, reviewDecision: .none, checks: .none,
            headCommit: "abc"
        )
    }

    private func detail(_ extra: [String: Any]) throws -> PullRequestDetail {
        try PullRequestDetailQuery.detail(from: ["node": extra])
    }

    @Test("What may be done is what GitHub says may be done")
    func offered() throws {
        let can = try detail([
            "viewerCanUpdate": true, "viewerCanUpdateBranch": true,
            "viewerCanEnableAutoMerge": true, "viewerCanDisableAutoMerge": false,
            "repository": ["squashMergeAllowed": true, "mergeCommitAllowed": false],
        ]).abilities

        #expect(PullRequestAction.offered(for: item(), can) == [
            .mergeWhenReady(.squash), .updateBranch(rebase: false), .updateBranch(rebase: true),
            .convertToDraft,
        ])
        #expect(PullRequestAction.offered(for: item(draft: true), can).first == .markReady)
        #expect(PullRequestAction.offered(for: item(state: .merged), can).isEmpty)
        #expect(try PullRequestAction.offered(for: item(), detail([:]).abilities).isEmpty)
    }

    @Test("An armed merge can be turned off, not armed twice")
    func armed() throws {
        let can = try detail([
            "viewerCanEnableAutoMerge": true, "viewerCanDisableAutoMerge": true,
            "repository": ["squashMergeAllowed": true],
        ]).abilities
        #expect(PullRequestAction.offered(for: item(), can) == [.stopAutoMerge])
    }

    @Test("Arming a merge is bound to the commit that was read")
    func bound() {
        let request = PullRequestAction.mergeWhenReady(.squash)
            .request(pullRequestID: "PR_1", head: "abc")
        #expect(request.document.contains("enablePullRequestAutoMerge"))
        #expect(request.variables["head"] as? String == "abc")
        #expect(request.variables["method"] as? String == "SQUASH")
    }

    @Test("What reaches past the pull request is asked about first")
    func questions() {
        #expect(PullRequestAction.mergeWhenReady(.merge).question(number: 1, base: "main") != nil)
        #expect(PullRequestAction.updateBranch(rebase: true).question(number: 1, base: "main") != nil)
        #expect(PullRequestAction.stopAutoMerge.question(number: 1, base: "main") == nil)
    }

    @Test("A check knows where its log is, and only a web page counts")
    func links() throws {
        let checks = PullRequestDetailQuery.checks(from: ["commits": ["nodes": [["commit": [
            "statusCheckRollup": ["contexts": ["nodes": [
                ["id": "C1", "name": "build", "status": "COMPLETED", "conclusion": "FAILURE",
                 "detailsUrl": "https://github.com/octo/server/actions/runs/12/job/34"],
                ["id": "S1", "context": "ci/other", "state": "FAILURE",
                 "targetUrl": "file:///etc/passwd", "description": "Broken since Tuesday"],
            ]]],
        ]]]]])
        #expect(checks.count == 2)
        #expect(checks.first { $0.name == "build" }?.runID == "C1")
        #expect(checks.first { $0.name == "ci/other" }?.url == nil)
        #expect(checks.first { $0.name == "ci/other" }?.note == "Broken since Tuesday")
        #expect(CheckQuery.failedRuns(of: checks, in: "Octo/Server") == [12])
    }

    @Test("Only a run of this repository on GitHub is started again")
    func runs() {
        func run(_ address: String) -> Int? {
            CheckQuery.workflowRun(in: URL(string: address), repository: "octo/server")
        }
        #expect(run("https://github.com/octo/server/actions/runs/12") == 12)
        #expect(run("https://github.com/octo/other/actions/runs/12") == nil)
        #expect(run("https://ci.example.com/octo/server/actions/runs/12") == nil)
        #expect(run("https://github.com/octo/server/runs/12") == nil)
    }

    @Test("A check's failures come before its warnings")
    func problems() {
        func note(_ level: String, _ message: String, _ path: String) -> [String: Any] {
            ["annotationLevel": level, "message": message, "path": path,
             "location": ["start": ["line": 7]]]
        }
        let mixed = CheckQuery.problems(from: ["node": [
            "summary": "", "title": "1 failed",
            "annotations": ["nodes": [
                note("WARNING", "Deprecated", "a.swift"), note("FAILURE", "Exit code 1", ".github"),
                note("FAILURE", "Expected 3", "b.swift"),
            ]],
        ]])
        #expect(mixed.problems.map(\.message) == ["Exit code 1", "Expected 3"])
        #expect(mixed.problems.map(\.place) == [nil, "b.swift:7"])
        #expect(mixed.summary == "1 failed")
    }
}
