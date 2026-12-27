import AppKit
import SwiftUI
import Testing

@testable import GitHubMonitorKit

/// The review window's content, laid out in a window.
///
/// What each part shows is tested where it is worked out. This is for the
/// parts together: that a review with everything in it can be drawn.
@Suite("A review with everything in it", .serialized)
@MainActor
struct DiffOverlayTests {
    private static let repository = "octo/server"

    private let files: [ChangedFile] = {
        let block = ["let total = items.reduce(0, +)", "guard total > limit else { return }", "report(total, to: owner)"]
        return [
            ChangedFile(
                path: "Sources/Billing/Invoice.swift", additions: 6, deletions: 1, change: .modified,
                patch: "@@ -1,4 +1,9 @@\n import Foundation\n-func send() {\n+func send(to owner: Owner) {\n"
                    + block.map { "+    " + $0 }.joined(separator: "\n") + "\n+    owner.notify()\n }\n // end",
                blob: "a"
            ),
            ChangedFile(
                path: "Sources/Billing/Report.swift", additions: 0, deletions: 3, change: .modified,
                patch: "@@ -10,5 +10,2 @@\n func report() {\n" + block.map { "-" + $0 }.joined(separator: "\n") + "\n }",
                blob: "b"
            ),
            ChangedFile(
                path: "Package.resolved", additions: 900, deletions: 800, change: .modified,
                patch: "@@ -1 +1 @@\n-1\n+2", blob: "c"
            ),
            ChangedFile(
                path: "Web/logo.png", additions: 0, deletions: 0, change: .modified, patch: nil, blob: "d"
            ),
        ]
    }()

    private func state() throws -> (AppState, RefreshController, PullRequestItem, OpenedDiff) {
        let state = AppState(settings: Settings(store: TestDefaults.make()))
        let item = PullRequestItem(
            id: "P1", number: 7, title: "Report by owner", repository: Self.repository, author: "mira",
            authorAvatarURL: nil, url: URL(string: "https://github.com/octo/server/pull/7")!,
            isDraft: false, createdAt: .now, updatedAt: .now, reviewDecision: .reviewRequired,
            checks: .failure, headCommit: "head", viewerDidAuthor: false, viewerReview: nil,
            isAutoMergeArmed: false
        )
        state.visiting = [item]
        state.pullRequestCommits["P1"] = .loaded(["head", "two", "one"].enumerated().map { index, oid in
            PullRequestCommit(
                oid: oid, abbreviated: oid, headline: "Step \(3 - index)", author: "mira",
                committedAt: .now, parent: ["two", "one", "root"][index]
            )
        })
        state.checkAnnotations["P1"] = CheckAnnotations(commit: "head", all: [
            CheckAnnotation(
                id: "1", check: "lint", level: .failure, path: "Sources/Billing/Invoice.swift", line: 6,
                title: nil, message: "cannot find 'owner' in scope"
            ),
            CheckAnnotation(
                id: "2", check: "lint", level: .warning, path: "Sources/Billing/Invoice.swift", line: 90,
                title: "Unused", message: "never read"
            ),
        ])
        state.reviewFacts["P1"] = ReviewFacts(
            commit: "head", base: "base", generated: ["Package.resolved": true],
            owned: ["Sources/Billing/Report.swift": ["@octo/billing"]]
        )
        state.viewedFiles["P1"] = ["Sources/Billing/Report.swift": .unviewed, "Package.resolved": .viewed]
        let picture = try #require(NSImage(systemSymbolName: "star", accessibilityDescription: nil)?.tiffRepresentation)
        for source in [DiffImageSource.blob(repository: Self.repository, sha: "d"),
            .file(repository: Self.repository, path: "Web/logo.png", commit: "base")]
        { state.diffImages[source] = .loaded(picture) }
        let opened = OpenedDiff(
            pullRequestID: "P1", path: nil, files: files, url: item.url, commit: "head"
        )
        state.openDiff(opened)
        return (state, RefreshController(state: state), item, opened)
    }

    private func draw(
        _ overlay: some View, after jump: DiffJump? = nil
    ) async throws -> NSBitmapImageRep {
        let view = NSHostingView(rootView: overlay)
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1200, height: 760), styleMask: [.titled],
            backing: .buffered, defer: false
        )
        window.isReleasedWhenClosed = false
        window.contentView = view
        window.orderFront(nil)
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(500))
        if let jump {
            NotificationCenter.default.post(
                name: .diffJump, object: nil, userInfo: ["jump": jump.rawValue, "pullRequest": "P1"]
            )
        }
        try await Task.sleep(for: .milliseconds(400))
        view.layoutSubtreeIfNeeded()
        let picture = try #require(view.bitmapImageRepForCachingDisplay(in: view.bounds))
        view.cacheDisplay(in: view.bounds, to: picture)
        return picture
    }

    private func overlay(
        _ state: AppState, _ controller: RefreshController, _ item: PullRequestItem, _ opened: OpenedDiff,
        layout: DiffLayout,
        editor: @escaping (String, Int, @escaping @Sendable (RepositoryClones.Stage) async -> Void) async -> String?
            = { _, _, _ in nil }
    ) -> DiffOverlay {
        let around = DiffSurroundings(
            state: state, controller: controller, item: item, opened: opened, openInEditor: editor
        )
        return DiffOverlay(
            files: around.changes?.files ?? opened.files, pullRequest: opened.url, pullRequestID: "P1",
            startingPath: nil, close: {}, layout: layout,
            viewed: ViewedFiles(app: state, pullRequestID: "P1", toggle: { _ in }),
            allFiles: opened.files, around: around, boxes: DraftBoxes()
        )
    }

    @Test("In one column and in two", arguments: DiffLayout.allCases)
    func everything(layout: DiffLayout) async throws {
        let (state, controller, item, opened) = try state()
        let picture = try await draw(
            overlay(state, controller, item, opened, layout: layout)
        )
        #expect(picture.pixelsWide > 0)
    }

    @Test("With who wrote each line beside it", arguments: DiffLayout.allCases)
    func blame(layout: DiffLayout) async throws {
        let (state, controller, item, opened) = try state()
        let shown = state.settings.showsBlame
        defer { state.settings.showsBlame = shown }
        state.settings.showsBlame = false
        let before = try await draw(overlay(state, controller, item, opened, layout: layout))

        func origin(_ lines: ClosedRange<Int>, _ author: String, days: Double) -> LineOrigin {
            LineOrigin(
                lines: lines, abbreviated: author, headline: "Bill it", author: author, avatarURL: nil,
                date: .now.addingTimeInterval(-days * 86_400), url: nil, pullRequest: nil
            )
        }
        for file in files {
            state.lineOrigins[FileAtCommit(commit: "head", path: file.path)] = .loaded([
                origin(1...1, "mira", days: 900), origin(2...6, "jo", days: 2), origin(7...20, "mira", days: 900),
            ])
            state.lineOrigins[FileAtCommit(commit: "base", path: file.path)] = .loaded([
                origin(1...20, "a-rather-long-name", days: 400),
            ])
        }
        state.settings.showsBlame = true
        let after = try await draw(overlay(state, controller, item, opened, layout: layout))
        #expect(after.tiffRepresentation != before.tiffRepresentation)
    }

    @MainActor
    private final class Asked {
        var paths: [String] = []
    }

    @Test("With the keys that open something over it or under it", arguments: [
        DiffJump.quickOpen, .openInEditor, .nextChange, .blame,
    ])
    func jumps(jump: DiffJump) async throws {
        let (state, controller, item, opened) = try state()
        let asked = Asked()
        let review = overlay(state, controller, item, opened, layout: .unified) { path, _, progress in
            asked.paths.append(path)
            await progress(.fetching)
            return "There is no checkout."
        }
        let before = try await draw(review)
        let after = try await draw(review, after: jump)
        #expect(after.tiffRepresentation != before.tiffRepresentation)
        #expect(asked.paths == (jump == .openInEditor ? ["Sources/Billing/Invoice.swift"] : []))
    }

    @Test("A comment with reactions")
    func reactions() async throws {
        let (state, controller, _, _) = try state()
        let comment = IssueComment(
            id: "C1", author: "mira", avatarURL: nil, createdAt: .now, body: "Looks good.",
            reactions: [
                Reaction(kind: .thumbsUp, count: 2, isMine: true), Reaction(kind: .eyes, count: 1, isMine: false),
            ],
            canReact: true
        )
        let view = CommentBody(comment: comment)
            .environment(\.conversationWriting, ConversationWriting(
                state: state, controller: controller, repository: Self.repository
            ))
            .padding()
            .frame(width: 300, height: 120)
        #expect(try await draw(view).pixelsWide > 0)
    }

    @Test("One commit of it, which is read only where it is not the newest")
    func commit() async throws {
        let (state, controller, item, opened) = try state()
        guard case .loaded(let commits) = state.pullRequestCommits["P1"] else { return }
        let range = try #require(CommitRange(from: "two", to: "two", in: commits))
        state.readingCommits["P1"] = range
        state.commitChanges[try #require(range.span(in: Self.repository))] = .files([files[1]])
        let around = DiffSurroundings(
            state: state, controller: controller, item: item, opened: opened, openInEditor: { _, _, _ in nil }
        )
        #expect(around.isPast)
        #expect(around.base == "one")
        #expect(around.annotations == nil)
        let picture = try await draw(overlay(state, controller, item, opened, layout: .unified))
        #expect(picture.pixelsWide > 0)
    }
}
