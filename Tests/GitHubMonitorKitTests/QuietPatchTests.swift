import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Hiding changes in white space")
struct QuietPatchTests {
    @Test("A line that only moved sideways is no change, and keeps its number")
    func indentation() {
        let patch = """
        @@ -1,4 +1,5 @@
         start
        -one
        -two
        +if (x) {
        +    one
        +    two2
         end
        """
        let quiet = QuietPatch.quietened(patch)
        #expect(quiet == """
        @@ -1,4 +1,5 @@
         start
        +if (x) {
             one
        -two
        +    two2
         end
        """)
        let before = Set(DiffLineNumbers.read(patch).compactMap(\.new))
        #expect(Set(DiffLineNumbers.read(quiet).compactMap(\.new)) == before)
        #expect(DiffLineNumbers.read(quiet).last?.old == 4)
        #expect(DiffLineNumbers.read(quiet).last?.new == 5)
    }

    @Test("White space inside a line stays a change")
    func inside() {
        let patch = "@@ -1 +1 @@\n-say(\"a  b\")\n+say(\"a b\")"
        #expect(QuietPatch.quietened(patch) == patch)
    }

    @Test("Where indentation has a meaning nothing is hidden", arguments: ["a/b.py", "x.yml", "Makefile"])
    func meaning(path: String) {
        let file = ChangedFile(
            path: path, additions: 1, deletions: 1, change: .modified, patch: "@@ -1 +1 @@\n-a\n+  a"
        )
        #expect(QuietPatch.quietened(file) == file)
    }

    @Test("The counts go with the lines")
    func counts() {
        let file = ChangedFile(
            path: "a.php", additions: 2, deletions: 1, change: .modified,
            patch: "@@ -1 +1,2 @@\n-a\n+  a\n+b"
        )
        let quiet = QuietPatch.quietened(file)
        #expect(quiet.additions == 1)
        #expect(quiet.deletions == 0)
    }
}

@Suite("Code that moved")
struct MovedCodeTests {
    private let block = ["let total = items.reduce(0)", "guard total > limit else { return }", "report(total, to: owner)"]

    private func file(_ path: String, _ patch: String) -> ChangedFile {
        ChangedFile(path: path, additions: 0, deletions: 0, change: .modified, patch: patch)
    }

    @Test("A block taken out of one file and put into another is found, indented or not")
    func moves() {
        let out = file("a.swift", "@@ -10,4 +10,1 @@\n x\n" + block.map { "-" + $0 }.joined(separator: "\n"))
        let into = file("b.swift", "@@ -1,1 +1,5 @@\n y\n+new()\n" + block.map { "+    " + $0 }.joined(separator: "\n"))
        let moved = MovedCode.find(in: [out, into])
        #expect(moved.end(of: DiffSpot(side: .new, number: 3), in: "b.swift")
            == .init(path: "a.swift", line: DiffSpot(side: .old, number: 11), opens: true))
        #expect(moved.end(of: DiffSpot(side: .old, number: 13), in: "a.swift")
            == .init(path: "b.swift", line: DiffSpot(side: .new, number: 5), opens: false))
        #expect(moved.end(of: DiffSpot(side: .new, number: 2), in: "b.swift") == nil)
    }

    @Test("Brackets are not a move, and neither are two lines")
    func coincidence() {
        let brackets = ["}", "}", "}", "}"]
        let patch = { (lines: [String], mark: String) in
            "@@ -1,9 +1,9 @@\n" + lines.map { mark + $0 }.joined(separator: "\n")
        }
        #expect(MovedCode.find(in: [file("a", patch(brackets, "-")), file("b", patch(brackets, "+"))]) == .none)
        let two = Array(block.prefix(2))
        #expect(MovedCode.find(in: [file("a", patch(two, "-")), file("b", patch(two, "+"))]) == .none)
    }

    @Test("One removal is the source of one addition")
    func once() {
        let out = file("a", "@@ -1,3 +0,0 @@\n" + block.map { "-" + $0 }.joined(separator: "\n"))
        let into = { (path: String) in
            self.file(path, "@@ -0,0 +1,3 @@\n" + self.block.map { "+" + $0 }.joined(separator: "\n"))
        }
        let moved = MovedCode.find(in: [out, into("b"), into("c")])
        #expect(moved.ends["b"]?.count == 3)
        #expect(moved.ends["c"] == nil)
    }
}
