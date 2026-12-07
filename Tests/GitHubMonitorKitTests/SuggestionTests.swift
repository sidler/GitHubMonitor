import Foundation
import Testing

@testable import GitHubMonitorKit

/// A change written as the code it would be.
@Suite("Offering a change rather than describing one")
struct SuggestionTests {
    @Test("The lines come back fenced, in order")
    func block() {
        #expect(
            Suggestion.block(from: ["    guard let x else {", "        return", "    }"])
                == """
                ```suggestion
                    guard let x else {
                        return
                    }
                ```
                """
        )
    }

    /// Three backticks end a block at the first line of code that opens
    /// with three of its own -- in a diff of markdown, or of a file full
    /// of doc comments, that is not rare. The failure is silent: GitHub
    /// shows half a suggestion and the rest as prose.
    @Test("The fence grows past any backticks in the code")
    func fenced() {
        let written = Suggestion.block(from: ["```swift", "let x = 1", "```"])
        #expect(written.hasPrefix("````suggestion\n"))
        #expect(written.hasSuffix("\n````"))
        // And the code inside is untouched.
        #expect(written.contains("\n```swift\n"))
    }

    @Test("A longer fence inside grows it further")
    func longerFence() {
        #expect(Suggestion.block(from: ["`````"]).hasPrefix("``````suggestion"))
        // Indented backticks still close a fence, so they still count.
        #expect(Suggestion.block(from: ["   ````"]).hasPrefix("`````suggestion"))
    }

    @Test("An empty block is still a block")
    func empty() {
        #expect(Suggestion.block(from: []) == "```suggestion\n```")
    }

    @Test("A body is asked whether it already carries one")
    func alreadyThere() {
        #expect(Suggestion.isIn(Suggestion.block(from: ["x"])))
        #expect(Suggestion.isIn("Looks off.\n\n```suggestion\nx\n```"))
        #expect(!Suggestion.isIn("Looks off.\n\n```swift\nx\n```"))
        #expect(!Suggestion.isIn("Looks off."))
    }

    /// A suggestion replaces lines in the file as it will be, and the
    /// left-hand side is the file as it was. GitHub refuses the rest --
    /// and refuses them when the review is sent, not when the block is
    /// written.
    @Test("Only the right-hand side can be suggested on")
    func side() {
        #expect(Suggestion.isPossible(on: .new))
        #expect(!Suggestion.isPossible(on: .old))
    }
}

/// A remark about more than one line.
@Suite("Remarks about a block of lines")
struct BlockRemarkTests {
    @Test("A block knows its first line and its last")
    func lines() {
        let block = DraftComment(path: "a.php", line: 18, startLine: 12, body: "x")
        #expect(block.isBlock)
        #expect(block.lines == 12...18)
        #expect(block.startLine == 12)
    }

    /// Every reader of this would otherwise have to ask whether a start
    /// that equals the end means a block or not.
    @Test("A block of one is a line")
    func blockOfOne() {
        let one = DraftComment(path: "a.php", line: 12, startLine: 12, body: "x")
        #expect(!one.isBlock)
        #expect(one.startLine == nil)
        #expect(one.lines == 12...12)
    }

    /// GitHub anchors a block at its last line and carries the first as
    /// `startLine`, with `startSide` beside it -- a block that begins on
    /// one side and ends on the other is a shape it accepts, so omitting
    /// the side on a block is an error rather than a default.
    @Test("A block is sent as GitHub's own shape, a single line as it always was")
    func sent() {
        let sent = ApprovalQuery.threads(from: [
            DraftComment(path: "a.php", line: 18, startLine: 12, body: "the block"),
            DraftComment(path: "b.php", line: 4, body: "one line"),
            DraftComment(path: "c.php", line: 9, startLine: 7, side: .old, body: "the old side"),
        ])
        #expect(sent[0]["line"] as? Int == 18)
        #expect(sent[0]["startLine"] as? Int == 12)
        #expect(sent[0]["startSide"] as? String == "RIGHT")
        #expect(sent[0]["side"] as? String == "RIGHT")

        #expect(sent[1]["line"] as? Int == 4)
        #expect(sent[1]["startLine"] == nil)
        #expect(sent[1]["startSide"] == nil)

        #expect(sent[2]["startSide"] as? String == "LEFT")
    }

    /// An old draft, written before blocks existed, has no `startLine`
    /// in its file -- and must read as the single-line remark it is
    /// rather than throwing the whole review away.
    @Test("A draft written before blocks existed still reads")
    func oldDraft() throws {
        let written = """
            {"schema":1,"pullRequestID":"PR_1","commit":"abc","body":"","conversation":"",
             "comments":[{"id":"\(UUID().uuidString)","path":"a.php","line":4,
             "side":"new","body":"older","writtenAt":0}]}
            """
        let read = try JSONDecoder().decode(ReviewDraft.self, from: Data(written.utf8))
        #expect(read.comments.first?.line == 4)
        #expect(read.comments.first?.startLine == nil)
        #expect(read.comments.first?.isBlock == false)
    }
}
