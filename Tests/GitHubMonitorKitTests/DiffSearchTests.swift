import Foundation
import Testing
@testable import GitHubMonitorKit

@Suite("Searching a diff")
@MainActor
struct DiffSearchTests {
    @Test func selectionBecomesTheSearch() {
        let find = DiffFind()
        find.text = "old"
        find.open(seed: "fullName")
        #expect(find.text == "fullName")
        find.open(seed: "two\nlines")
        #expect(find.text == "fullName")
        find.open(seed: "  ")
        #expect(find.text == "fullName")
        find.open()
        #expect(find.text == "fullName")
    }

    private let patch = """
    @@ -1,3 +1,3 @@ class User
     let user = load()
    -print(user.name)
    +print(user.fullName)
    """

    private func comment(_ id: String, _ body: String) -> IssueComment {
        IssueComment(id: id, author: "a", avatarURL: nil, createdAt: .distantPast, body: body)
    }

    @Test("Ranges are in characters, in any case, and do not overlap")
    func ranges() {
        #expect(DiffSearch.ranges(of: "user", in: "User user") == [
            ChangedRange(location: 0, length: 4), ChangedRange(location: 5, length: 4),
        ])
        #expect(DiffSearch.ranges(of: "aa", in: "aaa") == [ChangedRange(location: 0, length: 2)])
        // Counted past a character that is several bytes long.
        #expect(DiffSearch.ranges(of: "x", in: "äöx") == [ChangedRange(location: 2, length: 1)])
        #expect(DiffSearch.ranges(of: "  ", in: "a  b").isEmpty)
    }

    @Test("Lines are matched without their marker, hunk headers not at all")
    func lines() {
        let file = DiffSearchFile(path: "a.swift", patch: patch, threads: [], drafts: [])
        let hits = DiffSearch.hits(of: "user", in: [file])
        #expect(hits.map(\.place) == [
            .line(DiffSpot(side: .new, number: 1)),
            .line(DiffSpot(side: .old, number: 2)),
            .line(DiffSpot(side: .new, number: 2)),
        ])
        #expect(hits[1].range == ChangedRange(location: 6, length: 4))
        // "+" and "-" are the diff's, not the code's.
        #expect(DiffSearch.hits(of: "+print", in: [file]).isEmpty)
    }

    @Test("A conversation follows the line it hangs on; an unplaced one goes first")
    func conversations() {
        let placed = ReviewThread(
            id: "t1", path: "a.swift", line: 1, side: .new, isResolved: true,
            isOutdated: false, comments: [comment("c1", "the user here")]
        )
        let lost = ReviewThread(
            id: "t2", path: "a.swift", line: nil, side: .new, isResolved: false,
            isOutdated: true, comments: [comment("c2", "old user")]
        )
        let reply = DraftComment(path: "a.swift", line: 1, replyTo: "t1", body: "my user reply")
        let remark = DraftComment(path: "a.swift", line: 2, side: .old, body: "user gone")
        let file = DiffSearchFile(
            path: "a.swift", patch: patch, threads: [placed, lost], drafts: [reply, remark]
        )

        let places = DiffSearch.hits(of: "user", in: [file]).map(\.place)
        #expect(places == [
            .comment("c2"),
            .line(DiffSpot(side: .new, number: 1)),
            .comment("c1"),
            .comment(reply.id.uuidString),
            .line(DiffSpot(side: .old, number: 2)),
            .comment(remark.id.uuidString),
            .line(DiffSpot(side: .new, number: 2)),
        ])
        let hits = DiffSearch.hits(of: "user", in: [file])
        #expect(hits[0].anchor == nil)
        #expect(hits[2].anchor == DiffSpot(side: .new, number: 1))
    }

    @Test("Files are searched in order, and one without a patch keeps its conversations")
    func files() {
        let thread = ReviewThread(
            id: "t", path: "big.bin", line: 4, side: .new, isResolved: false,
            isOutdated: false, comments: [comment("c", "user")]
        )
        let hits = DiffSearch.hits(of: "user", in: [
            DiffSearchFile(path: "big.bin", patch: nil, threads: [thread], drafts: []),
            DiffSearchFile(path: "a.swift", patch: patch, threads: [], drafts: []),
        ])
        #expect(hits.map(\.path) == ["big.bin"] + Array(repeating: "a.swift", count: 3))
        #expect(hits[0].anchor == nil)
    }

    @Test("A removal is found on the row of the addition beside it")
    func sideBySide() {
        let rows = DiffSideBySide.rows(of: patch)
        let removed = DiffSpot(side: .old, number: 2)
        #expect(DiffSearch.row(showing: removed, in: rows) == DiffSpot(side: .new, number: 2))
        #expect(DiffSearch.row(showing: DiffSpot(side: .new, number: 1), in: rows)
            == DiffSpot(side: .new, number: 1))
    }
}
