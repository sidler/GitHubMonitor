import Foundation
import Testing

@testable import GitHubMonitorKit

/// What a first pass reads back, and what it refuses to read back.
///
/// The parsing is the part that can go wrong quietly: a remark on a line
/// the diff does not carry is one GitHub refuses when the whole review is
/// sent, which is the worst moment to find out.
@Suite("Reading back a first pass")
struct FirstPassTests {
    /// The shape `claude -p --output-format json` actually prints: an
    /// envelope whose `result` holds the answer as a string.
    private func output(_ answer: String, isError: Bool = false) -> Data {
        try! JSONSerialization.data(withJSONObject: [
            "type": "result",
            "subtype": isError ? "error" : "success",
            "is_error": isError,
            "result": answer,
        ])
    }

    private let lines: (String) -> Set<Int> = { path in
        path == "a.php" ? Set(10...20) : []
    }

    @Test("A remark on a line of the diff comes through with its word")
    func reads() throws {
        let found = try FirstPass.remarks(
            in: output(
                #"{"remarks":[{"path":"a.php","line":12,"label":"issue","body":"The lock."}]}"#
            ),
            lines: lines
        )
        #expect(found.count == 1)
        #expect(found.first?.path == "a.php")
        #expect(found.first?.line == 12)
        #expect(found.first?.label == "issue")
        #expect(found.first?.body == "The lock.")
    }

    /// GitHub refuses a remark on a line the diff does not carry, and it
    /// refuses it when the whole review is sent -- so a reading that
    /// invents one loses that remark here, not the review there.
    @Test("A line the diff does not carry is dropped, the rest kept")
    func dropsLinesNotInTheDiff() throws {
        let found = try FirstPass.remarks(
            in: output("""
                {"remarks":[
                  {"path":"a.php","line":4,"body":"before the hunk"},
                  {"path":"b.php","line":12,"body":"a file that is not here"},
                  {"path":"a.php","line":20,"body":"the last line of the hunk"}
                ]}
                """),
            lines: lines
        )
        #expect(found.map(\.body) == ["the last line of the hunk"])
    }

    /// Asked for bare JSON, answered in a fence often enough to be worth
    /// stepping over rather than failing on.
    @Test("A fenced answer is read anyway")
    func fenced() throws {
        let found = try FirstPass.remarks(
            in: output("""
                ```json
                {"remarks":[{"path":"a.php","line":11,"body":"Fenced."}]}
                ```
                """),
            lines: lines
        )
        #expect(found.map(\.body) == ["Fenced."])
    }

    @Test("More than the limit is cut to the limit")
    func capped() throws {
        let many = (10...20).map { #"{"path":"a.php","line":\#($0),"body":"remark \#($0)"}"# }
        let found = try FirstPass.remarks(
            in: output(#"{"remarks":[\#(many.joined(separator: ","))]}"#), lines: lines
        )
        #expect(found.count == FirstPass.most)
    }

    @Test("A remark with no words is not a remark")
    func empty() throws {
        let found = try FirstPass.remarks(
            in: output(#"{"remarks":[{"path":"a.php","line":11,"body":"  "}]}"#), lines: lines
        )
        #expect(found.isEmpty)
    }

    @Test("Nothing to say is an answer, not a failure")
    func nothing() throws {
        #expect(try FirstPass.remarks(in: output(#"{"remarks":[]}"#), lines: lines).isEmpty)
    }

    @Test("A run that failed says so rather than reading as empty")
    func failed() {
        #expect(throws: FirstPass.Failure.self) {
            try FirstPass.remarks(in: output("not signed in", isError: true), lines: lines)
        }
    }

    @Test("An answer that is not a list of remarks is refused")
    func prose() {
        #expect(throws: FirstPass.Failure.self) {
            try FirstPass.remarks(in: output("I had a look and it seems fine."), lines: lines)
        }
    }

    /// The diff goes in the prompt and nothing else does, so a file with
    /// no patch -- the conversation page, a binary -- must not arrive as
    /// an empty heading the reading then remarks on.
    @Test("The prompt carries the patches and names what did not fit")
    func prompt() {
        let text = FirstPass.prompt(
            for: [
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
        )
        #expect(text.contains("--- a.php"))
        #expect(text.contains("+one"))
        #expect(!text.contains("--- none.bin"))
        #expect(text.contains("were not read: big.php"))
    }

    /// The brief is the editable half; the shape the answer has to take
    /// is not, because a brief that could drop it would stop every pass
    /// working and say nothing about why.
    @Test("The brief is what Settings changes, and the shape travels either way")
    func brief() {
        let files = [
            ChangedFile(
                path: "a.php", additions: 1, deletions: 0, change: .modified,
                patch: "@@ -1 +1,2 @@\n+one\n"
            )
        ]
        let german = FirstPass.prompt(for: files, brief: "Schreibe die Bemerkungen auf Deutsch.")
        #expect(german.contains("Schreibe die Bemerkungen auf Deutsch."))
        #expect(!german.contains("Write the remarks in English."))
        #expect(german.contains(#"{"remarks":[{"path""#))

        // Emptied, it falls back rather than sending a diff with no
        // instructions in front of it.
        let blank = FirstPass.prompt(for: files, brief: "   \n  ")
        #expect(blank.contains("Write the remarks in English."))
        #expect(blank.contains(#"{"remarks":[{"path""#))
    }

    /// Three layouts, because people keep their work in three ways --
    /// and one that must not match, because the wrong project's code is
    /// worse ground for a remark than no code at all.
    @Test("A checkout is found under the folder, by any of its three names")
    func checkouts() throws {
        let root = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("checkouts-\(UUID().uuidString)")
        let manager = FileManager.default
        try manager.createDirectory(
            at: root.appendingPathComponent("artemeon/core-ng"),
            withIntermediateDirectories: true
        )
        try manager.createDirectory(
            at: root.appendingPathComponent("githubmonitor"), withIntermediateDirectories: true
        )
        defer { try? manager.removeItem(at: root) }

        #expect(
            FirstPass.checkout(for: "artemeon/core-ng", under: root.path)?.lastPathComponent
                == "core-ng"
        )
        #expect(
            FirstPass.checkout(for: "sidler/githubmonitor", under: root.path)?.lastPathComponent
                == "githubmonitor"
        )
        // The folder itself, when it is that repository.
        let one = root.appendingPathComponent("githubmonitor").path
        #expect(FirstPass.checkout(for: "sidler/githubmonitor", under: one)?.path == one)
        // And not when it is a different one: a root that is one
        // checkout must not be handed to every other repository.
        #expect(FirstPass.checkout(for: "artemeon/core-ng", under: one) == nil)

        #expect(FirstPass.checkout(for: "sidler/nothing", under: root.path) == nil)
        #expect(FirstPass.checkout(for: "sidler/githubmonitor", under: "  ") == nil)
    }

    /// Said only when there is something to say it about: a reading told
    /// to look at a checkout that is not there looks for it anyway.
    @Test("The repository is offered to the reading only when there is one")
    func offersTheCode() {
        let files = [
            ChangedFile(
                path: "a.php", additions: 1, deletions: 0, change: .modified,
                patch: "@@ -1 +1,2 @@\n+one\n"
            )
        ]
        #expect(!FirstPass.prompt(for: files).contains("checked out in the current"))
        #expect(FirstPass.prompt(for: files, hasCheckout: true)
            .contains("checked out in the current"))
    }

    @Test("Claude Code is looked for where it is installed")
    func finds() {
        #expect(FirstPass.executable(in: ["/no/such/claude"], path: nil) == nil)
        #expect(FirstPass.executable(in: ["/bin/sh"], path: nil)?.path == "/bin/sh")
        // The usual places, then whatever PATH says.
        #expect(FirstPass.executable(in: [], path: "/no/such:/bin")?.path == "/bin/claude"
            || FirstPass.executable(in: [], path: "/no/such:/bin") == nil)
    }
}
