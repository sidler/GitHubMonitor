import Foundation
import Testing
@testable import GitHubMonitorKit

@Suite("Reading which files are ticked off")
struct ViewedFilesQueryTests {
    private func payload(
        _ nodes: [[String: Any]], next: String? = nil
    ) -> [String: Any] {
        [
            "node": [
                "files": [
                    "pageInfo": ["hasNextPage": next != nil, "endCursor": next as Any],
                    "nodes": nodes,
                ],
            ],
        ]
    }

    /// GitHub's three answers, not two. `DISMISSED` is the one that must
    /// not be flattened into "not viewed": it means the file changed after
    /// it was ticked, which is the file most worth reading again.
    @Test(
        "All three states are read across",
        arguments: [
            ("VIEWED", FileViewedState.viewed),
            ("UNVIEWED", .unviewed),
            ("DISMISSED", .dismissed),
        ]
    )
    func states(raw: String, expected: FileViewedState) {
        let page = ViewedFilesQuery.page(
            from: payload([["path": "a.swift", "viewerViewedState": raw]])
        )
        #expect(page.states["a.swift"] == expected)
    }

    /// A state this app does not know is not a tick.
    @Test("An unfamiliar answer counts as not viewed")
    func unknown() {
        #expect(FileViewedState(apiValue: "SOMETHING_NEW") == .unviewed)
        #expect(FileViewedState(apiValue: nil) == .unviewed)
    }

    @Test("Only a plain tick folds the patch away")
    func folding() {
        #expect(FileViewedState.viewed.isFolded)
        #expect(!FileViewedState.unviewed.isFolded)
        // The whole point of the state: it needs reading, so it stays open.
        #expect(!FileViewedState.dismissed.isFolded)
    }

    @Test("A page says where to carry on, and the last one does not")
    func paging() {
        let more = ViewedFilesQuery.page(
            from: payload([["path": "a", "viewerViewedState": "VIEWED"]], next: "cursor-1")
        )
        #expect(more.cursor == "cursor-1")
        #expect(ViewedFilesQuery.page(from: payload([])).cursor == nil)
    }

    @Test("An answer that is not a pull request is empty, not a crash")
    func notAPullRequest() {
        #expect(ViewedFilesQuery.page(from: ["node": [:]]).states.isEmpty)
        #expect(ViewedFilesQuery.page(from: [:]).states.isEmpty)
    }

    /// Both mutations exist and differ; sending the wrong one would tick a
    /// file the reviewer just untucked.
    @Test("Setting and clearing are different mutations")
    func mutations() {
        #expect(ViewedFilesQuery.document(setting: true).contains("markFileAsViewed"))
        #expect(ViewedFilesQuery.document(setting: false).contains("unmarkFileAsViewed"))
        #expect(!ViewedFilesQuery.document(setting: true).contains("unmarkFileAsViewed"))
    }

    @Test("The query asks for the page and the budget")
    func document() {
        #expect(ViewedFilesQuery.document.contains("viewerViewedState"))
        #expect(ViewedFilesQuery.document.contains("rateLimit"))
        #expect(ViewedFilesQuery.document.contains("$after"))
    }
}

@MainActor
@Suite("What the diff makes of the ticks")
struct ViewedFilesStateTests {
    private func state() -> AppState {
        AppState(settings: Settings(store: TestDefaults.make()))
    }

    private func file(_ path: String) -> ChangedFile {
        ChangedFile(path: path, additions: 1, deletions: 0, change: .modified, patch: "@@")
    }

    @Test("A file nobody has ticked is not viewed")
    func unknownFile() {
        #expect(state().viewedState(of: "a.swift", in: "pr-1") == .unviewed)
    }

    @Test("The ticks are kept apart per pull request")
    func perPullRequest() {
        let state = state()
        state.viewedFiles["pr-1"] = ["a.swift": .viewed]
        #expect(state.viewedState(of: "a.swift", in: "pr-1") == .viewed)
        #expect(state.viewedState(of: "a.swift", in: "pr-2") == .unviewed)
    }

    /// The header says "n of m viewed", and a file changed since it was
    /// ticked is not one of the n -- it is waiting to be read again.
    @Test("Only plain ticks count towards the progress")
    func progress() {
        let state = state()
        let files = [file("a"), file("b"), file("c")]
        state.viewedFiles["pr-1"] = ["a": .viewed, "b": .dismissed]
        #expect(state.viewedCount(of: files, in: "pr-1") == 1)
    }

    /// Counted over the files on screen, so it cannot claim more than it
    /// shows when the patch list was cut short at the cap.
    @Test("Progress counts the files shown, not the ticks held")
    func progressIsBounded() {
        let state = state()
        state.viewedFiles["pr-1"] = ["a": .viewed, "gone.swift": .viewed]
        #expect(state.viewedCount(of: [file("a")], in: "pr-1") == 1)
    }
}

@Suite("The changelog the app shows")
struct ChangelogTests {
    /// The file the app ships is the file in the repository; a second copy
    /// written out in Swift would be the one that goes stale.
    @Test("The repository's changelog names the released versions")
    func repositoryFile() throws {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // GitHubMonitorKitTests
            .deletingLastPathComponent()   // Tests
            .deletingLastPathComponent()   // repository root
            .appendingPathComponent("CHANGELOG.md")
        let text = try String(contentsOf: url, encoding: .utf8)

        #expect(text.contains("## 2.19.1"))
        #expect(text.contains("## 2.18.0"))
        #expect(text.contains("## 2.17.0"))
        #expect(text.contains("## 2.16.0"))
        #expect(text.contains("## 2.15.0"))
        #expect(text.contains("## 2.14.0"))
        #expect(text.contains("## 2.11.0"))
        #expect(text.contains("## 2.10.0"))
        #expect(text.contains("## 2.9.1"))
        #expect(text.contains("## 2.9.0"))
        #expect(text.contains("## 2.8.0"))
        #expect(text.contains("## 2.7.0"))
        #expect(text.contains("## 2.6.0"))
        #expect(text.contains("## 2.5.0"))
        #expect(text.contains("## 2.4.0"))
        #expect(text.contains("## 2.3.1"))
        #expect(text.contains("## 2.3.0"))
        #expect(text.contains("## 2.2.0"))
        #expect(text.contains("## 2.1.0"))
        #expect(text.contains("## 2.0.0"))
        #expect(text.contains("## 1.8.1"))
        #expect(text.contains("## 1.8.0"))
        #expect(text.contains("## 1.7.0"))
        #expect(text.contains("## 1.6.1"))
        #expect(text.contains("## 1.6.0"))
        #expect(text.contains("## 1.5.0"))
        #expect(text.contains("## 1.4.0"))
        #expect(text.contains("## 1.3.0"))
        #expect(text.contains("## 1.2.0"))
        #expect(text.contains("## 1.1.0"))
        #expect(text.contains("## 0.1.0"))
        // Newest first, which is what the window title relies on. The
        // "Unreleased" heading above them is not a version and is skipped.
        #expect(Changelog.newestVersion(in: text) == "2.19.1")
    }

    @Test("The newest version is the first heading, whatever follows it")
    func newest() {
        #expect(Changelog.newestVersion(in: "# Changelog\n\n## 2.0\n\ntext\n\n## 1.0") == "2.0")
        #expect(Changelog.newestVersion(in: "# Changelog\n\nno versions yet") == nil)
        #expect(Changelog.newestVersion(in: "") == nil)
        // A heading that is not a version number is not a version.
        #expect(Changelog.newestVersion(in: "## Unreleased\n\n## 3.2.1") == "3.2.1")
    }

    /// A build that forgot to copy the file should say so rather than open
    /// an empty window.
    @Test("A bundle without one says so")
    func missing() {
        let text = Changelog.text(in: Bundle(for: TestAnchor.self))
        #expect(text.contains("does not carry one"))
    }
}

/// Only here to name a bundle that has no changelog in it.
private final class TestAnchor {}

@Suite("Where the diff goes when a file is ticked off")
struct DiffNavigationTests {
    private let files = ["a.swift", "b.swift", "c.swift"].map {
        ChangedFile(path: $0, additions: 1, deletions: 0, change: .modified, patch: "@@")
    }

    private func destination(
        ticking ticked: String, folding: Bool = true, folded: Set<String> = []
    ) -> String? {
        DiffNavigation.destination(
            ticking: ticked, folding: folding, in: files, isFolded: { folded.contains($0) }
        )
    }

    /// The case this exists for: fold away what you just read, and the next
    /// file starts at its first line rather than wherever the shrinking
    /// column happens to leave it.
    @Test("Ticking the file being read moves to the next one")
    func movesOn() {
        #expect(destination(ticking: "a.swift", folded: ["a.swift"]) == "b.swift")
    }

    /// Every tick moves, not only the one at the top. A header is pinned
    /// to the top of the view or sitting under the last line of the file
    /// above it, and which of the two depends on how long that file was
    /// -- so a tick that left the scroll alone left the next checkbox
    /// somewhere else, and ticking a diff off was forty separate aims.
    @Test("Ticking a file further down moves too")
    func movesFromAnywhere() {
        #expect(destination(ticking: "b.swift", folded: ["b.swift"]) == "c.swift")
    }

    /// A file already ticked has nothing to read and nothing to tick, so
    /// stopping on it is a stop at nothing.
    @Test("It passes over files already ticked off")
    func skipsFolded() {
        #expect(destination(ticking: "a.swift", folded: ["a.swift", "b.swift"]) == "c.swift")
    }

    /// Unfolding is the opposite request: you want to see that file, so
    /// moving away from it would be exactly wrong.
    @Test("Unticking never moves")
    func unfolding() {
        #expect(destination(ticking: "a.swift", folding: false) == nil)
    }

    /// Nothing open follows it, so it keeps itself rather than leaving the
    /// landing place to whatever the layout does as it shrinks.
    @Test("The last one open lands on its own header")
    func lastOpen() {
        #expect(destination(ticking: "c.swift", folded: ["c.swift"]) == "c.swift")
        #expect(
            destination(ticking: "a.swift", folded: ["a.swift", "b.swift", "c.swift"])
                == "a.swift"
        )
    }

    /// The next file as listed, even where it is one already ticked off.
    /// Skipping to the next unviewed file is a second guess nobody asked
    /// for -- the same reason opening a diff does not jump to one either.
    @Test("The next file is the next one, viewed or not")
    func doesNotSkip() {
        #expect(DiffNavigation.file(after: "a.swift", in: files) == "b.swift")
        #expect(DiffNavigation.file(after: "c.swift", in: files) == nil)
        // A path the list does not hold cannot send anybody anywhere.
        #expect(DiffNavigation.file(after: "gone.swift", in: files) == nil)
        // A path the list does not hold cannot send anybody anywhere
        // on a tick either.
        #expect(destination(ticking: "gone.swift") == nil)
    }
}

/// When the app has something to point at, and when it has not.
///
/// The rule is about what *this reader* has seen, not about what the
/// bundle holds: an update installed while the app was not running --
/// which is every update, since `brew upgrade` replaces the bundle under
/// it -- still has to announce itself the next time it starts.
@MainActor
@Suite("Whether the changelog has something unread in it")
struct ChangelogMarkTests {
    @Test("A version other than the one last read is worth pointing at")
    func afterAnUpdate() {
        #expect(Changelog.unseen(shipped: "2.10.0", seen: "2.9.1") == "2.10.0")
    }

    @Test("Having read it is the end of it")
    func read() {
        #expect(Changelog.unseen(shipped: "2.10.0", seen: "2.10.0") == nil)
    }

    /// The first launch on a machine. Nothing is announced; the version is
    /// recorded instead, so that the *next* update is the first one marked.
    @Test("A fresh install announces nothing")
    func fresh() {
        #expect(Changelog.unseen(shipped: "2.10.0", seen: nil) == nil)
    }

    /// A build that forgot to copy the file. The window already says so
    /// plainly when it is opened; nothing should push anybody towards it.
    @Test("A build without a changelog has nothing to say")
    func noChangelog() {
        #expect(Changelog.unseen(shipped: nil, seen: "2.9.1") == nil)
        #expect(Changelog.unseen(shipped: nil, seen: nil) == nil)
    }

    /// Different rather than newer, deliberately: as text "2.9.1" sorts
    /// above "2.10.0", and a version parser written to decide whether a
    /// menu item wears a dot would be the wrong trade. Going back to an
    /// older build is worth a look at its changelog too.
    @Test("Going back a version is also something to point at")
    func downgrade() {
        #expect(Changelog.unseen(shipped: "2.9.1", seen: "2.10.0") == "2.9.1")
    }

    @Test("What has been read survives a restart")
    func remembered() {
        let store = TestDefaults.make()
        let settings = Settings(store: store)
        #expect(settings.seenChangelogVersion == nil)

        settings.seenChangelogVersion = "2.10.0"
        #expect(Settings(store: store).seenChangelogVersion == "2.10.0")
    }
}
