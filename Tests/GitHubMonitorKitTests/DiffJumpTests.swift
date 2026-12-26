import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Going through a review by keyboard")
@MainActor
struct DiffJumpTests {
    private let patch = "@@ -1,3 +1,3 @@\n one\n-two\n+zwei\n three"
    private let files = ["a", "b", "c"].map {
        ChangedFile(path: $0, additions: 1, deletions: 1, change: .modified, patch: "@@ -1 +1 @@")
    }

    private func thread(_ id: String, _ path: String, line: Int?, resolved: Bool = false) -> ReviewThread {
        ReviewThread(
            id: id, path: path, line: line, side: .new, isResolved: resolved, isOutdated: false,
            comments: [IssueComment(
                id: "c.\(id)", author: "ada", avatarURL: nil, createdAt: .distantPast, body: "?"
            )]
        )
    }

    private func stop(_ id: String, _ path: String, open: Bool = true) -> ConversationStop {
        ConversationStop(
            threadID: id, isOpen: open,
            hit: DiffHit(
                path: path, place: .comment(id), range: ChangedRange(location: 0, length: 0),
                anchor: nil
            )
        )
    }

    @Test("Conversations are met in the order they stand on the page")
    func order() {
        let stops = DiffSearch.conversations(in: [
            DiffSearchFile(
                path: "a", patch: patch,
                threads: [
                    thread("late", "a", line: 3), thread("early", "a", line: 1, resolved: true),
                    thread("lost", "a", line: nil), thread("other", "b", line: 1),
                ],
                drafts: []
            )
        ])
        #expect(stops.map(\.threadID) == ["lost", "early", "late"])
        #expect(stops.map(\.isOpen) == [true, false, true])
        #expect(stops.last?.hit.anchor == DiffSpot(side: .new, number: 3))
    }

    private func jump(
        _ step: Int, from last: String? = nil, at path: String?, _ stops: [ConversationStop]
    ) -> String? {
        DiffJumps.conversation(step, from: last, at: path, in: stops, files: files)?.threadID
    }

    @Test("Each press goes one further, over the settled ones and round the end")
    func stepping() {
        let stops = [stop("1", "a"), stop("2", "a", open: false), stop("3", "b"), stop("4", "c")]
        #expect(jump(1, at: "a", stops) == "1")
        #expect(jump(1, from: "1", at: "a", stops) == "3")
        #expect(jump(1, from: "4", at: "c", stops) == "1")
        #expect(jump(-1, from: "3", at: "b", stops) == "1")
        #expect(jump(-1, from: "1", at: "a", stops) == "4")
        // Settled just now, and still where the next one is counted from.
        #expect(jump(1, from: "2", at: "a", stops) == "3")
    }

    @Test("After going elsewhere by hand it counts from there")
    func elsewhere() {
        let stops = [stop("1", "a"), stop("3", "b"), stop("4", "c")]
        #expect(jump(1, from: "1", at: "c", stops) == "4")
        #expect(jump(-1, from: "1", at: "c", stops) == "3")
        // From the conversation page, which is above every file.
        #expect(jump(1, at: ChangedFile.conversationPath, stops) == "1")
    }

    @Test("One near the top of its file does not hold the next press back")
    func top() {
        // The column still names the file above as the one at its top.
        #expect(jump(1, from: "3", at: "a", [stop("3", "b"), stop("4", "c")]) == "4")
    }

    @Test("With nothing open there is nowhere to go")
    func none() {
        #expect(jump(1, at: "a", [stop("1", "a", open: false)]) == nil)
        #expect(jump(1, at: "a", []) == nil)
    }

    @Test("The next unviewed file is the next one, or one left behind")
    func unviewed() {
        func next(_ path: String?, _ viewed: Set<String>) -> String? {
            DiffJumps.unviewed(after: path, in: files, isViewed: viewed.contains)
        }
        #expect(next("a", []) == "b")
        #expect(next("a", ["b"]) == "c")
        #expect(next("c", ["b"]) == "a")
        #expect(next(nil, ["a"]) == "b")
        // The one being read is not somewhere to go.
        #expect(next("a", ["b", "c"]) == nil)
    }
}
