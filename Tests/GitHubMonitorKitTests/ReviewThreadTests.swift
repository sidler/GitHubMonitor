import Foundation
import Testing
@testable import GitHubMonitorKit

@Suite("Reading the conversations off a diff")
struct ReviewThreadsQueryTests {
    private func payload(_ nodes: [[String: Any]], next: String? = nil) -> [String: Any] {
        [
            "node": [
                "reviewThreads": [
                    "pageInfo": ["hasNextPage": next != nil, "endCursor": next as Any],
                    "nodes": nodes,
                ],
            ],
        ]
    }

    private func node(
        id: String = "t1",
        path: String = "a.swift",
        line: Int? = 12,
        side: String = "RIGHT",
        resolved: Bool = false,
        outdated: Bool = false,
        comments: [[String: Any]] = [["id": "c1", "body": "hm", "author": ["login": "mira"]]]
    ) -> [String: Any] {
        [
            "id": id, "path": path, "line": line as Any, "diffSide": side,
            "isResolved": resolved, "isOutdated": outdated,
            "comments": ["nodes": comments],
        ]
    }

    @Test("A thread carries its line, its side and its state")
    func thread() throws {
        let page = ReviewThreadsQuery.page(from: payload([node()]))
        let thread = try #require(page.threads.first)
        #expect(thread.path == "a.swift")
        #expect(thread.line == 12)
        #expect(thread.side == .new)
        #expect(thread.comments.count == 1)
        #expect(thread.isPlaceable)
    }

    /// `LEFT` is the file as it was: a remark on a line that went away.
    @Test("The side says which file the line is in")
    func sides() {
        let left = ReviewThreadsQuery.page(from: payload([node(side: "LEFT")])).threads
        #expect(left.first?.side == .old)
        // Anything else is the new file, which is nearly all of them.
        #expect(ReviewThread.Side(apiValue: nil) == .new)
    }

    /// GitHub gives no line once the code has been rewritten. The diff
    /// cannot place it, and `originalLine` belongs to a file that is no
    /// longer on screen.
    @Test("A thread with no line knows it cannot be placed")
    func unplaceable() {
        let threads = ReviewThreadsQuery.page(
            from: payload([node(line: nil, outdated: true)])
        ).threads
        #expect(threads.first?.isPlaceable == false)
        #expect(threads.first?.isOutdated == true)
    }

    /// A thread whose every comment was deleted is a box with nothing in
    /// it, and the diff is better off without the gap.
    @Test("A thread with no readable comments is dropped")
    func empty() {
        #expect(ReviewThreadsQuery.page(from: payload([node(comments: [])])).threads.isEmpty)
        // A comment with no id cannot be read, which leaves the thread bare.
        #expect(ReviewThreadsQuery.page(
            from: payload([node(comments: [["body": "orphan"]])])
        ).threads.isEmpty)
    }

    @Test("A page says where to carry on, and the last one does not")
    func paging() {
        #expect(ReviewThreadsQuery.page(from: payload([node()], next: "cursor")).cursor == "cursor")
        #expect(ReviewThreadsQuery.page(from: payload([node()])).cursor == nil)
    }

    @Test("An answer that is not a pull request is empty, not a crash")
    func notAPullRequest() {
        #expect(ReviewThreadsQuery.page(from: ["node": [:]]).threads.isEmpty)
        #expect(ReviewThreadsQuery.page(from: [:]).threads.isEmpty)
    }

    @Test("The query asks for the state as well as the text")
    func document() {
        for field in ["isResolved", "isOutdated", "diffSide", "line", "rateLimit"] {
            #expect(ReviewThreadsQuery.document.contains(field))
        }
    }
}

@Suite("Putting the conversations where they belong")
struct ReviewThreadPlacementTests {
    private func thread(
        _ id: String,
        path: String = "a.swift",
        line: Int?,
        side: ReviewThread.Side = .new,
        resolved: Bool = false,
        outdated: Bool = false
    ) -> ReviewThread {
        ReviewThread(
            id: id, path: path, line: line, side: side,
            isResolved: resolved, isOutdated: outdated,
            comments: [IssueComment(
                id: "c-\(id)", author: "mira", avatarURL: nil, createdAt: .now, body: "hm"
            )]
        )
    }

    /// Open threads first: those are the ones asking for something. Within
    /// each group by line, so they run down the file the way the reader does.
    @Test("Open threads come before resolved ones, and both run down the file")
    func order() {
        let placed = ReviewThreadPlacement.placed([
            thread("a", line: 30),
            thread("b", line: 10, resolved: true),
            thread("c", line: 20),
        ], in: "a.swift")
        #expect(placed.map(\.id) == ["c", "a", "b"])
    }

    @Test("Only this file's threads, and only the ones the patch can hold")
    func filtering() {
        let threads = [
            thread("mine", line: 5),
            thread("other", path: "b.swift", line: 5),
            thread("stale", line: nil, outdated: true),
        ]
        #expect(ReviewThreadPlacement.placed(threads, in: "a.swift").map(\.id) == ["mine"])
        #expect(ReviewThreadPlacement.unplaceable(threads, in: "a.swift").map(\.id) == ["stale"])
    }

    /// An outdated thread that GitHub still gives a line for is placed on
    /// it like any other: outdated says the code moved, and a line GitHub
    /// is still willing to name is one the patch can hold.
    @Test("An outdated thread with a line is placed on it")
    func outdatedWithLine() {
        let threads = [thread("stale", line: 9, outdated: true)]
        #expect(ReviewThreadPlacement.placed(threads, in: "a.swift").map(\.id) == ["stale"])
        #expect(ReviewThreadPlacement.unplaceable(threads, in: "a.swift").isEmpty)
    }

    /// The common case: the remark was answered by changing the code, so
    /// GitHub dropped the line and kept only the one it was written
    /// against. It belongs in the file, not in a pile above it.
    @Test("One with only an original line is still the file's")
    func adrift() {
        let stale = ReviewThread(
            id: "stale", path: "a.swift", line: nil, side: .new,
            isResolved: true, isOutdated: true,
            comments: [
                IssueComment(
                    id: "c", author: "mira", avatarURL: nil, createdAt: .now, body: "here"
                ),
            ],
            originalLine: 9
        )
        #expect(stale.isPlaceable)
        #expect(stale.isAdrift)
        #expect(stale.anchorLine == 9)
        #expect(ReviewThreadPlacement.placed([stale], in: "a.swift").map(\.id) == ["stale"])
        #expect(ReviewThreadPlacement.unplaceable([stale], in: "a.swift").isEmpty)
    }

    /// Counted by conversation, not by comment: five replies arguing one
    /// point are one thing to deal with, and "5" beside a file name would
    /// send somebody looking for five of them. Both numbers are kept, and
    /// the tooltip says which is which.
    @Test("A file's badge counts conversations, and knows how many comments they hold")
    func counts() {
        let long = ReviewThread(
            id: "argument", path: "a.swift", line: 1, side: .new,
            isResolved: false, isOutdated: false,
            comments: (0..<5).map {
                IssueComment(
                    id: "c\($0)", author: "mira", avatarURL: nil, createdAt: .now, body: "no"
                )
            }
        )
        let counts = ReviewThreadPlacement.openCounts([long, thread("other", line: 2)])
        #expect(counts["a.swift"] == .init(conversations: 2, total: 2, comments: 6))
        #expect(counts["a.swift"]?.text == "2")
        #expect(counts["a.swift"]?.label == "2 open conversations, 6 comments")
    }

    /// Resolved is settled, so it is not open -- but the diff still draws
    /// it, folded to a line. A list that left it out entirely said 1 beside
    /// a file showing two conversations, which is the mismatch this pair of
    /// numbers exists to close.
    @Test("Resolved conversations are not open, but they are still there")
    func resolvedCountsTowardsTheTotal() {
        let counts = ReviewThreadPlacement.openCounts([
            thread("done", line: 1, resolved: true),
            thread("open", line: 2),
        ])
        #expect(counts["a.swift"]?.conversations == 1)
        #expect(counts["a.swift"]?.total == 2)
        #expect(counts["a.swift"]?.text == "1/2")
        #expect(counts["a.swift"]?.label == "1 open conversation of 2, 1 comment")

        // A file whose conversations are all settled says so rather than
        // saying nothing: the diff draws them, and the list has to agree.
        let settled = ReviewThreadPlacement.openCounts(
            [thread("done", line: 1, resolved: true)]
        )
        #expect(settled["a.swift"]?.text == "0/1")
    }

    /// GitHub cannot place them any more, so they sit at the file's header
    /// rather than in its patch -- but unresolved is unresolved, and a file
    /// whose entry said nothing is a file nobody opens again.
    @Test("An outdated conversation still counts as open")
    func outdatedCounts() {
        let counts = ReviewThreadPlacement.openCounts([
            thread("stale", line: nil, outdated: true)
        ])
        #expect(counts["a.swift"]?.conversations == 1)
    }

    @Test("One conversation reads as one, not as 1 conversations")
    func singular() {
        #expect(
            ReviewThreadPlacement.OpenComments(conversations: 1, total: 1, comments: 1).label
                == "1 open conversation, 1 comment"
        )
    }

    /// Matched on the file's line numbers, not on a position in the patch:
    /// GitHub counts in the file, the patch counts in itself.
    @Test("A thread hangs on the line its side numbers")
    func matching() {
        let threads = [thread("new", line: 20), thread("old", line: 11, side: .old)]
        let place = DiffLineNumber(old: 11, new: 20)
        #expect(ReviewThreadPlacement.on(place, from: threads).map(\.id).sorted() == ["new", "old"])
        // The same numbers on the wrong sides catch nothing.
        #expect(ReviewThreadPlacement.on(
            DiffLineNumber(old: 20, new: 11), from: threads
        ).isEmpty)
    }
}

@Suite("Cutting the patch around the conversations")
struct ReviewThreadAnchorTests {
    private func thread(_ id: String, line: Int) -> ReviewThread {
        ReviewThread(
            id: id, path: "a.swift", line: line, side: .new,
            isResolved: false, isOutdated: false,
            comments: [IssueComment(
                id: "c-\(id)", author: "mira", avatarURL: nil, createdAt: .now, body: "hm"
            )]
        )
    }

    /// The patch counts its own lines; GitHub counts the file's. A thread
    /// on new line 21 belongs to whichever patch line carries that number.
    @Test("A thread lands on the patch line that carries its number")
    func unified() {
        let patch = "@@ -10,2 +20,2 @@\n context\n+added"
        let anchors = ReviewThreadAnchors.unified(
            numbers: DiffLineNumbers.read(patch), threads: [thread("t", line: 21)]
        )
        #expect(anchors.keys.sorted() == [2])
    }

    /// Two columns pair lines up, so a row can carry a number from each
    /// file and a thread may hang off either side of it.
    @Test("In two columns a thread hangs off whichever side names its line")
    func sideBySide() {
        let rows = DiffSideBySide.rows(
            of: "@@ -1,1 +1,1 @@\n-    $id = $row['id'];\n+    $id = $row['login'];"
        )
        let onNew = ReviewThreadAnchors.sideBySide(rows: rows, threads: [thread("t", line: 1)])
        #expect(onNew.keys.sorted() == [1])
    }
}


/// A conversation the list counts has to be drawn somewhere.
@MainActor
@Suite("Conversations the patch cannot hold")
struct StrandedThreadTests {
    private func thread(
        _ id: String, line: Int?, side: ReviewThread.Side = .new, outdated: Bool = false
    ) -> ReviewThread {
        ReviewThread(
            id: id, path: "a.swift", line: line, side: side,
            isResolved: false, isOutdated: outdated,
            comments: [
                IssueComment(
                    id: "c-\(id)", author: "mira", avatarURL: nil,
                    createdAt: .now, body: "look here"
                ),
            ]
        )
    }

    /// Two hunks, so the file has lines 10-11 and 40-41 and nothing else.
    private let patch = """
    @@ -10,2 +10,2 @@ class Thing
    -was
    +is
    @@ -40,2 +40,2 @@ class Thing
    -also was
    +also is
    """

    @Test("A conversation on a line the patch carries is drawn in it")
    func inside() {
        // Line 40 of the new file, not 41: the second hunk's removal
        // belongs to the old file only, so the new side does not advance.
        let threads = [thread("a", line: 10), thread("b", line: 40)]
        let placed = ReviewThreadPlacement.placed(threads, in: "a.swift", patch: patch)
        #expect(placed.map(\.id) == ["a", "b"])
        #expect(ReviewThreadPlacement.stranded(threads, in: "a.swift", patch: patch).isEmpty)
    }

    /// A review of a large file arrives with the hunks GitHub chose to
    /// send. A remark on a line outside them has no row to hang on, and
    /// handed to the view it was passed over in silence -- counted in the
    /// list and drawn nowhere.
    @Test("A conversation on a line the patch does not carry is not lost")
    func outside() {
        let threads = [thread("far", line: 900)]
        #expect(ReviewThreadPlacement.placed(threads, in: "a.swift", patch: patch).isEmpty)
        #expect(
            ReviewThreadPlacement.stranded(threads, in: "a.swift", patch: patch).map(\.id)
                == ["far"]
        )
    }

    /// Only the ones with no number at all are stranded now. An outdated
    /// thread on a line the patch carries is drawn on it; one with just an
    /// original line is drawn near it.
    @Test("Only a conversation with no line at all is stranded")
    func outdatedAndUnplaced() {
        let threads = [thread("stale", line: 10, outdated: true), thread("nowhere", line: nil)]
        #expect(
            ReviewThreadPlacement.placed(threads, in: "a.swift", patch: patch).map(\.id)
                == ["stale"]
        )
        #expect(
            ReviewThreadPlacement.stranded(threads, in: "a.swift", patch: patch).map(\.id)
                == ["nowhere"]
        )
    }

    /// The two sides are counted separately: line 10 of the old file and
    /// line 10 of the new one are different lines.
    @Test("A side the patch does not carry is not a match")
    func sides() {
        let onOld = [thread("old", line: 10, side: .old)]
        #expect(ReviewThreadPlacement.placed(onOld, in: "a.swift", patch: patch).map(\.id)
            == ["old"])

        let beyondOld = [thread("old", line: 900, side: .old)]
        #expect(ReviewThreadPlacement.placed(beyondOld, in: "a.swift", patch: patch).isEmpty)
    }

    /// Every conversation is either drawn in the patch or gathered at the
    /// header. Nothing counted may fall between the two.
    @Test("Placed and stranded together are all of them")
    func nothingFallsThrough() {
        let threads = [
            thread("a", line: 10), thread("far", line: 900),
            thread("stale", line: 11, outdated: true), thread("nowhere", line: nil),
        ]
        let placed = ReviewThreadPlacement.placed(threads, in: "a.swift", patch: patch)
        let stranded = ReviewThreadPlacement.stranded(threads, in: "a.swift", patch: patch)

        #expect(placed.count + stranded.count == threads.count)
        #expect(Set(placed.map(\.id)).isDisjoint(with: Set(stranded.map(\.id))))
    }
}

/// The rule down a thread's left edge is the whole of what tells one state
/// from another now that the box around it is gone, so what colour it takes
/// is worth holding still.
@Suite("The colour a conversation is drawn in")
@MainActor
struct ThreadTintTests {
    private func thread(resolved: Bool, outdated: Bool) -> ReviewThread {
        ReviewThread(
            id: "t", path: "a.swift", line: 1, side: .new,
            isResolved: resolved, isOutdated: outdated,
            comments: [
                IssueComment(
                    id: "c", author: "mira", avatarURL: nil,
                    createdAt: .now, body: "look here"
                ),
            ]
        )
    }

    @Test("An open conversation, one that is done, and one about code that has gone")
    func threeStates() {
        #expect(thread(resolved: false, outdated: false).tint == Ink.blue)
        #expect(thread(resolved: true, outdated: false).tint == Ink.gray)
        #expect(thread(resolved: false, outdated: true).tint == Ink.orange)
    }

    @Test("Outdated outranks resolved, because it is the older fact about it")
    func outdatedWins() {
        #expect(thread(resolved: true, outdated: true).tint == Ink.orange)
    }

    @Test("No two states share a colour")
    func allDifferent() {
        let tints = [
            thread(resolved: false, outdated: false).tint,
            thread(resolved: true, outdated: false).tint,
            thread(resolved: false, outdated: true).tint,
        ]
        #expect(Set(tints).count == 3)
    }
}

/// What happens to a conversation GitHub will no longer give a line for,
/// which is most of the ones anybody ever answered: the code was changed,
/// and changing it is what loses the line.
@Suite("A conversation that has lost its line")
struct AdriftThreadTests {
    private func adrift(
        _ id: String, originalLine: Int?, side: ReviewThread.Side = .new, hunk: String? = nil
    ) -> ReviewThread {
        ReviewThread(
            id: id, path: "a.swift", line: nil, side: side,
            isResolved: true, isOutdated: true,
            comments: [
                IssueComment(
                    id: "c-\(id)", author: "mira", avatarURL: nil,
                    createdAt: .now, body: "look here"
                ),
            ],
            originalLine: originalLine,
            hunk: hunk
        )
    }

    private let rows = [
        DiffLineNumber(old: nil, new: 4),
        DiffLineNumber(old: nil, new: 8),
        DiffLineNumber(old: nil, new: 12),
    ]

    @Test("It lands after the last line at or before the one it was written on")
    func lands() {
        let found = ReviewThreadPlacement.near([adrift("t", originalLine: 10)], over: rows)
        #expect(found.keys.sorted() == [1])
        #expect(found[1]?.map(\.id) == ["t"])
    }

    @Test("Exactly on a line it is still that line, not the one after")
    func exactly() {
        let found = ReviewThreadPlacement.near([adrift("t", originalLine: 8)], over: rows)
        #expect(found.keys.sorted() == [1])
    }

    @Test("Written above everything the patch shows, it goes to the top")
    func above() {
        let found = ReviewThreadPlacement.near([adrift("t", originalLine: 2)], over: rows)
        #expect(found.keys.sorted() == [0])
    }

    @Test("A remark on the old file is matched against the old numbers")
    func otherSide() {
        let places = [DiffLineNumber(old: 3, new: nil), DiffLineNumber(old: 9, new: nil)]
        let found = ReviewThreadPlacement.near(
            [adrift("t", originalLine: 20, side: .old)], over: places
        )
        #expect(found.keys.sorted() == [1])
    }

    @Test("A patch with no lines gets nothing put in it")
    func nowhereToPutIt() {
        #expect(ReviewThreadPlacement.near([adrift("t", originalLine: 5)], over: []).isEmpty)
    }

    @Test("One that still has a line of its own is not moved near anything")
    func notAdrift() {
        let onALine = ReviewThread(
            id: "t", path: "a.swift", line: 8, side: .new,
            isResolved: false, isOutdated: true,
            comments: [
                IssueComment(
                    id: "c", author: "mira", avatarURL: nil, createdAt: .now, body: "x"
                ),
            ],
            originalLine: 2
        )
        #expect(!onALine.isAdrift)
        #expect(ReviewThreadPlacement.near([onALine], over: rows).isEmpty)
    }

    @Test("The code it carries is the tail of the hunk, without the header")
    func context() {
        let thread = adrift(
            "t", originalLine: 9,
            hunk: "@@ -1,6 +1,6 @@\n a\n b\n c\n-d\n+e"
        )
        #expect(thread.context() == [" b", " c", "-d", "+e"])
        #expect(thread.context(limit: 2) == ["-d", "+e"])
    }

    @Test("No hunk, nothing to draw")
    func noContext() {
        #expect(adrift("t", originalLine: 9).context().isEmpty)
        #expect(adrift("t", originalLine: 9, hunk: "").context().isEmpty)
    }
}

/// Putting the settled conversations away, one file at a time.
@Suite("What a file shows when the settled ones are put away")
struct SettledThreadTests {
    private func thread(
        _ id: String, path: String = "a.swift", resolved: Bool, outdated: Bool = false
    ) -> ReviewThread {
        ReviewThread(
            id: id, path: path, line: 5, side: .new,
            isResolved: resolved, isOutdated: outdated,
            comments: [
                IssueComment(
                    id: "c-\(id)", author: "mira", avatarURL: nil,
                    createdAt: .now, body: "look here"
                ),
            ]
        )
    }

    private var threads: [ReviewThread] {
        [
            thread("open", resolved: false),
            thread("done", resolved: true),
            thread("stale", resolved: false, outdated: true),
            thread("both", resolved: true, outdated: true),
            thread("elsewhere", path: "b.swift", resolved: true),
        ]
    }

    /// It is the header of every card at the margin now, so it has to be
    /// true of an open conversation as well. It used to say "resolved"
    /// about anything that was not outdated, which nothing noticed while
    /// only settled threads ever showed it.
    @Test("The summary names the state it is actually in")
    func summarySpeaksPlainly() {
        func thread(resolved: Bool, outdated: Bool) -> ReviewThread {
            ReviewThread(
                id: "t", path: "a.swift", line: 1, side: .new,
                isResolved: resolved, isOutdated: outdated,
                comments: [
                    IssueComment(
                        id: "c", author: "a", avatarURL: nil,
                        createdAt: .now, body: "x"
                    )
                ]
            )
        }
        #expect(thread(resolved: false, outdated: false).summary == "1 comment")
        #expect(thread(resolved: true, outdated: false).summary == "1 comment, resolved")
        #expect(thread(resolved: false, outdated: true).summary == "1 comment, outdated")
    }

    @Test("Everything of that file, and nothing of another")
    func inFile() {
        let shown = ReviewThreadPlacement.inFile(threads, path: "a.swift")
        #expect(shown.map(\.id) == ["open", "done", "stale", "both"])
    }

    /// The settled ones are drawn as well, shut, where they were
    /// written. There was a control that hid them a file at a time;
    /// taking it away is what this guards. A diff that leaves out the
    /// answered questions answers "why is this like this?" with nothing.
    @Test("A settled conversation is still drawn")
    func settledIsShown() {
        let shown = ReviewThreadPlacement.inFile(threads, path: "a.swift")
        #expect(shown.contains { $0.id == "done" })
        #expect(shown.contains { $0.id == "both" })
    }

    /// Worth stating out loud: a remark about code that has since been
    /// rewritten and that nobody answered is still somebody's open
    /// question. It only looks like history.
    @Test("An outdated conversation nobody answered is not settled")
    func outdatedIsNotSettled() {
        let stale = threads.first { $0.id == "stale" }
        #expect(stale?.isResolved == false)
        #expect(stale?.isOutdated == true)
    }
}

/// What a collapsed conversation says about itself. The count alone is
/// the same sentence on every thread in a file, so telling two of them
/// apart meant opening both.
@Suite("The line a shut conversation leaves behind")
struct ReviewThreadPreviewTests {
    private func thread(_ bodies: [String], resolved: Bool = true) -> ReviewThread {
        ReviewThread(
            id: "t", path: "a.php", line: 4, side: .new,
            isResolved: resolved, isOutdated: false,
            comments: bodies.enumerated().map { index, body in
                IssueComment(
                    id: "c\(index)", author: "mira", avatarURL: nil,
                    createdAt: .now, body: body
                )
            }
        )
    }

    /// The opening remark, not the last one: the last on a settled thread
    /// is usually somebody agreeing, and "Done" says nothing about what.
    @Test("The preview is what the conversation opened with")
    func opening() {
        let thread = self.thread([
            "`strcasecmp` on a login is right, but this will also match a renamed account.",
            "Done.",
        ])
        #expect(
            thread.preview
                == "strcasecmp on a login is right, but this will also match a renamed account."
        )
    }

    /// A badge is a picture of a word. In a one-line preview the word is
    /// the useful part and the picture is a hundred characters of URL.
    @Test("A conventional badge is spelled out rather than shown as markdown")
    func badge() {
        let body = ConventionalComment.badge(label: "issue", decoration: "blocking")
            + "The lock is not held for the whole write."
        #expect(
            thread([body]).preview
                == "issue (blocking): The lock is not held for the whole write."
        )
    }

    /// The one-line preview steps over pictures, so a remark whose whole
    /// point was a screenshot read as a remark about nothing.
    /// Which is how the browser extension writes one, and how most of
    /// the remarks in a review actually arrive: the badge on its own
    /// line, the sentence below it. The line stopped at the badge, so
    /// every conventional remark in a file read the same.
    @Test("A badge on its own line keeps the sentence under it")
    func badgeAboveTheWords() {
        let body = ConventionalComment.badge(label: "thought", decoration: "non-blocking")
            + "\n\nHier ist jetzt wieder eine andere Schreibweise."
        #expect(
            thread([body]).preview
                == "thought (non-blocking): Hier ist jetzt wieder eine andere Schreibweise."
        )
    }

    @Test("A remark that is only a badge still says the word")
    func badgeAlone() {
        let body = ConventionalComment.badge(label: "praise")
        #expect(thread([body]).preview == "praise")
    }

    @Test("A picture in the opening remark is offered beside the line")
    func picture() {
        let shot = thread(["Looks wrong here:\n\n![shot](https://example.com/a.png)"])
        #expect(shot.previewPicture?.url.absoluteString == "https://example.com/a.png")
        #expect(shot.preview == "Looks wrong here:")

        // A badge is a picture of a word, and the line beside it already
        // says that word.
        let badge = thread([
            ConventionalComment.badge(label: "issue", decoration: "blocking")
                + "The lock is not held for the whole write.",
        ])
        #expect(badge.previewPicture?.url == nil)
    }

    @Test("A conversation with nothing in it previews nothing")
    func empty() {
        let bare = ReviewThread(
            id: "t", path: "a.php", line: 4, side: .new,
            isResolved: true, isOutdated: false, comments: []
        )
        #expect(bare.preview.isEmpty)
    }

    /// Long enough to say what it was about, short enough for one line.
    @Test("A long opening remark is cut on a word")
    func shortened() {
        let long = String(repeating: "word ", count: 60)
        let preview = thread([long]).preview
        #expect(preview.count <= 121)
        #expect(preview.hasSuffix("\u{2026}"))
    }
}

@MainActor
@Suite("Conversations on a file the pull request renamed")
struct RenamedFileThreadTests {
    private func thread(_ id: String, path: String, line: Int) -> ReviewThread {
        ReviewThread(
            id: id, path: path, line: line, side: .old,
            isResolved: false, isOutdated: false,
            comments: [IssueComment(
                id: "c-\(id)", author: "mira", avatarURL: nil,
                createdAt: .now, body: "why do these go?"
            )]
        )
    }

    private let patch = """
    @@ -16,3 +16,1 @@ class Thing
    -    #[Module('thing')]
    -    #[ModuleId('_thing_id_')]
    +    #[Module('thing')]
    """

    private func files(renamed: Bool = true) -> [ChangedFile] {
        [ChangedFile(
            path: "src/New/Thing.php",
            additions: 1, deletions: 2,
            change: renamed ? .renamed : .modified,
            patch: patch,
            previousPath: renamed ? "src/Old/Thing.php" : nil
        )]
    }

    /// The defect itself: GitHub files a remark on a removed line under
    /// the name the file had before the move, and every comparison in
    /// the diff is against the name it has now.
    @Test("A remark filed under the old name is drawn under the new one")
    func followed() {
        let threads = ReviewThreadPlacement.underCurrentNames(
            [thread("a", path: "src/Old/Thing.php", line: 17)], in: files()
        )
        #expect(threads.map(\.path) == ["src/New/Thing.php"])
        #expect(
            ReviewThreadPlacement.placed(
                threads, in: "src/New/Thing.php", patch: patch
            ).map(\.id) == ["a"]
        )
    }

    @Test("Without the rename it is drawn nowhere at all")
    func unfollowed() {
        let threads = [thread("a", path: "src/Old/Thing.php", line: 17)]
        #expect(
            ReviewThreadPlacement.placed(
                threads, in: "src/New/Thing.php", patch: patch
            ).isEmpty
        )
        #expect(
            ReviewThreadPlacement.stranded(
                threads, in: "src/New/Thing.php", patch: patch
            ).isEmpty
        )
        #expect(ReviewThreadPlacement.openCounts(threads)["src/New/Thing.php"] == nil)
    }

    /// A pull request that deletes one file and renames another into its
    /// place: the deleted file's remarks are its own.
    @Test("A thread already on a path the diff draws is left where it is")
    func standing() {
        let files = files() + [ChangedFile(
            path: "src/Old/Thing.php", additions: 0, deletions: 4,
            change: .removed, patch: patch
        )]
        let threads = ReviewThreadPlacement.underCurrentNames(
            [thread("a", path: "src/Old/Thing.php", line: 17)], in: files
        )
        #expect(threads.map(\.path) == ["src/Old/Thing.php"])
    }

    @Test("A diff that moved nothing hands back what it was given")
    func untouched() {
        let threads = [thread("a", path: "src/New/Thing.php", line: 17)]
        #expect(
            ReviewThreadPlacement.underCurrentNames(threads, in: files(renamed: false))
                == threads
        )
    }

    /// The header reads its numbers off the pull request and the diff
    /// counts its own, so a sample whose two disagree shows a bug that
    /// is only in the sample. Adding the renamed file is what made them
    /// disagree once already.
    @Test("The sample's header and its diff count the same review")
    func counted() {
        let files = SampleData.changedFiles()
        let detail = SampleData.detail()
        #expect(detail.changedFiles == files.count)
        #expect(detail.additions == files.map(\.additions).reduce(0, +))
        #expect(detail.deletions == files.map(\.deletions).reduce(0, +))
        #expect(detail.reviewConversations == SampleData.reviewThreads().count)
    }

    /// So the whole of it can be seen in `--sample`, without a token and
    /// without a pull request that happens to have been refactored.
    @Test("The sample review carries one, and the diff places it")
    func sample() throws {
        let files = SampleData.changedFiles()
        let moved = try #require(files.first { $0.previousPath != nil })
        let threads = ReviewThreadPlacement.underCurrentNames(
            SampleData.reviewThreads(), in: files
        )
        let patch = try #require(moved.patch)
        #expect(
            ReviewThreadPlacement.placed(threads, in: moved.path, patch: patch)
                .map(\.id) == ["thread-4"]
        )
        #expect(ReviewThreadPlacement.openCounts(threads)[moved.path]?.total == 1)
    }
}

/// The index of every conversation on the diff, which is what makes the
/// conversation page a way into a review of forty files rather than a
/// page about two of them.
@Suite("An index of the conversations")
struct ConversationIndexTests {
    private func thread(
        _ id: String, path: String, line: Int?, resolved: Bool = false
    ) -> ReviewThread {
        ReviewThread(
            id: id, path: path, line: line, side: .new,
            isResolved: resolved, isOutdated: false,
            comments: [
                IssueComment(
                    id: id + "-c", author: "arun", avatarURL: nil,
                    createdAt: .distantPast, body: "Worth a lookup by id?"
                )
            ]
        )
    }

    /// The review being written is listed on the same page, so a review
    /// of forty files does not hide its own remarks in forty places.
    @Test("Remarks not sent yet group by file, and by line inside one")
    func drafts() {
        let groups = ConversationIndex.files(of: [
            DraftComment(path: "src/B.php", line: 40, body: "later"),
            DraftComment(path: "src/A.php", line: 7, body: "other file"),
            DraftComment(path: "src/B.php", line: 4, body: "earlier"),
        ])
        #expect(groups.map(\.path) == ["src/B.php", "src/A.php"])
        #expect(groups.first?.drafts.map(\.body) == ["earlier", "later"])
    }

    /// Files in the order the conversations arrive, which is the order
    /// the diff puts them in -- not alphabetical, which would send a
    /// reader back and forth through the review.
    @Test("Conversations are grouped by file, in the diff's order")
    func grouped() {
        let groups = ConversationIndex.files(of: [
            thread("1", path: "src/B.php", line: 4),
            thread("2", path: "src/A.php", line: 9),
            thread("3", path: "src/B.php", line: 20),
        ])

        #expect(groups.map(\.path) == ["src/B.php", "src/A.php"])
        #expect(groups.first?.threads.map(\.id) == ["1", "3"])
    }

    /// A settled conversation is a question that has been answered; an
    /// open one is the reason the list is being read.
    @Test("Open conversations come before settled ones")
    func openFirst() {
        let sorted = ConversationIndex.sorted([
            thread("settled-early", path: "a", line: 2, resolved: true),
            thread("open-late", path: "a", line: 40),
            thread("open-early", path: "a", line: 8),
        ])

        #expect(sorted.map(\.id) == ["open-early", "open-late", "settled-early"])
    }

    /// A thread GitHub no longer places has no line to sort on. It goes
    /// last of its kind rather than first, where a nil read as nought
    /// would have put it.
    @Test("A conversation with no line left sorts to the end")
    func unplaced() {
        let sorted = ConversationIndex.sorted([
            thread("adrift", path: "a", line: nil),
            thread("placed", path: "a", line: 12),
        ])

        #expect(sorted.map(\.id) == ["placed", "adrift"])
    }
}

/// The rule a line wears because a conversation hangs off it.
@MainActor
@Suite("The colour of a line that carries conversations")
struct ThreadSpineTests {
    private func thread(resolved: Bool = false, outdated: Bool = false) -> ReviewThread {
        ReviewThread(
            id: UUID().uuidString, path: "a.swift", line: 1, side: .new,
            isResolved: resolved, isOutdated: outdated,
            comments: [IssueComment(
                id: UUID().uuidString, author: "mira", avatarURL: nil,
                createdAt: .now, body: "hm"
            )]
        )
    }

    /// A line with a settled conversation and an open one is a line with
    /// work left on it. Grey there would say the opposite, which is the
    /// whole failure this mark exists to prevent.
    @Test("One conversation still wanting something colours the line")
    func unsettledWins() {
        #expect(
            ReviewThread.tint(of: [thread(resolved: true), thread()])
                == Ink.blue
        )
    }

    @Test("All settled, and the line is as quiet as they are")
    func allSettled() {
        #expect(ReviewThread.tint(of: [thread(resolved: true)]) == Ink.gray)
    }

    @Test("An outdated conversation keeps its own colour")
    func outdated() {
        #expect(ReviewThread.tint(of: [thread(outdated: true)]) == Ink.orange)
        // But one that still wants an answer about code that is still
        // there is what the line is about.
        #expect(ReviewThread.tint(of: [thread(outdated: true), thread()]) == Ink.blue)
    }

    /// The order GitHub hands conversations back in is not a judgement,
    /// and a rule that read the first of them would have made it one.
    @Test("The order they arrive in changes nothing")
    func order() {
        let pair = [thread(resolved: true), thread()]
        #expect(ReviewThread.tint(of: pair) == ReviewThread.tint(of: pair.reversed()))
    }

    /// One conversation on a line is the common case, and the line must
    /// not say something other than the conversation under it.
    @Test("A line with one conversation wears that conversation's colour")
    func single() {
        for one in [
            thread(), thread(resolved: true), thread(outdated: true),
            thread(resolved: true, outdated: true),
        ] {
            #expect(ReviewThread.tint(of: [one]) == one.tint)
        }
    }

    @Test("No conversation, no claim")
    func none() {
        #expect(ReviewThread.tint(of: []) == Ink.gray)
    }
}
