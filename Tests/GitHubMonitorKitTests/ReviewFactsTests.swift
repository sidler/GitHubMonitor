import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Who owns a file")
struct CodeOwnersTests {
    @Test(
        "Patterns as GitHub reads them",
        arguments: [
            ("*", "a/b.php", true),
            ("*.js", "a/b.js", true),
            ("*.js", "a/b.jsx", false),
            ("/build/logs/", "build/logs/x/y.log", true),
            ("/build/logs/", "a/build/logs/x.log", false),
            ("docs/*", "docs/a.md", true),
            ("docs/*", "docs/sub/a.md", false),
            ("apps/", "x/apps/y/z.php", true),
            ("/docs/", "docs/a.md", true),
            ("/apps/github", "apps/github/x.php", true),
            ("**/logs", "build/logs/x.log", true),
            ("**/logs", "logs/x.log", true),
            ("a/**/b.php", "a/x/y/b.php", true),
            ("a/**", "a/x/y/b.php", true),
            ("config", "config", true),
            ("config/", "config", false),
        ]
    )
    func patterns(pattern: String, path: String, fits: Bool) {
        #expect(CodeOwners.fits(pattern, path) == fits)
    }

    @Test("The last rule that fits counts, and one without owners takes them away")
    func last() {
        let owners = CodeOwners("""
        # everybody
        *       @octo/all
        /src/   @mira @octo/core # the core
        /src/generated/
        """)
        #expect(owners.owners(of: "README.md") == ["@octo/all"])
        #expect(owners.owners(of: "src/a.php") == ["@mira", "@octo/core"])
        #expect(owners.owners(of: "src/generated/a.php").isEmpty)
        #expect(owners.owners(of: "src/a.php", among: ["octo/core"]) == ["@octo/core"])
        #expect(owners.owners(of: "src/a.php", among: ["noa"]).isEmpty)
    }

    @Test("Teams are only asked about where one owns a file")
    func teams() {
        let owners = CodeOwners("* @mira a/b@octo.dev\n/ai/ @octo/ai")
        #expect(owners.namesTeam(among: ["x.php", "ai/a.php"]))
        #expect(!owners.namesTeam(among: ["x.php"]))
    }
}

@Suite("How far a review has got")
struct ReadProgressTests {
    private func file(_ path: String, _ lines: Int) -> ChangedFile {
        ChangedFile(path: path, additions: lines, deletions: 0, change: .modified, patch: nil)
    }

    @Test("Counted in lines, without what a tool wrote")
    func lines() {
        let files = [file("a.php", 90), file("b.php", 10), file("composer.lock", 4_000)]
        let progress = ReadProgress(
            of: files, isGenerated: { GeneratedFiles.isGenerated($0, known: [:]) }, isRead: { $0 == "a.php" }
        )
        #expect(progress.percent == 90)
        #expect(progress.filesRead == 1)
        #expect(progress.files == 2)
        #expect(progress.generated == 1)
        #expect(!progress.isComplete)
    }

    @Test("Never a hundred before the last file")
    func almost() {
        let progress = ReadProgress(
            of: [file("a", 5_000), file("b", 0)], isGenerated: { _ in false }, isRead: { $0 == "a" }
        )
        #expect(progress.percent == 99)
    }

    @Test("GitHub's word on a generated file wins either way")
    func known() {
        #expect(!GeneratedFiles.isGenerated("yarn.lock", known: ["yarn.lock": false]))
        #expect(GeneratedFiles.isGenerated("src/a.php", known: ["src/a.php": true]))
        #expect(GeneratedFiles.isGenerated("web/app.min.js", known: [:]))
    }
}

@Suite("What GitHub says around a diff")
struct ReviewFactsQueryTests {
    @Test("The first CODEOWNERS there is counts")
    func owners() {
        let base = ReviewFactsQuery.base(from: ["node": [
            "baseRefOid": "b1",
            "baseRef": ["target": [
                "o0": NSNull(),
                "o1": ["object": ["text": "* @mira"]],
                "o2": ["object": ["text": "* @noa"]],
            ]],
        ]])
        #expect(base.commit == "b1")
        #expect(base.owners?.owners(of: "x") == ["@mira"])
    }

    /// What GitHub answers for a repository with one CODEOWNERS: the file,
    /// and an error for each place without one.
    @Test("A place without a CODEOWNERS does not lose the one there is")
    func missingPlaces() async throws {
        let body = Data(#"""
        {"data":{"node":{"baseRefOid":"b1","baseRef":{"target":{
          "o0":{"object":{"text":"* @mira"}},"o1":null,"o2":null}}}},
         "errors":[
          {"type":"NOT_FOUND","path":["node","baseRef","target","o1"],
           "message":"Could not resolve file for path 'CODEOWNERS'."},
          {"type":"NOT_FOUND","path":["node","baseRef","target","o2"],
           "message":"Could not resolve file for path 'docs/CODEOWNERS'."}]}
        """#.utf8)
        let stub = StubGitHub.answering([.init(body: body)])
        let service = GitHubService(token: "t", session: stub.session)
        let base = try await service.reviewBase(pullRequestID: "pr")
        #expect(base.commit == "b1")
        #expect(base.owners?.owners(of: "x") == ["@mira"])
    }

    @Test("Any other failure is still one")
    func otherFailures() async {
        let body = Data(#"""
        {"data":{"node":null},"errors":[{"type":"NOT_FOUND","path":["node"],
         "message":"Could not resolve to a node with the global id of 'pr'."}]}
        """#.utf8)
        let stub = StubGitHub.answering([.init(body: body)])
        let service = GitHubService(token: "t", session: stub.session)
        await #expect(throws: GitHubError.self) {
            _ = try await service.reviewBase(pullRequestID: "pr")
        }
    }

    @Test("Somebody's teams, and the ones above them")
    func teams() {
        let found = ReviewFactsQuery.teams(from: ["repositoryOwner": ["teams": ["nodes": [
            ["combinedSlug": "octo/ai", "ancestors": ["nodes": [["combinedSlug": "octo/dev"]]]],
            ["combinedSlug": "octo/dev", "ancestors": ["nodes": [[String: Any]]()]],
        ]]]])
        #expect(found == ["octo/ai", "octo/dev"])
    }

    @Test("Generated files by the place they were asked in")
    func generated() {
        let found = ReviewFactsQuery.generated(
            from: ["repository": ["object": ["f0": ["isGenerated": true], "f1": NSNull()]]],
            asked: ["a", "b"]
        )
        #expect(found == ["a": true])
        #expect(ReviewFactsQuery.generatedDocument(count: 2).contains("f1: file(path: $p1) { isGenerated }"))
    }

    @Test("What a check said, once per line however many builds said it")
    func annotations() {
        let note: [String: Any] = [
            "annotationLevel": "FAILURE", "title": "", "message": "undefined", "path": "a.php",
            "location": ["end": ["line": 7]],
        ]
        let read = AnnotationQuery.annotations(from: ["node": ["commits": ["nodes": [["commit": [
            "oid": "h1",
            "statusCheckRollup": ["contexts": ["nodes": [
                ["name": "phpstan 8.3", "annotations": ["nodes": [note]]],
                ["name": "phpstan 8.4", "annotations": ["nodes": [
                    note, note.merging(["path": ".github"]) { $1 },
                ]]],
                [:],
            ]]],
        ]]]]]])
        #expect(read?.commit == "h1")
        #expect(read?.all.count == 1)
        #expect(read?.byLine["a.php"]?[7]?.first?.check == "phpstan 8.3")
        #expect(read?.all.first?.title == nil)
    }

    @Test("The commit a line goes back to, from what git says of it")
    func origins() {
        let first = String(repeating: "a", count: 40), second = String(repeating: "b", count: 40)
        let said = """
        \(first) 3 5 3
        author Mira Lind
        author-mail <12+mira@users.noreply.github.com>
        author-time 1
        committer GitHub
        committer-time 1700000000
        summary Fix it (#4)
        filename a.php
        \(second) 1 1 2
        author Arun
        author-mail <arun@example.com>
        committer-time 1600000000
        summary 1 2 3\r
        boundary
        filename old name.php
        \(first) 9 9 1
        filename a.php

        """
        let origins = GitBlame.origins(from: Data(said.utf8), repository: "o/r")
        #expect(origins.map(\.lines) == [1...2, 5...7, 9...9])
        let state = LineOriginsState.loaded(origins)
        let mira = state.origin(of: 6)
        #expect(mira?.author == "mira")
        #expect(mira?.avatarURL?.absoluteString == "https://avatars.githubusercontent.com/u/12")
        #expect(mira?.date == Date(timeIntervalSince1970: 1_700_000_000))
        #expect(mira?.url?.absoluteString == "https://github.com/o/r/commit/\(first)")
        #expect(mira?.pullRequest?.title == "Fix it")
        #expect(mira?.pullRequest?.url.absoluteString == "https://github.com/o/r/pull/4")
        #expect(state.origin(of: 9)?.headline == "Fix it (#4)")
        let arun = state.origin(of: 1)
        #expect(arun?.author == "Arun")
        #expect(arun?.avatarURL == nil)
        #expect(arun?.pullRequest == nil)
        #expect(state.origin(of: 3) == nil)
    }

    @Test("A line is found among many ranges, and none where there is a hole")
    func manyOrigins() {
        let said = [9...9, 1...3, 4...7].map { lines in
            "\(String(repeating: String(lines.lowerBound), count: 40)) 1 \(lines.lowerBound) \(lines.count)\n"
        }.joined()
        let state = LineOriginsState.loaded(GitBlame.origins(from: Data(said.utf8), repository: "o/r"))
        #expect((0...10).map { state.origin(of: $0)?.abbreviated.first }
            == [nil, "1", "1", "1", "4", "4", "4", "4", nil, "9", nil])
    }

    @Test("The two pictures of a file, by what happened to it")
    func pictures() {
        func file(_ change: ChangedFile.Change, previous: String? = nil) -> ChangedFile {
            ChangedFile(
                path: "a b.png", additions: 0, deletions: 0, change: change, patch: nil, blob: "s1",
                previousPath: previous
            )
        }
        let blob = DiffImageSource.blob(repository: "o/r", sha: "s1")
        #expect(DiffImages.sources(of: file(.added), in: "o/r", base: "b").before == nil)
        #expect(DiffImages.sources(of: file(.removed), in: "o/r", base: "b").before == blob)
        #expect(DiffImages.sources(of: file(.removed), in: "o/r", base: "b").after == nil)
        let renamed = DiffImages.sources(of: file(.modified, previous: "old.png"), in: "o/r", base: "b")
        #expect(renamed.before == .file(repository: "o/r", path: "old.png", commit: "b"))
        #expect(renamed.after == blob)
        #expect(DiffImageSource.file(repository: "o/r", path: "a b.png", commit: "b").url?.absoluteString
            == "https://api.github.com/repos/o/r/contents/a%20b.png?ref=b")
        #expect(DiffImages.isImage("x/Logo.PNG"))
        #expect(!DiffImages.isImage("x/logo.svg"))
    }
}

@Suite("Reactions")
struct ReactionTests {
    @Test("Only the ones somebody left are read")
    func reads() {
        let reactions = ReactionQuery.reactions(from: ["reactionGroups": [
            ["content": "THUMBS_UP", "viewerHasReacted": true, "reactors": ["totalCount": 2]],
            ["content": "EYES", "viewerHasReacted": false, "reactors": ["totalCount": 0]],
            ["content": "SOMETHING_NEW", "reactors": ["totalCount": 1]],
        ]])
        #expect(reactions == [Reaction(kind: .thumbsUp, count: 2, isMine: true)])
    }

    @Test("Adding and taking back, in GitHub's order")
    func toggles() {
        let eyes = Reaction(kind: .eyes, count: 1, isMine: false)
        let added = Reaction.after([eyes], setting: .thumbsUp, to: true)
        #expect(added == [Reaction(kind: .thumbsUp, count: 1, isMine: true), eyes])
        #expect(Reaction.after(added, setting: .thumbsUp, to: true) == added)
        #expect(Reaction.after(added, setting: .thumbsUp, to: false) == [eyes])
        #expect(Reaction.after([eyes], setting: .eyes, to: false) == [eyes])
    }
}

@Suite("Remarks on a whole file")
@MainActor
struct AboutFileTests {
    @Test("One has no line in the patch, whatever number comes with it")
    func placed() throws {
        let node: [String: Any] = [
            "id": "T1", "path": "a", "line": 1, "diffSide": "RIGHT", "subjectType": "FILE",
            "comments": ["nodes": [["id": "C1", "body": "split this up", "createdAt": "2026-10-16T08:00:00Z"]]],
        ]
        let thread = try #require(ReviewThreadsQuery.thread(from: node))
        #expect(thread.isAboutFile)
        #expect(ReviewThreadPlacement.placed([thread], in: "a", patch: "@@ -1 +1 @@\n-x\n+y").isEmpty)
    }
}
