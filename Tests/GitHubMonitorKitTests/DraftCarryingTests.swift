import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("A half-written review after somebody pushes")
struct DraftCarryingTests {
    private let old = """
    @@ -10,6 +10,7 @@ func run() {
         let a = 1
         let b = 2
    +    startTheEngine(now: true)
         let c = 3
         let d = 4
         let e = 5
     }
    """

    private func file(_ patch: String?, path: String = "a.swift", was: String? = nil) -> ChangedFile {
        ChangedFile(
            path: path, additions: 1, deletions: 0, change: .modified, patch: patch,
            previousPath: was
        )
    }

    private func remark(
        on lines: ClosedRange<Int>, side: ReviewThread.Side = .new, in patch: String
    ) -> DraftComment {
        DraftComment(
            path: "a.swift", line: lines.upperBound, startLine: lines.lowerBound, side: side,
            body: "Why now?", code: RemarkAnchoring.code(at: lines, side: side, in: patch)
        )
    }

    private func draft(_ comments: DraftComment...) -> ReviewDraft {
        ReviewDraft(pullRequestID: "PR_1", commit: "old", comments: comments)
    }

    @Test("What a line said is kept with its neighbours")
    func remembers() {
        let code = RemarkAnchoring.code(at: 12...12, side: .new, in: old)
        #expect(code?.lines == ["    startTheEngine(now: true)"])
        #expect(code?.before == ["    let a = 1", "    let b = 2"])
        #expect(code?.after == ["    let c = 3", "    let d = 4", "    let e = 5"])
        #expect(RemarkAnchoring.code(at: 90...90, side: .new, in: old) == nil)
    }

    @Test("A remark moves with its line")
    func moves() {
        let new = old.replacingOccurrences(of: "+10,7", with: "+24,7")
        let carried = draft(remark(on: 12...12, in: old)).carried(to: "new", files: [file(new)])

        #expect(carried.commit == "new")
        #expect(carried.comments.first?.line == 26)
        #expect(carried.comments.first?.isAdrift == false)
        #expect(carried.comments.first?.body == "Why now?")
    }

    @Test("A block moves as one")
    func movesBlock() {
        let new = old.replacingOccurrences(of: "+10,7", with: "+24,7")
        let carried = draft(remark(on: 11...13, in: old)).carried(to: "new", files: [file(new)])
        #expect(carried.comments.first?.lines == 25...27)
    }

    @Test("A remark on a line that was rewritten is set adrift, not guessed at")
    func rewritten() {
        let new = old.replacingOccurrences(of: "now: true", with: "now: false")
        let carried = draft(remark(on: 12...12, in: old)).carried(to: "new", files: [file(new)])

        #expect(carried.adrift.count == 1)
        #expect(carried.comments(in: "a.swift").isEmpty)
        #expect(carried.countsByPath.isEmpty)
        #expect(carried.comments.first?.line == 12)
    }

    @Test("A file that left the diff, or has no patch, sets its remarks adrift")
    func fileGone() {
        let review = draft(remark(on: 12...12, in: old))
        #expect(review.carried(to: "new", files: []).adrift.count == 1)
        #expect(review.carried(to: "new", files: [file(nil)]).adrift.count == 1)
    }

    @Test("A remark set adrift comes back when its line does")
    func returns() {
        let review = draft(remark(on: 12...12, in: old))
        let back = review.carried(to: "new", files: []).carried(to: "newer", files: [file(old)])
        #expect(back.adrift.isEmpty)
        #expect(back.comments.first?.line == 12)
    }

    @Test("A renamed file takes its remarks along")
    func renamed() {
        let carried = draft(remark(on: 12...12, in: old))
            .carried(to: "new", files: [file(old, path: "b.swift", was: "a.swift")])
        #expect(carried.comments(in: "b.swift").count == 1)
    }

    @Test("Equal lines are told apart by what stands around them")
    func twins() {
        let new = """
        @@ -1,3 +1,4 @@
             let x = 1
        +    startTheEngine(now: true)
             let y = 2
         }
        @@ -10,6 +20,7 @@ func run() {
             let a = 1
             let b = 2
        +    startTheEngine(now: true)
             let c = 3
             let d = 4
             let e = 5
         }
        """
        let carried = draft(remark(on: 12...12, in: old)).carried(to: "new", files: [file(new)])
        #expect(carried.comments.first?.line == 22)
    }

    @Test("Equal lines with nothing to tell them apart are not guessed between")
    func ambiguous() {
        let one = "@@ -0,0 +1,1 @@\n+startTheEngine(now: true)"
        let two = """
        @@ -0,0 +5,1 @@
        +startTheEngine(now: true)
        @@ -9,0 +9,1 @@
        +startTheEngine(now: true)
        """
        let carried = draft(remark(on: 1...1, in: one)).carried(to: "new", files: [file(two)])
        #expect(carried.adrift.count == 1)
    }

    @Test("A lone brace needs a neighbour to vouch for it")
    func brace() {
        let one = "@@ -1,2 +1,2 @@\n+let first = 1\n+}"
        let two = "@@ -1,2 +7,2 @@\n+let another = 9\n+}"
        let review = draft(remark(on: 2...2, in: one))
        #expect(review.carried(to: "new", files: [file(two)]).adrift.count == 1)
    }

    @Test("Removed lines are looked for on their own side")
    func oldSide() {
        let one = "@@ -4,2 +4,1 @@\n-let theOldEngine = true\n kept"
        let two = "@@ -4,2 +9,1 @@\n+something new\n-let theOldEngine = true\n kept"
        let review = draft(remark(on: 4...4, side: .old, in: one))
        #expect(review.carried(to: "new", files: [file(two)]).comments.first?.line == 4)
    }

    @Test("A reply names its conversation and needs no line")
    func replies() {
        let reply = DraftComment(path: "a.swift", line: 3, replyTo: "T_1", body: "agreed")
        #expect(draft(reply).carried(to: "new", files: []).adrift.isEmpty)
    }

    /// Written by a version that kept no code. The line may well be there,
    /// but nothing says so.
    @Test("A remark that never noted its code is set adrift, or notes it in time")
    func legacy() {
        let bare = DraftComment(path: "a.swift", line: 12, body: "Why now?")
        #expect(draft(bare).carried(to: "new", files: [file(old)]).adrift.count == 1)

        let noted = draft(bare).rememberingCode(from: [file(old)])
        #expect(noted.comments.first?.line == 12)
        #expect(noted.carried(to: "new", files: [file(old)]).adrift.isEmpty)
    }

    @Test("A lost remark can become a note that says where it was")
    func note() {
        var review = draft(remark(on: 11...12, in: old)).carried(to: "new", files: [])
        review.makeNote(of: review.comments[0].id)

        #expect(review.comments.isEmpty)
        #expect(review.notes.first?.body
            == "On `a.swift`, lines 11\u{2013}12 before the last push:\n\nWhy now?")
    }

    /// Nothing about the code is written where there is nothing to write,
    /// so what an older version stored reads the same as what this one does.
    @Test("A draft written before any of this still reads")
    func oldFile() throws {
        let bare = draft(DraftComment(path: "a.swift", line: 12, body: "hm", writtenAt: .distantPast))
        let stored = try JSONEncoder().encode(bare)
        let text = String(decoding: stored, as: UTF8.self)
        #expect(!text.contains("adrift"))
        #expect(!text.contains("code"))
        #expect(try JSONDecoder().decode(ReviewDraft.self, from: stored) == bare)
    }
}
