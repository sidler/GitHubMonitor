import Foundation
import Testing

@testable import GitHubMonitorKit

/// What any reading hands Claude Code and reads back from it.
///
/// The parsing is the part that can go wrong quietly: a remark on a line
/// the diff does not carry is one GitHub refuses when the whole review is
/// sent, which is the worst moment to find out. Read through
/// `FullReview.outcome`, which is where the app reads it.
@Suite("Handing Claude Code a diff and reading back what it says")
struct ClaudeCodeTests {
    /// The shape `claude -p --output-format json` prints: an envelope
    /// whose `result` holds the answer as a string.
    private func output(_ answer: String) -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "type": "result", "subtype": "success", "is_error": false, "result": answer,
        ])
    }

    private let lines: (String) -> Set<Int> = { path in
        path == "a.php" ? Set(10...20) : []
    }

    /// GitHub refuses a remark on a line the diff does not carry, and it
    /// refuses it when the whole review is sent -- so a reading that
    /// invents one loses that remark here, not the review there.
    @Test("A line or a file the diff does not carry is dropped, the rest kept")
    func dropsWhatIsNotInTheDiff() throws {
        let outcome = try FullReview.outcome(
            in: output("""
                {"remarks":[
                  {"path":"a.php","line":4,"body":"before the hunk"},
                  {"path":"b.php","line":12,"body":"a file that is not here"},
                  {"path":"a.php","line":20,"label":"issue","body":"the last line of the hunk"}
                ]}
                """),
            lines: lines
        )
        #expect(outcome.remarks.map(\.body) == ["the last line of the hunk"])
        #expect(outcome.remarks.first?.label == "issue")
    }

    /// Asked for bare JSON, answered in a fence often enough to be worth
    /// stepping over rather than failing on.
    @Test("A fenced answer is read anyway")
    func fenced() throws {
        let outcome = try FullReview.outcome(
            in: output("""
                ```json
                {"remarks":[{"path":"a.php","line":11,"body":"Fenced."}]}
                ```
                """),
            lines: lines
        )
        #expect(outcome.remarks.map(\.body) == ["Fenced."])
    }

    @Test("A remark with no words is not a remark")
    func empty() throws {
        let outcome = try FullReview.outcome(
            in: output(#"{"remarks":[{"path":"a.php","line":11,"body":"  "}]}"#), lines: lines
        )
        #expect(outcome.remarks.isEmpty)
    }

    /// The diff goes in the prompt, so a file with no patch -- the
    /// conversation page, a binary -- must not arrive as an empty heading
    /// the reading then remarks on, and what did not fit is said.
    @Test("The patches are handed over, and what did not fit is named")
    func patches() {
        let text = ClaudeCode.patches(
            of: [
                ChangedFile(
                    path: "a.php", additions: 1, deletions: 0, change: .modified,
                    patch: "@@ -1 +1,2 @@\n+one\n"
                ),
                ChangedFile(
                    path: "big.php", additions: 9, deletions: 0, change: .modified,
                    patch: String(repeating: "+line\n", count: 200)
                ),
                ChangedFile(
                    path: "none.bin", additions: 0, deletions: 0, change: .modified, patch: nil
                ),
            ],
            budget: 100
        ).joined(separator: "\n")
        #expect(text.contains("--- a.php"))
        #expect(text.contains("+one"))
        #expect(!text.contains("--- none.bin"))
        #expect(text.contains("were not read: big.php"))
    }

    @Test("Claude Code is looked for where it is installed")
    func finds() {
        #expect(ClaudeCode.executable(in: ["/no/such/claude"], path: nil) == nil)
        #expect(ClaudeCode.executable(in: ["/bin/sh"], path: nil)?.path == "/bin/sh")
    }
}
