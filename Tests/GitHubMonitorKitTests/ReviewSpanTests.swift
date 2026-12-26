import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("What changed since the last review")
@MainActor
struct ReviewSpanTests {
    private func file(_ path: String, _ patch: String? = "@@ -1 +1 @@\n-a\n+b") -> ChangedFile {
        ChangedFile(path: path, additions: 1, deletions: 1, change: .modified, patch: patch)
    }

    private func answer(_ status: String, _ paths: [String]) throws -> Data {
        try JSONSerialization.data(withJSONObject: [
            "status": status,
            "files": paths.map {
                ["filename": $0, "status": "modified", "patch": "@@ -1 +1 @@\n-x\n+y"]
            },
        ] as [String: Any])
    }

    @Test("There is a choice only where something was pushed after the review")
    func offered() {
        let review = ViewerReview(state: .commented, submittedAt: nil, commit: "one")
        let span = ReviewSpan(since: review, in: "octo/server", at: "two")
        #expect(span == ReviewSpan(repository: "octo/server", from: "one", to: "two"))
        #expect(ReviewSpan(since: review, in: "octo/server", at: "one") == nil)
        #expect(ReviewSpan(since: nil, in: "octo/server", at: "two") == nil)
        #expect(
            ReviewSpan(
                since: ViewerReview(state: .approved, submittedAt: nil), in: "octo/server",
                at: "two"
            ) == nil
        )
    }

    @Test("The commit of a review is read with it")
    func commit() {
        let review = PullRequestParser.viewerReview(from: [
            "viewerLatestReview": ["state": "COMMENTED", "commit": ["oid": "one"]]
        ])
        #expect(review?.commit == "one")
    }

    @Test("Only the pull request's own files, in the order it lists them")
    func files() throws {
        let changes = try CompareQuery.changes(
            from: answer("ahead", ["b.swift", "from-main.swift", "a.swift"]),
            within: [file("a.swift"), file("b.swift"), file("c.swift")]
        )
        #expect(changes.files?.map(\.path) == ["a.swift", "b.swift"])
        #expect(changes.files?.first?.patch == "@@ -1 +1 @@\n-x\n+y")
    }

    @Test("A rewritten branch is said to be one, and nothing is guessed at")
    func rewritten() throws {
        let ours = [file("a.swift")]
        #expect(try CompareQuery.changes(from: answer("diverged", ["a.swift"]), within: ours) == .rewritten)
        #expect(try CompareQuery.changes(from: answer("behind", []), within: ours) == .rewritten)
        #expect(try CompareQuery.changes(from: answer("identical", []), within: ours) == .nothing)
        // The base was merged in, and nothing else.
        #expect(try CompareQuery.changes(from: answer("ahead", ["x"]), within: ours) == .nothing)
        #expect(throws: GitHubError.self) {
            try CompareQuery.changes(from: Data("[]".utf8), within: ours)
        }
    }

    @Test("A remark needs a line the whole diff has too")
    func writable() {
        #expect(SpanLines.writable(in: "@@ -4,2 +4,3 @@\n four\n-old\n+five\n+six") == [4, 5, 6])
        #expect(SpanLines.writable(in: nil) == [])
    }

    @Test("A conversation is shown where the narrowed diff has its line")
    func conversations() {
        func thread(_ id: String, _ path: String, _ line: Int?, _ side: ReviewThread.Side = .new) -> ReviewThread {
            ReviewThread(
                id: id, path: path, line: line, side: side, isResolved: false,
                isOutdated: line == nil, comments: []
            )
        }
        let shown = SpanLines.conversations(
            [
                thread("here", "a", 1), thread("elsewhere in the file", "a", 40),
                thread("other file", "b", 1), thread("old side", "a", 1, .old),
                thread("outdated", "a", nil), thread("binary", "c", 3),
            ],
            in: [file("a"), file("c", nil)]
        )
        #expect(shown.map(\.id) == ["here", "binary"])
    }
}
