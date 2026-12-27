import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Back and forward through a diff")
struct JumpHistoryTests {
    private let a = DiffLanding(path: "a", line: DiffSpot(side: .new, number: 4))
    private let b = DiffLanding(path: "b")
    private let c = DiffLanding(path: "c", isWholeFile: true)

    @Test("Back goes to where the jump started, forward to where back was pressed")
    func roundTrip() {
        var history = JumpHistory()
        history.leave(a)
        history.leave(b)
        #expect(history.back(from: c) == b)
        #expect(history.back(from: b) == a)
        #expect(history.back(from: a) == nil)
        #expect(history.forward(from: a) == b)
        #expect(history.forward(from: b) == c)
        #expect(history.forward(from: c) == nil)
    }

    @Test("A new jump forgets what was taken back")
    func fresh() {
        var history = JumpHistory()
        history.leave(a)
        _ = history.back(from: b)
        history.leave(a)
        #expect(history.future.isEmpty)
    }

    @Test("Standing where back would go is not a step")
    func same() {
        var history = JumpHistory()
        history.leave(a)
        history.leave(b)
        #expect(history.back(from: b) == a)
    }

    @Test("It does not grow for ever")
    func limit() {
        var history = JumpHistory()
        for number in 0..<500 { history.leave(DiffLanding(path: "\(number)")) }
        #expect(history.past.count == JumpHistory.limit)
        #expect(history.past.last?.path == "499")
    }
}

@Suite("Names in code")
struct SymbolLookupTests {
    @Test("The name under a character, without PHP's dollar")
    func under() {
        let line = "    $total = $this->sumOf($items);"
        #expect(SymbolLookup.name(in: line, at: 4) == "total")
        #expect(SymbolLookup.name(in: line, at: 21) == "sumOf")
        #expect(SymbolLookup.name(in: line, at: 11) == nil)
        #expect(SymbolLookup.name(in: line, at: 400) == nil)
    }

    @Test("A selection is a name or it is not")
    func selected() {
        #expect(SymbolLookup.name(from: " $user_id\n") == "user_id")
        #expect(SymbolLookup.name(from: "two words") == nil)
        #expect(SymbolLookup.name(from: "42") == nil)
    }

    @Test(
        "Lines that declare a name",
        arguments: [
            ("sumOf", "    public function sumOf(array $items): int"),
            ("sumOf", "func sumOf(_ items: [Int]) -> Int {"),
            ("sumOf", "def sumOf(items):"),
            ("sumOf", "func (s *Server) sumOf(items []int) int {"),
            ("sumOf", "  static int sumOf(List<Integer> items) {"),
            ("sumOf", "  async sumOf(items) {"),
            ("sumOf", "const sumOf = (items) => items.length"),
            ("sumOf", "export async function sumOf(items) {"),
            ("sumOf", "  sumOf: function (items) {"),
            ("Order", "final class Order extends Entity"),
            ("Order", "interface Order {"),
            ("Order", "pub struct Order {"),
            ("total", "    private ?int $total = null;"),
            ("total", "  private final Map<String, Integer> total;"),
            ("total", "    let total = 3"),
            ("LIMIT", "    public const LIMIT = 5;"),
            ("LIMIT", "LIMIT = 5"),
            ("shipped", "    case shipped"),
        ]
    )
    func declares(name: String, line: String) {
        #expect(SymbolLookup.declares(name, in: line, of: .javascript))
    }

    @Test(
        "Lines that only use it",
        arguments: [
            ("sumOf", "return sumOf(items)"),
            ("sumOf", "    $x = $this->sumOf($items);"),
            ("sumOf", "// function sumOf adds them up"),
            ("Order", "    public function ship(Order $order)"),
            ("Order", "$order = new Order();"),
            ("total", "if (total == 3) {"),
            ("total", "total = total + 1"),
            ("sumOf", "await sumOf(items)"),
            ("shipped", "        case shipped:"),
        ]
    )
    func uses(name: String, line: String) {
        #expect(!SymbolLookup.declares(name, in: line, of: .php))
    }

    @Test("Definitions apart from usages, the nearest first")
    func answer() {
        let found = [
            SymbolLookup.Mention(path: "docs/readme.md", line: 1, text: "function sumOf()"),
            SymbolLookup.Mention(path: "lib/Other.php", line: 9, text: "$a->sumOf()"),
            SymbolLookup.Mention(path: "lib/Sum.php", line: 3, text: "function sumOf()"),
            SymbolLookup.Mention(path: "src/Here.php", line: 7, text: "$b->sumOf()"),
        ]
        let answer = SymbolLookup.answer("sumOf", in: found, more: false, from: "src/Here.php")
        #expect(answer.definitions.map(\.path) == ["lib/Sum.php"])
        #expect(answer.usages.map(\.path) == ["src/Here.php", "lib/Other.php", "docs/readme.md"])
    }
}

@Suite("Opening a file by a few letters")
struct QuickOpenTests {
    private let paths = [
        "src/Review/ReviewThreadView.swift", "src/thread.txt", "Tests/ReviewThreadViewTests.swift",
        "docs/overview.md",
    ]

    @Test("The start of a name wins over letters inside it")
    func order() {
        #expect(QuickOpen.matches("thread", in: paths).first == "src/thread.txt")
        #expect(QuickOpen.matches("reviewthreadview", in: paths).first == paths[0])
    }

    @Test("Initials, folders and scattered letters find a file as well")
    func loose() {
        #expect(QuickOpen.matches("rtv", in: paths).first == paths[0])
        #expect(QuickOpen.matches("docs/over", in: paths) == ["docs/overview.md"])
        #expect(QuickOpen.matches("ovrvw", in: paths) == ["docs/overview.md"])
        #expect(QuickOpen.matches("xyz", in: paths).isEmpty)
    }

    @Test("Nothing typed lists the changed files")
    func empty() {
        #expect(QuickOpen.matches(" ", in: paths, first: ["src/thread.txt"]) == ["src/thread.txt"])
    }
}

@Suite("Opening a file in an editor")
struct ExternalEditorTests {
    @Test("Each editor's address, with what a name must not break escaped")
    func addresses() {
        let file = URL(fileURLWithPath: "/w/a b&c.php")
        #expect(ExternalEditor.phpStorm.address(of: file, line: 7)?.absoluteString
            == "phpstorm://open?file=/w/a%20b%26c.php&line=7")
        #expect(ExternalEditor.visualStudioCode.address(of: file, line: 7)?.absoluteString
            == "vscode://file/w/a%20b%26c.php:7")
        #expect(ExternalEditor.xcode.address(of: file, line: 7) == nil)
    }

    @Test("A checkout is known by its remote, however that is written")
    func remotes() {
        for address in [
            "git@github.com:octo/server.git", "https://github.com/Octo/Server", "ssh://git@github.com/octo/server.git/",
        ] {
            #expect(LocalCheckouts.names("octo/server", config: "[remote \"origin\"]\n\turl = \(address)"))
        }
        #expect(!LocalCheckouts.names("octo/server", config: "\turl = git@github.com:octo/server-tools.git"))
        #expect(!LocalCheckouts.names("octo/server", config: "\turl = git@github.com:robocto/xocto/server2"))
    }

    @Test("The file is found below the folder, and nothing outside the checkout is")
    func finds() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let checkout = root.appendingPathComponent("octo/server")
        try FileManager.default.createDirectory(
            at: checkout.appendingPathComponent(".git"), withIntermediateDirectories: true
        )
        try "url = git@github.com:octo/server.git".write(
            to: checkout.appendingPathComponent(".git/config"), atomically: true, encoding: .utf8
        )
        try "x".write(to: checkout.appendingPathComponent("a.php"), atomically: true, encoding: .utf8)
        try "x".write(to: root.appendingPathComponent("secret"), atomically: true, encoding: .utf8)

        try FileManager.default.createSymbolicLink(
            at: checkout.appendingPathComponent("link"), withDestinationURL: root.appendingPathComponent("secret")
        )

        let file = LocalCheckouts.file("a.php", of: "octo/server", under: root.path)
        #expect(file?.lastPathComponent == "a.php")
        #expect(LocalCheckouts.file("../../secret", of: "octo/server", under: root.path) == nil)
        #expect(LocalCheckouts.file("link", of: "octo/server", under: root.path) == nil)
        #expect(LocalCheckouts.file("a.php", of: "octo/server", under: " ") == nil)
        #expect(LocalCheckouts.file("a.php", of: "octo/web", under: root.path) == nil)
    }
}

@Suite("Reading commit by commit")
struct CommitRangeTests {
    private func commit(_ oid: String, parent: String?, merge: Bool = false) -> PullRequestCommit {
        PullRequestCommit(
            oid: oid, abbreviated: oid, headline: oid, author: "mira", committedAt: .now,
            parent: parent, isMerge: merge
        )
    }

    /// Newest first, as they are held.
    private var all: [PullRequestCommit] {
        [commit("c", parent: "b", merge: true), commit("b", parent: "a"), commit("a", parent: "0")]
    }

    @Test("One commit is compared with the one before it")
    func one() {
        let range = CommitRange(from: "b", to: "b", in: all)
        #expect(range?.span(in: "o/r") == ReviewSpan(repository: "o/r", from: "a", to: "b"))
        #expect(range?.mergesOthers == false)
        #expect(range?.neighbour(1, in: all) == "c")
        #expect(range?.neighbour(-1, in: all) == "a")
    }

    @Test("Several are read as one, named either way round")
    func several() {
        let range = CommitRange(from: "c", to: "a", in: all)
        #expect(range?.span(in: "o/r") == ReviewSpan(repository: "o/r", from: "0", to: "c"))
        #expect(range?.mergesOthers == true)
        #expect(range?.neighbour(1, in: all) == nil)
        #expect(CommitRange(from: "gone", to: "a", in: all) == nil)
    }
}

@Suite("From change to change")
struct ChangeJumpTests {
    private func file(_ path: String, _ patch: String?) -> ChangedFile {
        ChangedFile(path: path, additions: 0, deletions: 0, change: .modified, patch: patch)
    }

    private var files: [ChangedFile] {
        [
            file("a", "@@ -1,5 +1,6 @@\n x\n-old\n+new\n+more\n y\n z\n-gone"),
            file("binary", nil),
            file("b", "@@ -4,1 +4,2 @@\n x\n+one"),
        ]
    }

    @Test("Forward through a file and on into the next that has a diff")
    func forward() {
        let first = DiffJumps.change(1, from: nil, at: "a", in: files)
        #expect(first == DiffLanding(path: "a", line: DiffSpot(side: .old, number: 2)))
        let second = DiffJumps.change(1, from: first, at: "a", in: files)
        #expect(second == DiffLanding(path: "a", line: DiffSpot(side: .old, number: 5)))
        let third = DiffJumps.change(1, from: second, at: "a", in: files)
        #expect(third == DiffLanding(path: "b", line: DiffSpot(side: .new, number: 5)))
        #expect(DiffJumps.change(1, from: third, at: "b", in: files) == nil)
        #expect(DiffJumps.change(-1, from: third, at: "b", in: files) == second)
        #expect(DiffJumps.change(-1, from: first, at: "a", in: files) == nil)
    }

    @Test("From a line in the middle of a change to the one after it")
    func middle() {
        let here = DiffLanding(path: "a", line: DiffSpot(side: .new, number: 3))
        #expect(DiffJumps.change(1, from: here, at: "a", in: files)?.line?.number == 5)
        #expect(DiffJumps.change(-1, from: here, at: "a", in: files)?.line?.number == 2)
    }
}

@Suite("One line in both files")
struct LineAcrossFilesTests {
    private let patch = "@@ -10,3 +10,4 @@\n a\n-b\n+c\n+d\n e\n@@ -30,2 +31,1 @@\n-f\n g"

    @Test(
        "Back to the old file, inside the hunks and between them",
        arguments: [(3, 3), (10, 10), (13, 12), (20, 19), (31, 31), (40, 40)]
    )
    func old(new: Int, old: Int) {
        #expect(DiffLineNumbers.old(forNew: new, in: patch) == old)
    }

    @Test("A line the patch adds was nowhere before")
    func added() {
        #expect(DiffLineNumbers.old(forNew: 12, in: patch) == nil)
    }

    @Test("A removed line stands where the next one of the new file is")
    func removed() {
        #expect(DiffLineNumbers.new(forOld: 11, in: patch) == 11)
        #expect(DiffLineNumbers.new(forOld: 30, in: patch) == 31)
    }
}
