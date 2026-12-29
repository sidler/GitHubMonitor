import Foundation
import Testing

@testable import GitHubMonitorKit

/// The app's own clones, worked against a real repository on disk.
///
/// Real git rather than a stub, because what has to be right is git's
/// behaviour: that `refs/pull/<N>/head` can be fetched into a bare clone,
/// that a worktree detaches at the commit asked for, that a second run
/// for the same pull request clears what the first left. A file URL
/// stands in for GitHub, so none of it touches the network.
@Suite("Checking a pull request out of the app's own clone", .serialized)
struct RepositoryClonesTests {
    /// A repository with one commit, published as pull request 7 the way
    /// GitHub publishes them, and a scratch folder to clone into.
    private struct Fixture {
        let source: URL
        let root: URL
        let git: URL
        var first = ""

        init() async throws {
            guard let git = RepositoryClones.git() else { throw Skip() }
            self.git = git
            let scratch = URL(fileURLWithPath: NSTemporaryDirectory())
                .appendingPathComponent("clones-\(UUID().uuidString)")
            source = scratch.appendingPathComponent("source")
            root = scratch.appendingPathComponent("root")
            try FileManager.default.createDirectory(at: source, withIntermediateDirectories: true)
            try await run("init", "--quiet", "-b", "main")
            first = try await commit("a.php", "<?php echo 1;\n")
            try await run("update-ref", "refs/pull/7/head", first)
        }

        @discardableResult
        func run(_ arguments: String...) async throws -> String {
            let outcome = try await Shell.run(
                git,
                ["-C", source.path, "-c", "user.name=t", "-c", "user.email=t@t"] + arguments
            )
            guard outcome.status == 0 else { throw Failed(why: outcome.why) }
            return String(decoding: outcome.output, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func commit(_ name: String, _ content: String) async throws -> String {
            try content.write(
                to: source.appendingPathComponent(name), atomically: true, encoding: .utf8
            )
            try await run("add", name)
            try await run("commit", "--quiet", "-m", "change \(name)")
            return try await run("rev-parse", "HEAD")
        }

        func prepare(commit: String) async throws -> URL {
            try await RepositoryClones.prepare(
                repository: "octo/app", number: 7, commit: commit, under: root,
                token: nil, remote: source.absoluteString
            )
        }

        func edit(commit: String) async throws -> RepositoryClones.EditorTree {
            try await RepositoryClones.prepareForEditor(
                repository: "octo/app", number: 7, commit: commit, under: root,
                token: nil, remote: source.absoluteString
            )
        }

        /// Pushes another commit to the pull request.
        func push(_ content: String) async throws -> String {
            let commit = try await commit("a.php", content)
            try await run("update-ref", "refs/pull/7/head", commit)
            return commit
        }

        func head(of tree: URL) async throws -> String {
            let outcome = try await Shell.run(git, ["-C", tree.path, "rev-parse", "HEAD"])
            return String(decoding: outcome.output, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }

        func clean() {
            try? FileManager.default.removeItem(at: source.deletingLastPathComponent())
        }
    }

    private struct Skip: Error {}
    private struct Failed: Error { let why: String }

    @Test("A pull request is checked out at its own commit, beside a bare clone")
    func checksOut() async throws {
        let fixture = try await Fixture()
        defer { fixture.clean() }

        let tree = try await fixture.prepare(commit: fixture.first)
        // Compared as paths: a URL to a folder that exists gains a
        // trailing slash, and two URLs to one place then disagree.
        #expect(
            tree.path
                == RepositoryClones.tree(for: "octo/app", number: 7, under: fixture.root).path
        )
        #expect(try await fixture.head(of: tree) == fixture.first)
        #expect(
            try String(contentsOf: tree.appendingPathComponent("a.php"), encoding: .utf8)
                == "<?php echo 1;\n"
        )
        // A bare store: nothing in it to work in, only to check out of.
        let store = RepositoryClones.store(for: "octo/app", under: fixture.root)
        #expect(FileManager.default.fileExists(atPath: store.appendingPathComponent("HEAD").path))
        #expect(!FileManager.default.fileExists(atPath: store.appendingPathComponent("a.php").path))
    }

    /// The second run fetches rather than clones, sees the pull request's
    /// new commit, and replaces the tree the first one left.
    @Test("A pushed pull request is fetched, and the old tree is replaced")
    func followsAPush() async throws {
        var fixture = try await Fixture()
        defer { fixture.clean() }

        let tree = try await fixture.prepare(commit: fixture.first)
        let second = try await fixture.commit("a.php", "<?php echo 2;\n")
        try await fixture.run("update-ref", "refs/pull/7/head", second)
        fixture.first = second

        let again = try await fixture.prepare(commit: second)
        #expect(again.path == tree.path)
        #expect(try await fixture.head(of: again) == second)
    }

    @Test("When the review is done the tree goes and the clone stays")
    func releases() async throws {
        let fixture = try await Fixture()
        defer { fixture.clean() }

        let tree = try await fixture.prepare(commit: fixture.first)
        await RepositoryClones.release(tree, repository: "octo/app", under: fixture.root)
        #expect(!FileManager.default.fileExists(atPath: tree.path))
        let store = RepositoryClones.store(for: "octo/app", under: fixture.root)
        #expect(FileManager.default.fileExists(atPath: store.appendingPathComponent("HEAD").path))
    }

    @Test("The editor's copy outlives a review, follows a push, and goes when it was not touched")
    func editorTree() async throws {
        let fixture = try await Fixture()
        defer { fixture.clean() }

        let first = try await fixture.edit(commit: fixture.first)
        #expect(first.keptAt == nil)
        let review = try await fixture.prepare(commit: fixture.first)
        await RepositoryClones.release(review, repository: "octo/app", under: fixture.root)
        #expect(try await fixture.head(of: first.folder) == fixture.first)

        // What the editor leaves behind is not somebody's work.
        try FileManager.default.createDirectory(
            at: first.folder.appendingPathComponent(".idea"), withIntermediateDirectories: true
        )
        try "x".write(
            to: first.folder.appendingPathComponent(".idea/a.xml"), atomically: true, encoding: .utf8
        )
        let second = try await fixture.push("<?php echo 2;\n")
        let moved = try await fixture.edit(commit: second)
        #expect(moved == .init(folder: first.folder, keptAt: nil))
        #expect(try await fixture.head(of: moved.folder) == second)

        #expect(
            RepositoryClones.editorTrees(under: fixture.root)
                == [PullRequestAddress(repository: "octo/app", number: 7)]
        )
        #expect(try await RepositoryClones.releaseEditorTree(for: "octo/app", number: 7, under: fixture.root))
        #expect(!FileManager.default.fileExists(atPath: moved.folder.path))
        #expect(try await fixture.edit(commit: second).keptAt == nil)
    }

    @Test("The editor's copy stays as it is once somebody has worked in it", arguments: [
        "changed", "new", "committed", "branch",
    ])
    func editorTreeIsKept(how: String) async throws {
        let fixture = try await Fixture()
        defer { fixture.clean() }
        let tree = try await fixture.edit(commit: fixture.first).folder

        let file = tree.appendingPathComponent(how == "new" ? "b.php" : "a.php")
        if how == "branch" {
            _ = try await Shell.run(fixture.git, ["-C", tree.path, "checkout", "-q", "-b", "mine"])
        } else {
            try "mine".write(to: file, atomically: true, encoding: .utf8)
        }
        if how == "committed" {
            _ = try await Shell.run(fixture.git, [
                "-C", tree.path, "-c", "user.name=t", "-c", "user.email=t@t", "commit", "-qam", "mine",
            ])
        }
        let head = try await fixture.head(of: tree)
        #expect((head == fixture.first) == (how != "committed"))

        let second = try await fixture.push("<?php echo 2;\n")
        #expect(try await fixture.edit(commit: second) == .init(folder: tree, keptAt: head))
        #expect(!(try await RepositoryClones.releaseEditorTree(for: "octo/app", number: 7, under: fixture.root)))
        if how != "branch" { #expect(try String(contentsOf: file, encoding: .utf8) == "mine") }
    }

    @Test("The editor's copy is kept for a file the repository ignores, and still follows a push")
    func editorTreeWithIgnoredFile() async throws {
        let fixture = try await Fixture()
        defer { fixture.clean() }
        let ignoring = try await fixture.commit(".gitignore", ".env\n")
        try await fixture.run("update-ref", "refs/pull/7/head", ignoring)
        let tree = try await fixture.edit(commit: ignoring).folder
        let file = tree.appendingPathComponent(".env")
        try "mine".write(to: file, atomically: true, encoding: .utf8)

        let second = try await fixture.push("<?php echo 2;\n")
        #expect(try await fixture.edit(commit: second).keptAt == nil)
        #expect(!(try await RepositoryClones.releaseEditorTree(for: "octo/app", number: 7, under: fixture.root)))
        #expect(try String(contentsOf: file, encoding: .utf8) == "mine")
    }

    @Test("A copy whose clone was deleted is not taken for one of the app's")
    func strangeEditorTree() async throws {
        let fixture = try await Fixture()
        defer { fixture.clean() }
        let tree = try await fixture.edit(commit: fixture.first).folder
        try FileManager.default.removeItem(
            at: RepositoryClones.store(for: "octo/app", under: fixture.root)
        )
        await #expect(throws: RepositoryClones.Failure.strangeTree(tree.path)) {
            _ = try await fixture.edit(commit: fixture.first)
        }
        #expect(FileManager.default.fileExists(atPath: tree.appendingPathComponent("a.php").path))
    }

    /// The commit the app knows may have been force-pushed away. Said so,
    /// rather than reviewing whatever the branch is now.
    @Test("A commit GitHub no longer has is refused, not replaced")
    func missingCommit() async throws {
        let fixture = try await Fixture()
        defer { fixture.clean() }

        await #expect(throws: RepositoryClones.Failure.commitMissing(String(repeating: "a", count: 40))) {
            _ = try await fixture.prepare(commit: String(repeating: "a", count: 40))
        }
    }

    @Test("Who wrote each line, across a rename, from a clone that has no old versions of files")
    func origins() async throws {
        let fixture = try await Fixture()
        defer { fixture.clean() }
        // As GitHub has it. Without these a file URL sends every file.
        try await fixture.run("config", "uploadpack.allowFilter", "true")
        try await fixture.run("config", "uploadpack.allowAnySHA1InWant", "true")
        let body = (1...9).map { "line \($0)\n" }.joined()
        let written = try await fixture.commit("old name.php", body)
        try await fixture.run("mv", "old name.php", "new[1].php")
        // Changed as it moves, so that git has to read both to follow it.
        try (body + "moved\n").write(
            to: fixture.source.appendingPathComponent("new[1].php"), atomically: true, encoding: .utf8
        )
        try await fixture.run("add", "-A")
        try await fixture.run("commit", "--quiet", "--author=Mira <1+mira@users.noreply.github.com>", "-m", "Move (#5)")
        let moved = try await fixture.run("rev-parse", "HEAD")
        let last = try await fixture.commit("new[1].php", "first\n" + body + "moved\n")
        try await fixture.run("update-ref", "refs/pull/7/head", last)

        let stages = Stages()
        func ask(_ commit: String, _ path: String) async throws -> [LineOrigin] {
            try await RepositoryClones.origins(
                of: FileAtCommit(commit: commit, path: path), repository: "octo/app", number: 7,
                under: fixture.root, token: nil, remote: fixture.source.absoluteString,
                progress: { await stages.add($0) }
            )
        }
        let origins = try await ask(last, "new[1].php")
        #expect(origins.map(\.lines) == [1...1, 2...10, 11...11])
        #expect(origins.map(\.abbreviated) == [last, written, moved].map { String($0.prefix(7)) })
        #expect(origins.map(\.author) == ["t", "t", "mira"])
        #expect(origins.last?.pullRequest?.number == 5)
        // Not one version of the file was there after cloning.
        #expect(await stages.all == [.cloning, .fetching])

        await #expect(throws: RepositoryClones.Failure.self) { try await ask(last, "nothing.php") }

        // With GitHub gone, what was read once is still answered.
        try FileManager.default.moveItem(
            at: fixture.source, to: fixture.source.appendingPathExtension("gone")
        )
        #expect(try await ask(last, "new[1].php") == origins)
        #expect(try await ask(written, "old name.php").map(\.lines) == [1...9])
    }

    private actor Stages {
        private(set) var all: [RepositoryClones.Stage] = []
        func add(_ stage: RepositoryClones.Stage) { all.append(stage) }
    }

    @Test("The pull request a commit was merged with, and not a merge of main into the branch")
    func pullRequestOfACommit() async throws {
        let fixture = try await Fixture()
        defer { fixture.clean() }
        func merge(_ branch: String, _ words: String...) async throws -> String {
            let outcome = try await Shell.run(
                fixture.git,
                ["-C", fixture.source.path, "-c", "user.name=t", "-c", "user.email=t@t",
                 "merge", "--quiet", "--no-ff", branch] + words.flatMap { ["-m", $0] }
            )
            #expect(outcome.status == 0)
            return try await fixture.run("rev-parse", "HEAD")
        }
        try await fixture.run("checkout", "--quiet", "-b", "topic")
        let written = try await fixture.commit("b.php", "1\n")
        try await fixture.run("checkout", "--quiet", "main")
        try await fixture.run("checkout", "--quiet", "-b", "other")
        let other = try await fixture.commit("c.php", "1\n")
        try await fixture.run("checkout", "--quiet", "main")
        _ = try await merge("other", "Merge pull request #3 from octo/other", "Another thing")
        let direct = try await fixture.commit("d.php", "1\n")
        try await fixture.run("checkout", "--quiet", "topic")
        // Brings #3 to the topic, and the topic nowhere.
        _ = try await merge("main", "Merge branch 'main' into topic")
        try await fixture.run("checkout", "--quiet", "main")
        let tip = try await merge("topic", "Merge pull request #4 from octo/topic", "Write b\n\nAt length.")
        try await fixture.run("update-ref", "refs/pull/7/head", tip)
        let tree = try await fixture.prepare(commit: tip)
        await RepositoryClones.release(tree, repository: "octo/app", under: fixture.root)

        func ask(_ commit: String) async throws -> LineOrigin.PullRequest? {
            try await RepositoryClones.pullRequest(
                bringing: commit, into: tip, repository: "octo/app", under: fixture.root
            )
        }
        let found = try await ask(written)
        #expect(found?.number == 4)
        #expect(found?.title == "Write b")
        #expect(found?.url.absoluteString == "https://github.com/octo/app/pull/4")
        #expect(try await ask(other)?.number == 3)
        // Straight onto main, from where the topic took it and gave it back.
        #expect(try await ask(direct) == nil)
        #expect(try await ask(tip) == nil)
    }

    /// Browsing the whole checkout reads the clone, not a tree: once the
    /// commit has been checked out and the tree taken away, every file is
    /// still there to list, read and search.
    @Test("A commit's files are listed, read and searched with no tree")
    func readsWithoutATree() async throws {
        var fixture = try await Fixture()
        defer { fixture.clean() }
        try FileManager.default.createDirectory(
            at: fixture.source.appendingPathComponent("src"), withIntermediateDirectories: true
        )
        _ = try await fixture.commit("src/b.php", "<?php\n// Needle here\nreturn needle();\n")
        fixture.first = try await fixture.commit("logo.bin", "a\u{0}b")
        try await fixture.run("update-ref", "refs/pull/7/head", fixture.first)
        let root = fixture.root, commit = fixture.first

        #expect(!(await RepositoryClones.holds(commit, repository: "octo/app", under: root)))
        let tree = try await fixture.prepare(commit: commit)
        await RepositoryClones.release(tree, repository: "octo/app", under: root)
        #expect(await RepositoryClones.holds(commit, repository: "octo/app", under: root))

        #expect(
            try await RepositoryClones.paths(at: commit, repository: "octo/app", under: root)
                == ["a.php", "logo.bin", "src/b.php"]
        )
        #expect(
            try await RepositoryClones.read("src/b.php", at: commit, repository: "octo/app", under: root)
                == .text(FileText("<?php\n// Needle here\nreturn needle();\n"))
        )
        #expect(
            try await RepositoryClones.read("logo.bin", at: commit, repository: "octo/app", under: root)
                == .binary
        )

        let found = try await RepositoryClones.search(
            "NEEDLE", at: commit, repository: "octo/app", under: root, limit: 10
        )
        #expect(found.matches.map { "\($0.path):\($0.line)" } == ["src/b.php:2", "src/b.php:3"])
        #expect(!found.more)
        let capped = try await RepositoryClones.search(
            "needle", at: commit, repository: "octo/app", under: root, limit: 1
        )
        #expect(capped.matches.count == 1 && capped.more)
        let none = try await RepositoryClones.search(
            "absent", at: commit, repository: "octo/app", under: root, limit: 10
        )
        #expect(none.matches.isEmpty)
    }
}

@Suite("Browsing every file of a pull request's commit")
@MainActor
struct RepositoryBrowserTests {
    @Test("The commit's files take the diff's in their place, and removed ones stay")
    func merges() {
        let changed = ChangedFile(path: "src/a.php", additions: 1, deletions: 0, change: .modified, patch: "@@")
        let removed = ChangedFile(path: "old.php", additions: 0, deletions: 3, change: .removed, patch: "@@")
        let all = RepositoryBrowser.merged(["src/a.php", "src/z.php", "README.md"], with: [changed, removed, .conversation])
        #expect(all.map(\.path) == ["src/a.php", "src/z.php", "old.php", "README.md"])
        #expect(all[0] == changed)
        #expect(all[1].change == .other && all[1].patch == nil)
    }

    @Test("Only the folders on the way to a change start open")
    func opensTheWayToChanges() {
        let files = ["app/src/a.php", "app/test/b.php", "docs/x.md", "docs/y.md"].map {
            ChangedFile(path: $0, additions: 0, deletions: 0, change: .other, patch: nil)
        }
        let shut = RepositoryBrowser.foldersAway(from: ["app/src/a.php"], in: FileTree.build(files))
        #expect(shut == ["app/test/", "docs/"])
    }

    @Test("A whole file is one hunk of unchanged lines, numbered from one")
    func patchOfAWholeFile() {
        let patch = RepositoryBrowser.patch(of: FileText("one\ntwo\n"))
        #expect(patch == "@@ -1,2 +1,2 @@\n one\n two")
        #expect(DiffCache.shared.numbers(of: patch).compactMap { DiffSearch.line($0)?.number } == [1, 2])
    }

    @Test("Each occurrence git found is a match on the new side; one it folded differently is left out")
    func hitsFromMatches() {
        let hits = DiffSearch.hits(of: "ab", in: [
            .init(path: "x", line: 4, text: "ab AB"),
            .init(path: "y", line: 1, text: "nothing"),
        ])
        #expect(hits.count == 2)
        #expect(hits.allSatisfy { $0.path == "x" && $0.anchor == DiffSpot(side: .new, number: 4) })
    }
}

@Suite("Where the clones go, and how git is spoken to")
struct RepositoryClonesPlacesTests {
    @Test("One folder per repository, holding the clone and the trees beside it")
    func layout() {
        let root = URL(fileURLWithPath: "/tmp/r")
        #expect(RepositoryClones.store(for: "octo/app", under: root).path == "/tmp/r/octo/app/repo.git")
        #expect(RepositoryClones.tree(for: "octo/app", number: 12, under: root).path == "/tmp/r/octo/app/pr-12")
    }

    @Test("An empty setting means the default under Application Support")
    func root() {
        #expect(RepositoryClones.root(from: "  ") == RepositoryClones.defaultRoot)
        #expect(RepositoryClones.defaultRoot.path.hasSuffix("Application Support/GitHubMonitor/Repos"))
        #expect(RepositoryClones.root(from: "~/x").path == NSString(string: "~/x").expandingTildeInPath)
    }

    /// The token travels as a header for github.com, in the environment
    /// and nowhere else, and git is never allowed to ask for anything.
    @Test("The token goes to git as a header, and git may not prompt")
    func environment() throws {
        let with = RepositoryClones.environment(token: "ghp_secret")
        #expect(with["GIT_TERMINAL_PROMPT"] == "0")
        #expect(with["GIT_CONFIG_KEY_0"] == "http.https://github.com/.extraheader")
        let header = try #require(with["GIT_CONFIG_VALUE_0"])
        let encoded = try #require(header.split(separator: " ").last)
        #expect(header.hasPrefix("AUTHORIZATION: basic "))
        #expect(
            String(decoding: Data(base64Encoded: String(encoded)) ?? Data(), as: UTF8.self)
                == "x-access-token:ghp_secret"
        )

        let without = RepositoryClones.environment(token: nil)
        #expect(without["GIT_CONFIG_COUNT"] == nil)
        #expect(without["GIT_TERMINAL_PROMPT"] == "0")
    }

    /// What git actually printed when github.com turned a token away,
    /// taken from a live run. It reads as a sentence about terminals.
    @Test("A refused token is recognised in what git says")
    func refusal() {
        #expect(RepositoryClones.refusal(
            "fatal: could not read Username for 'https://github.com': terminal prompts disabled"
        ))
        #expect(RepositoryClones.refusal("remote: Repository not found."))
        #expect(!RepositoryClones.refusal("fatal: unable to access: Could not resolve host"))
    }

    /// `/usr/bin/git` on a Mac without the Command Line Tools is a stub
    /// that puts an installer on screen. It is never one of the places.
    @Test("git is never looked for where it would start an installer")
    func neverTheStub() {
        #expect(!RepositoryClones.known.contains("/usr/bin/git"))
        #expect(RepositoryClones.git(in: ["/no/such/git"]) == nil)
    }
}

@Suite("What a full review is asked, and what it answers")
struct FullReviewTests {
    private let files = [
        ChangedFile(
            path: "a.php", additions: 2, deletions: 0, change: .modified,
            patch: "@@ -1,1 +1,3 @@\n one\n+two\n+three\n"
        )
    ]

    private func envelope(_ answer: String, cost: Double? = 1.25, error: Bool = false) -> Data {
        var object: [String: Any] = ["type": "result", "is_error": error, "result": answer]
        if let cost { object["total_cost_usd"] = cost }
        return try! JSONSerialization.data(withJSONObject: object)
    }

    private func lines(_ path: String) -> Set<Int> {
        path == "a.php" ? [2, 3] : []
    }

    /// The tools that run anything or write anything are not there to be
    /// asked for -- a pull request's tests and scripts are its author's
    /// code.
    @Test("It is given the tools that read, and only those")
    func readOnly() {
        let given = FullReview.tools.split(separator: ",").map(String.init)
        #expect(Set(given) == ["Read", "Grep", "Glob"])
    }

    @Test("Its own brief, then the fixed shape, then the diff")
    func prompt() {
        let asked = FullReview.prompt(for: files, brief: "Auf Deutsch, bitte.")
        #expect(asked.hasPrefix("Auf Deutsch, bitte."))
        #expect(asked.contains(#""notes":[{"path""#))
        #expect(asked.contains("--- a.php"))
        // Emptied, it falls back rather than sending no instructions.
        #expect(FullReview.prompt(for: files, brief: " ").hasPrefix(FullReview.defaultBrief))
    }

    @Test("Remarks, a summary, notes elsewhere and what it cost")
    func reads() throws {
        let answer = """
            {"summary":"Mostly fine.",
             "remarks":[{"path":"a.php","line":2,"label":"issue","body":"Off by one."},
                        {"path":"a.php","line":40,"body":"Not in the diff."}],
             "notes":[{"path":"b.php","line":9,"body":"Caller breaks."},
                      {"path":"c.php","body":"Docs mention the old name."},
                      {"path":"","body":"No place."}]}
            """
        let outcome = try FullReview.outcome(in: envelope(answer), lines: lines)
        #expect(outcome.summary == "Mostly fine.")
        // A remark on a line the diff does not carry is dropped, not sent.
        #expect(outcome.remarks.map(\.line) == [2])
        #expect(outcome.remarks.first?.badged.contains("issue") == true)
        #expect(outcome.notes.map(\.path) == ["b.php", "c.php"])
        #expect(outcome.notes.first?.line == 9)
        #expect(outcome.notes.last?.line == nil)
        #expect(outcome.cost == 1.25)
    }

    @Test("Caps hold: twenty remarks and five notes")
    func caps() throws {
        let remarks = (0..<30).map { _ in #"{"path":"a.php","line":2,"body":"x"}"# }
        let notes = (0..<9).map { _ in #"{"path":"b.php","body":"y"}"# }
        let answer = #"{"remarks":["# + remarks.joined(separator: ",") + #"],"notes":["#
            + notes.joined(separator: ",") + "]}"
        let outcome = try FullReview.outcome(in: envelope(answer), lines: lines)
        #expect(outcome.remarks.count == FullReview.mostRemarks)
        #expect(outcome.notes.count == FullReview.mostNotes)
        #expect(outcome.summary == nil)
    }

    @Test("A fenced answer is read, a failed run says why")
    func envelopes() throws {
        let fenced = "```json\n{\"remarks\":[],\"summary\":\" \"}\n```"
        let outcome = try FullReview.outcome(in: envelope(fenced, cost: nil), lines: lines)
        #expect(outcome.remarks.isEmpty)
        #expect(outcome.summary == nil)
        #expect(outcome.cost == nil)

        #expect(throws: (any Error).self) {
            try FullReview.outcome(in: envelope("Credit balance too low", error: true), lines: lines)
        }
        #expect(throws: (any Error).self) {
            try FullReview.outcome(in: envelope("not json"), lines: lines)
        }
    }

    /// The link goes to the commit that was read, so it lands on the code
    /// the note was about rather than on whatever the branch has become.
    @Test("A note names its place, linked at the commit that was read")
    func written() {
        let note = ProposedNote(path: "src/b.php", line: 9, body: "Caller breaks.")
        #expect(
            FullReview.written(note, repository: "octo/app", commit: "abc123")
                == "**[`src/b.php:9`](https://github.com/octo/app/blob/abc123/src/b.php#L9)** \u{2014} Caller breaks."
        )
        let whole = ProposedNote(path: "README.md", line: nil, body: "Stale.")
        #expect(
            FullReview.written(whole, repository: "octo/app", commit: "abc123")
                == "**[`README.md`](https://github.com/octo/app/blob/abc123/README.md)** \u{2014} Stale."
        )
    }
}

@Suite("Notes for the conversation in a draft")
struct DraftNoteTests {
    /// Every draft on disk was written before notes existed, and must
    /// read as the draft it is rather than be thrown away.
    @Test("A draft written before notes existed still reads")
    func oldDraft() throws {
        let written = """
            {"schema":1,"pullRequestID":"PR_1","commit":"abc","body":"","conversation":"hi","comments":[]}
            """
        let read = try JSONDecoder().decode(ReviewDraft.self, from: Data(written.utf8))
        #expect(read.notes.isEmpty)
        #expect(read.conversation == "hi")
    }

    @Test("Notes are kept, and a draft holding only notes is not empty")
    func kept() throws {
        let draft = ReviewDraft(
            pullRequestID: "PR_1", commit: "abc",
            notes: [DraftNote(body: "Caller breaks.", suggested: true), DraftNote(body: "  ")]
        )
        #expect(!draft.isEmpty)
        // The blank one is not sent.
        #expect(draft.writtenNotes.map(\.body) == ["Caller breaks."])

        let again = try JSONDecoder().decode(
            ReviewDraft.self, from: try JSONEncoder().encode(draft)
        )
        #expect(again.notes == draft.notes)
    }
}

@Suite("Starting a program and stopping it")
struct ShellTests {
    @Test("Both of what it says are read, and its status")
    func runs() async throws {
        let outcome = try await Shell.run(
            URL(fileURLWithPath: "/bin/sh"), ["-c", "echo out; echo err >&2; exit 3"]
        )
        #expect(String(decoding: outcome.output, as: UTF8.self) == "out\n")
        #expect(outcome.why == "err")
        #expect(outcome.status == 3)
    }

    @Test("What it is handed arrives on its input")
    func input() async throws {
        let outcome = try await Shell.run(
            URL(fileURLWithPath: "/bin/cat"), [], input: Data("handed".utf8)
        )
        #expect(String(decoding: outcome.output, as: UTF8.self) == "handed")
    }

    /// Cancel has to end the program, not merely stop waiting for it --
    /// a full review left reading after somebody pressed Cancel is still
    /// spending their money.
    @Test("Cancelling ends the program rather than waiting it out")
    func cancels() async throws {
        let started = Date()
        let task = Task {
            try await Shell.run(URL(fileURLWithPath: "/bin/sleep"), ["30"])
        }
        try await Task.sleep(for: .milliseconds(200))
        task.cancel()
        _ = try? await task.value
        #expect(Date().timeIntervalSince(started) < 5)
    }
}

/// What the stream says while Claude Code reads, and what a run makes of
/// it. The lines are shaped as the CLI printed them in a live run.
@Suite("Watching a full review while it runs")
struct FullReviewStreamTests {
    private let tree = URL(fileURLWithPath: "/var/folders/x/T/tree")

    @Test("Each tool call is heard, with the file relative to the checkout")
    func activities() {
        let read = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Read","input":{"file_path":"/private/var/folders/x/T/tree/src/A.php"}}]}}"#
        let grep = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Grep","input":{"pattern":"getClassifications","path":"/var/folders/x/T/tree"}}]}}"#
        let glob = #"{"type":"assistant","message":{"content":[{"type":"tool_use","name":"Glob","input":{"pattern":"**/*Test.php"}}]}}"#
        let text = #"{"type":"assistant","message":{"content":[{"type":"text","text":"done"}]}}"#

        #expect(FullReview.activities(in: read, under: tree) == [.reading("src/A.php")])
        #expect(FullReview.activities(in: grep, under: tree) == [.searching("getClassifications")])
        #expect(FullReview.activities(in: glob, under: tree) == [.listing("**/*Test.php")])
        #expect(FullReview.activities(in: text, under: tree).isEmpty)
        #expect(FullReview.activities(in: #"{"type":"system","subtype":"init"}"#, under: tree).isEmpty)
        #expect(FullReview.activities(in: "not json", under: tree).isEmpty)
    }

    /// Housekeeping lines follow the result in a real stream, so the last
    /// line is not the answer.
    @Test("The result is the last result line, not the last line")
    func result() throws {
        let stream = [
            #"{"type":"system","subtype":"init"}"#,
            #"{"type":"result","subtype":"success","is_error":false,"result":"{\"remarks\":[]}","total_cost_usd":0.5}"#,
            #"{"type":"system","subtype":"task_summary"}"#,
        ].joined(separator: "\n")
        let line = try #require(FullReview.result(in: Data(stream.utf8)))
        let outcome = try FullReview.outcome(in: line, lines: { _ in [] })
        #expect(outcome.cost == 0.5)
        #expect(FullReview.result(in: Data(#"{"type":"system"}"#.utf8)) == nil)
    }

    @Test("A path outside the checkout is left as it is")
    func relative() {
        #expect(FullReview.relative("/var/folders/x/T/tree/a.php", to: tree) == "a.php")
        #expect(FullReview.relative("/private/var/folders/x/T/tree/b/c.php", to: tree) == "b/c.php")
        #expect(FullReview.relative("/etc/hosts", to: tree) == "/etc/hosts")
    }

    @Test("A run keeps its steps in order, each closed when the next begins")
    func steps() {
        let start = Date(timeIntervalSince1970: 0)
        var run = FullReviewRun()
        run.begin(.fetching, at: start)
        run.begin(.fetching, at: start.addingTimeInterval(1))
        run.begin(.checkingOut, at: start.addingTimeInterval(2))
        run.begin(.reading, at: start.addingTimeInterval(5))
        run.saw(.reading("a.php"))
        run.saw(.reading("a.php"))
        run.saw(.searching("x"))

        #expect(run.steps.map(\.kind) == [.fetching, .checkingOut, .reading])
        #expect(run.steps[0].ended == start.addingTimeInterval(2))
        #expect(run.current?.kind == .reading)
        // A file read twice is one file read.
        #expect(run.filesRead.count == 1)
        #expect(run.searches == 1)

        run.end(.done(remarks: 1, notes: 0, cost: nil, commit: "abc"), at: start.addingTimeInterval(65))
        #expect(!run.isRunning)
        #expect(run.current == nil)
        #expect(run.activity == nil)
        #expect(run.steps.last?.ended == start.addingTimeInterval(65))
    }

    @Test("The button says the step, what has been read, and how long it has run")
    func words() {
        let start = Date(timeIntervalSince1970: 0)
        var run = FullReviewRun()
        run.begin(.cloning, at: start)
        #expect(FullReviewWords.short(run, at: start.addingTimeInterval(12)) == "Cloning \u{00B7} 0:12")
        run.begin(.reading, at: start.addingTimeInterval(30))
        #expect(FullReviewWords.short(run, at: start.addingTimeInterval(31)) == "Reviewing \u{00B7} 0:31")
        run.saw(.reading("a.php"))
        run.saw(.reading("b.php"))
        // Measured from the start of the run, not of the step: the
        // question is how long the whole thing has been going.
        #expect(
            FullReviewWords.short(run, at: start.addingTimeInterval(102))
                == "Reviewing \u{00B7} 2 files \u{00B7} 1:42"
        )
        #expect(FullReviewWords.short(nil, at: start) == "Full review")
        #expect(FullReviewWords.short(.failed("x"), at: start) == "Full review failed")
        #expect(FullReviewWords.duration(3_725) == "62:05")
    }
}

@Suite("Checking a full review against its ticket")
struct FullReviewTicketTests {
    private let files = [
        ChangedFile(
            path: "a.php", additions: 1, deletions: 0, change: .modified,
            patch: "@@ -1,1 +1,2 @@\n one\n+two\n"
        )
    ]

    private func ticket(_ body: String) -> LinkedSummary {
        LinkedSummary(
            reference: ItemReference(repository: "octo/server", number: 318),
            kind: .issue, state: .open, title: "Order the migrations",
            author: "dara", url: URL(string: "https://github.com/octo/server/issues/318")!,
            createdAt: .distantPast, updatedAt: .distantPast, body: body
        )
    }

    @Test("The ticket comes after the brief and before the shape and the diff")
    func order() throws {
        let prompt = FullReview.prompt(
            for: files, brief: "BRIEF", tickets: [ticket("Run 0901123000 after the column exists.")]
        )
        let brief = try #require(prompt.range(of: "BRIEF"))
        let heading = try #require(prompt.range(of: "--- Ticket octo/server#318: Order the migrations"))
        let body = try #require(prompt.range(of: "Run 0901123000 after the column exists."))
        let shape = try #require(prompt.range(of: "Answer with JSON"))
        let diff = try #require(prompt.range(of: "+two"))
        #expect(brief.lowerBound < heading.lowerBound)
        #expect(heading.lowerBound < body.lowerBound)
        #expect(body.lowerBound < shape.lowerBound)
        #expect(shape.lowerBound < diff.lowerBound)
        #expect(prompt.contains("check whether the change does what it asks"))
    }

    @Test("Without a ticket the review is told there is nothing to check against")
    func none() {
        let prompt = FullReview.prompt(for: files, brief: "BRIEF")
        #expect(prompt.contains("No ticket is linked"))
        #expect(!prompt.contains("--- Ticket"))
    }

    @Test("A long ticket is cut, an empty one says so")
    func length() {
        let long = String(repeating: "x", count: FullReview.mostTicketCharacters + 500)
        let cut = FullReview.requirements([ticket(long)])
        #expect(!cut.contains(long))
        #expect(cut.contains(String(repeating: "x", count: FullReview.mostTicketCharacters)))
        #expect(FullReview.requirements([ticket("  ")]).contains("(The ticket has no description.)"))
    }

    @Test("The panel says which ticket was read, and when none could be")
    func words() {
        #expect(FullReviewWords.tickets(["octo/server#318"]) == "octo/server#318")
        #expect(FullReviewWords.tickets([]) == "No ticket linked \u{2014} requirements not checked")
        #expect(FullReviewWords.tickets([], unread: ["octo/server#9"])
            == "could not read octo/server#9 \u{2014} requirements not checked")
        #expect(FullReviewWords.tickets(["octo/server#318"], unread: ["octo/server#9"])
            == "octo/server#318; could not read octo/server#9")
    }
}

@Suite("Drawing a file in the tree by its kind")
struct FileIconTests {
    @Test("Tests, prose, pictures and configuration are told apart before the language")
    func kinds() {
        #expect(FileIcon.of("tests/Session/SessionHandlerTest.php").symbol == "testtube.2")
        #expect(FileIcon.of("web/app.spec.ts").symbol == "testtube.2")
        #expect(FileIcon.of("README.md").symbol == "doc.richtext")
        #expect(FileIcon.of("img/logo.svg").symbol == "photo")
        #expect(FileIcon.of("composer.lock").symbol == "lock")
        #expect(FileIcon.of("composer.json").symbol == "shippingbox")
    }

    @Test("Code is one shape in a colour per language; the unknown is a plain page")
    func languages() {
        #expect(FileIcon.of("src/A.php") == FileIcon(symbol: FileIcon.code, color: .indigo))
        #expect(FileIcon.of("src/a.ts").color == .blue)
        #expect(FileIcon.of("config/app.yml").symbol == "gearshape")
        #expect(FileIcon.of("data/latest.json").symbol == "curlybraces")
        #expect(FileIcon.of("LICENSE").symbol == "doc")
    }
}
