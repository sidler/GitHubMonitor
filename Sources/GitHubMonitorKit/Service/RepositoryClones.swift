import Foundation

/// The app's own clones of the repositories it reviews, and the working
/// trees a full review reads.
///
/// The app's own rather than the reviewer's: their checkouts are where
/// they work, and a review that left worktree entries and fetched
/// `refs/pull/*` behind in them would be the app writing into somebody's
/// repository without asking. These live under one folder the settings
/// name, laid out as `<root>/owner/name/repo.git` with each review's
/// tree beside it, and nothing outside that folder is touched.
///
/// A bare, blobless clone, because nothing ever works in it: it is a
/// store that worktrees are checked out of. Blobless keeps the first
/// clone of a large repository to its history; the files a review
/// actually reads arrive when its tree is checked out.
public enum RepositoryClones {
    public enum Failure: LocalizedError, Equatable {
        case gitMissing
        case noRoot
        case failed(step: String, why: String)
        case refused(String)
        case commitMissing(String)
        case strangeTree(String)

        public var errorDescription: String? {
            switch self {
            case .gitMissing:
                "git was not found on this Mac. Install it with Homebrew or the Command Line Tools."
            case .noRoot:
                "No folder is set for the clones. Set one in Settings \u{2192} Full review."
            case .failed(let step, let why):
                "git could not \(step): \(why)"
            case .refused(let repository):
                "GitHub refused this app's token for \(repository). The token needs the repo scope, and access to the repository if it is private."
            case .commitMissing(let commit):
                "The pull request's commit \(commit.prefix(8)) is not on GitHub any more. Refresh and try again."
            case .strangeTree(let path):
                "\(path) no longer belongs to the app's clone, and may hold changes of yours. Move it away and try again."
            }
        }
    }

    // MARK: - Where things go

    /// The folder one repository's clone and trees live in.
    public static func folder(for repository: String, under root: URL) -> URL {
        repository.split(separator: "/").reduce(root) { $0.appendingPathComponent(String($1)) }
    }

    /// The clone itself.
    public static func store(for repository: String, under root: URL) -> URL {
        folder(for: repository, under: root).appendingPathComponent("repo.git")
    }

    /// The tree one pull request is read from, beside the clone.
    ///
    /// Named by the pull request's number, so a run that died part way
    /// leaves something the next run for the same pull request recognises
    /// and clears, rather than a scatter of names nobody can account for.
    public static func tree(for repository: String, number: Int, under root: URL) -> URL {
        folder(for: repository, under: root).appendingPathComponent("pr-\(number)")
    }

    /// The root the settings name, or the default where they name none.
    public static func root(from setting: String) -> URL {
        let asked = setting.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { return defaultRoot }
        return URL(fileURLWithPath: NSString(string: asked).expandingTildeInPath)
    }

    /// Where a Mac app keeps what it makes for itself.
    public static var defaultRoot: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("GitHubMonitor", isDirectory: true)
            .appendingPathComponent("Repos", isDirectory: true)
    }

    // MARK: - Finding git

    /// Where git is, or nil.
    ///
    /// Not `/usr/bin/git`, and not `PATH`, which leads there: on a Mac
    /// without the Command Line Tools that is a stub whose only job is to
    /// put an installer on screen -- in the middle of a review somebody
    /// started by pressing a button about something else entirely.
    public static func git(in places: [String] = known) -> URL? {
        Shell.find("git", in: places, path: nil)
    }

    public static let known = [
        "/opt/homebrew/bin/git",
        "/usr/local/bin/git",
        "/Library/Developer/CommandLineTools/usr/bin/git",
        "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
    ]

    // MARK: - Speaking to GitHub

    /// The environment git runs in: the account's token as a header for
    /// GitHub, and no prompt of any kind.
    ///
    /// Through the environment rather than the command line or a config
    /// file: arguments are visible to anybody who lists processes, and a
    /// file would outlive the run. `GIT_CONFIG_COUNT` is git's own way of
    /// setting configuration for one invocation and nothing else.
    ///
    /// Without a prompt because there is nobody to answer one -- a git
    /// asking for a password would wait for ever, and the review with it.
    static func environment(token: String?, base: [String: String] = [:]) -> [String: String] {
        var environment = base
        environment["GIT_TERMINAL_PROMPT"] = "0"
        environment["GCM_INTERACTIVE"] = "never"
        // Nothing from the reviewer's own setup that could rewrite the
        // address, sign, or hook into what happens here.
        environment["GIT_CONFIG_NOSYSTEM"] = "1"
        environment["GIT_CONFIG_GLOBAL"] = "/dev/null"
        if let token, !token.isEmpty {
            let basic = Data("x-access-token:\(token)".utf8).base64EncodedString()
            environment["GIT_CONFIG_COUNT"] = "1"
            environment["GIT_CONFIG_KEY_0"] = "http.https://github.com/.extraheader"
            environment["GIT_CONFIG_VALUE_0"] = "AUTHORIZATION: basic \(basic)"
        }
        return environment
    }

    /// Whether git stopped because GitHub turned the token away.
    ///
    /// git does not say so. Refused, it asks for a username -- which it
    /// may not, so what it reports is that it could not prompt. Read as
    /// it stands that is a sentence about terminals, and nobody would
    /// conclude from it that the token lacks access.
    static func refusal(_ said: String) -> Bool {
        let lowered = said.lowercased()
        return lowered.contains("could not read username")
            || lowered.contains("authentication failed")
            || lowered.contains("terminal prompts disabled")
            || lowered.contains("repository not found")
    }

    /// The address a repository is cloned from.
    static func remote(for repository: String) -> String {
        "https://github.com/\(repository).git"
    }

    // MARK: - Doing it

    /// A tree holding exactly this commit of this pull request, ready to
    /// be read.
    ///
    /// Clones the repository the first time and fetches after that. The
    /// pull request is fetched by its number from the base repository,
    /// where GitHub keeps every pull request's head whether it came from
    /// a branch or a fork -- so a fork needs no remote of its own. The
    /// tree is detached at the commit the review is of, not at the
    /// branch: a branch would move under a reading if somebody pushed
    /// during it, and two trees cannot both have one branch.
    ///
    /// `progress` says when the slow part starts, which is a first clone.
    public static func prepare(
        repository: String,
        number: Int,
        commit: String,
        under root: URL,
        token: String?,
        remote: String? = nil,
        into place: URL? = nil,
        progress: @escaping @Sendable (Stage) async -> Void = { _ in }
    ) async throws -> URL {
        guard let git = git() else { throw Failure.gitMissing }
        let environment = environment(
            token: token, base: ProcessInfo.processInfo.environment
        )
        let store = store(for: repository, under: root)
        let tree = place ?? tree(for: repository, number: number, under: root)
        let clone = Git(git: git, environment: environment, repository: repository, store: store)

        return try await gate.through(repository) {
            try await bring(commit, of: number, into: clone, from: remote, progress: progress)

            // Whatever an earlier run left behind for this pull request.
            await clear(tree, from: store, git: git, environment: environment)

            await progress(.checkingOut)
            try await clone.step(
                "check out #\(number)",
                ["worktree", "add", "--detach", "--quiet", tree.path, commit]
            )
            return tree
        }
    }

    /// git at work in one repository's clone.
    private struct Git: Sendable {
        let git: URL
        let environment: [String: String]
        let repository: String
        let store: URL

        /// Runs it in the clone, or in one of its trees.
        func run(
            in place: URL? = nil, _ arguments: [String], input: Data? = nil
        ) async throws -> Shell.Outcome {
            try await Shell.run(
                git, ["-C", (place ?? store).path] + arguments, environment: environment, input: input
            )
        }

        func step(_ named: String, in place: URL? = nil, _ arguments: [String]) async throws {
            try check(try await run(in: place, arguments), named)
        }

        func check(_ outcome: Shell.Outcome, _ named: String) throws {
            guard outcome.status == 0 else {
                if refusal(outcome.why) { throw Failure.refused(repository) }
                throw Failure.failed(step: named, why: outcome.why)
            }
        }

        /// What it answers, or nil where it has no answer.
        func answer(in place: URL? = nil, _ arguments: [String]) async throws -> String? {
            let outcome = try await run(in: place, arguments)
            guard outcome.status == 0 else { return nil }
            return String(decoding: outcome.output, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
    }

    /// Clones the repository or fetches into its clone, so that this commit
    /// of the pull request is there.
    private static func bring(
        _ commit: String, of number: Int, into git: Git, from remote: String?,
        progress: @Sendable (Stage) async -> Void
    ) async throws {
        let store = git.store
        if !FileManager.default.fileExists(atPath: store.appendingPathComponent("HEAD").path) {
            await progress(.cloning)
            try FileManager.default.createDirectory(
                at: store.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try? FileManager.default.removeItem(at: store)
            let source = remote ?? Self.remote(for: git.repository)
            // Not through `git.step`, which works in the clone.
            try git.check(
                try await Shell.run(
                    git.git, ["clone", "--bare", "--filter=blob:none", "--quiet", source, store.path],
                    environment: git.environment
                ),
                "clone \(git.repository)"
            )
        } else {
            await progress(.fetching)
        }

        try await git.step(
            "fetch pull request #\(number)",
            [
                "fetch", "--quiet", "--filter=blob:none", "origin",
                "+refs/pull/\(number)/head:refs/review/\(number)",
            ]
        )
        guard try await git.answer(["cat-file", "-e", "\(commit)^{commit}"]) != nil else {
            throw Failure.commitMissing(commit)
        }
    }

    /// Takes a review's tree away again, keeping the clone.
    ///
    /// Straight after the reading, every time: a tree is a few seconds to
    /// make from the clone and a whole working copy to keep, and one kept
    /// for every pull request ever reviewed is a folder that only grows.
    public static func release(_ tree: URL, repository: String, under root: URL) async {
        guard let git = git() else { return }
        let store = store(for: repository, under: root)
        let environment = environment(token: nil, base: ProcessInfo.processInfo.environment)
        await gate.through(repository) {
            await clear(tree, from: store, git: git, environment: environment)
        }
    }

    private static func clear(
        _ tree: URL, from store: URL, git: URL, environment: [String: String]
    ) async {
        if FileManager.default.fileExists(atPath: tree.path) {
            _ = try? await Shell.run(
                git, ["-C", store.path, "worktree", "remove", "--force", tree.path],
                environment: environment
            )
            // A tree git no longer knows -- a folder copied in, a run
            // killed between the two steps -- is not one `worktree
            // remove` will take, and leaving it would block the next one.
            try? FileManager.default.removeItem(at: tree)
        }
        _ = try? await Shell.run(
            git, ["-C", store.path, "worktree", "prune"], environment: environment
        )
    }

    // MARK: - A tree for the editor

    /// A pull request's files as an editor opens them.
    public struct EditorTree: Equatable, Sendable {
        public let folder: URL
        /// The commit it stands at, where that is not the one asked for:
        /// somebody has worked in it, so it was left as it is.
        public let keptAt: String?
    }

    /// The tree of one pull request that somebody reads in their editor.
    public static func editorTree(for repository: String, number: Int, under root: URL) -> URL {
        folder(for: repository, under: root).appendingPathComponent("edit-\(number)", isDirectory: true)
    }

    /// Where the app last put the editor's tree. A tree standing anywhere
    /// else has somebody's own commits in it.
    private static func mark(_ number: Int) -> String { "refs/editor/\(number)" }

    /// There while a tree is being made. One left behind says that nobody
    /// was ever handed the tree, so it can be cleared.
    private static func unfinished(_ number: Int) -> String { "refs/editor-unfinished/\(number)" }

    /// The pull request's files at this commit, to stay for as long as it
    /// is open.
    ///
    /// Apart from the review's tree, which goes when the review ends: an
    /// editor holds on to the files, and what is typed there is
    /// somebody's work. So this one follows the pull request only while
    /// nothing in it was touched.
    public static func prepareForEditor(
        repository: String,
        number: Int,
        commit: String,
        under root: URL,
        token: String?,
        remote: String? = nil,
        progress: @escaping @Sendable (Stage) async -> Void = { _ in }
    ) async throws -> EditorTree {
        guard let git = git() else { throw Failure.gitMissing }
        let environment = environment(
            token: token, base: ProcessInfo.processInfo.environment
        )
        let store = store(for: repository, under: root)
        let tree = editorTree(for: repository, number: number, under: root)
        let clone = Git(git: git, environment: environment, repository: repository, store: store)

        return try await gate.through(repository) {
            let isUnfinished = try await clone.answer(
                ["rev-parse", "--verify", "--quiet", unfinished(number)]
            ) != nil
            let isThere = FileManager.default.fileExists(atPath: tree.path) && !isUnfinished
            if isThere {
                // A folder the clone knows nothing of may hold somebody's
                // work: the clone was deleted beside it, say.
                guard let head = try await clone.answer(in: tree, ["rev-parse", "HEAD"]),
                    try await clone.answer(["rev-parse", "--verify", "--quiet", mark(number)]) != nil
                else { throw Failure.strangeTree(tree.path) }
                if head == commit { return EditorTree(folder: tree, keptAt: nil) }
                guard try await isUntouched(tree, number: number, in: clone) else {
                    return EditorTree(folder: tree, keptAt: head)
                }
            }

            try await bring(commit, of: number, into: clone, from: remote, progress: progress)
            await progress(.checkingOut)
            if isThere {
                try await clone.step(
                    "move to the newest commit of #\(number)", in: tree,
                    ["checkout", "--detach", "--quiet", commit]
                )
            } else {
                try await clone.step("begin", ["update-ref", unfinished(number), commit])
                await clear(tree, from: store, git: git, environment: environment)
                ignoreWhatEditorsLeave(in: store)
                try await clone.step(
                    "check out #\(number)",
                    ["worktree", "add", "--detach", "--quiet", tree.path, commit]
                )
            }
            try await clone.step("note the commit", ["update-ref", mark(number), commit])
            _ = try await clone.run(["update-ref", "-d", unfinished(number)])
            return EditorTree(folder: tree, keptAt: nil)
        }
    }

    /// Whether the editor's tree is still just what the app put there.
    private static func isUntouched(_ tree: URL, number: Int, in clone: Git) async throws -> Bool {
        guard let mark = try await clone.answer(["rev-parse", "--verify", "--quiet", mark(number)]),
            try await clone.answer(in: tree, ["rev-parse", "HEAD"]) == mark,
            // On a branch: somebody made one to work on.
            try await clone.answer(in: tree, ["symbolic-ref", "--quiet", "HEAD"]) == nil
        else { return false }
        return try await clone.answer(in: tree, ["status", "--porcelain"]) == ""
    }

    /// Whether nothing the repository ignores was put in the tree. Moving
    /// it leaves such a file alone, but removing it would take somebody's
    /// `.env` along without git calling that a change.
    private static func holdsNothingIgnored(_ tree: URL, in clone: Git) async throws -> Bool {
        guard let status = try await clone.answer(
            in: tree, ["status", "--porcelain", "--ignored"]
        ) else { return false }
        return status.split(separator: "\n").allSatisfy { line in
            line.hasSuffix(".idea/") || line.hasSuffix(".DS_Store")
        }
    }

    /// An editor's own folder is not somebody's work, and would otherwise
    /// make every tree it was opened in look like some.
    private static func ignoreWhatEditorsLeave(in store: URL) {
        let info = store.appendingPathComponent("info")
        try? FileManager.default.createDirectory(at: info, withIntermediateDirectories: true)
        try? ".idea/\n.DS_Store\n".write(
            to: info.appendingPathComponent("exclude"), atomically: true, encoding: .utf8
        )
    }

    /// The pull requests an editor's tree is kept for.
    public static func editorTrees(under root: URL) -> [PullRequestAddress] {
        func names(in folder: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).sorted()
        }
        return names(in: root).flatMap { owner in
            names(in: root.appendingPathComponent(owner)).flatMap { name in
                let repository = "\(owner)/\(name)"
                guard FileManager.default.fileExists(atPath: store(for: repository, under: root).path) else {
                    return [PullRequestAddress]()
                }
                return names(in: folder(for: repository, under: root)).compactMap { tree in
                    guard tree.hasPrefix("edit-"), let number = Int(tree.dropFirst(5)) else { return nil }
                    return PullRequestAddress(repository: repository, number: number)
                }
            }
        }
    }

    /// Takes the editor's tree away, unless somebody has worked in it.
    /// Answers whether it is gone.
    @discardableResult
    public static func releaseEditorTree(
        for repository: String, number: Int, under root: URL
    ) async throws -> Bool {
        guard let git = git() else { throw Failure.gitMissing }
        let clone = Git(
            git: git, environment: environment(token: nil, base: ProcessInfo.processInfo.environment),
            repository: repository, store: store(for: repository, under: root)
        )
        let tree = editorTree(for: repository, number: number, under: root)
        return try await gate.through(repository) {
            guard try await isUntouched(tree, number: number, in: clone),
                try await holdsNothingIgnored(tree, in: clone)
            else { return false }
            // Without `--force`, so git looks once more for itself.
            guard try await clone.run(["worktree", "remove", tree.path]).status == 0 else { return false }
            _ = try await clone.run(["update-ref", "-d", mark(number)])
            return true
        }
    }

    // MARK: - Reading a commit without a tree

    /// Whether every file of this commit is in the clone, so it can be
    /// listed, read and searched without the network.
    ///
    /// The clone is blobless, so a commit that is there need not have its
    /// files: they arrive when a tree is checked out of it, and stay when
    /// the tree is taken away. `--missing=print` names what is absent
    /// rather than fetching it.
    public static func holds(_ commit: String, repository: String, under root: URL) async -> Bool {
        guard let outcome = try? await reading(
            ["rev-list", "--objects", "--no-walk", "--missing=print", commit],
            repository: repository, under: root
        ), outcome.status == 0 else { return false }
        return !String(decoding: outcome.output, as: UTF8.self)
            .split(separator: "\n").contains { $0.hasPrefix("?") }
    }

    /// Every file in the commit, by path. Submodules are left out: there
    /// is nothing in this clone to show of them.
    public static func paths(at commit: String, repository: String, under root: URL) async throws -> [String] {
        let outcome = try await reading(
            ["ls-tree", "-r", "-z", commit], repository: repository, under: root
        )
        guard outcome.status == 0 else { throw Failure.failed(step: "list the files", why: outcome.why) }
        return String(decoding: outcome.output, as: UTF8.self)
            .split(separator: "\0")
            .compactMap { entry in
                // "<mode> <type> <object>\t<path>"
                guard let tab = entry.firstIndex(of: "\t"),
                    entry[..<tab].split(separator: " ").dropFirst().first == "blob" else { return nil }
                return String(entry[entry.index(after: tab)...])
            }
    }

    /// The most of one file the reader is handed as text.
    public static let readableBytes = 2 * 1024 * 1024

    /// One file of the commit.
    public static func read(
        _ path: String, at commit: String, repository: String, under root: URL
    ) async throws -> FileContent {
        let outcome = try await reading(
            ["cat-file", "blob", "\(commit):\(path)"], repository: repository, under: root
        )
        guard outcome.status == 0 else { throw Failure.failed(step: "read \(path)", why: outcome.why) }
        return content(of: outcome.output)
    }

    /// Text, or why not: the same test git itself makes, a nul byte in
    /// the first eight thousand.
    static func content(of data: Data) -> FileContent {
        if data.prefix(8000).contains(0) { return .binary }
        if data.count > readableBytes { return .tooLarge(bytes: data.count) }
        return .text(FileText(String(decoding: data, as: UTF8.self)))
    }

    /// One line of the commit holding what was looked for.
    public struct Match: Equatable, Sendable {
        public let path: String
        public let line: Int
        public let text: String
    }

    /// The lines of the commit holding `text`, case aside, up to `limit`.
    ///
    /// `more` says there were others. git finds a hundred thousand lines
    /// in a fifth of a second; it is drawing them that does not scale.
    ///
    /// - Parameter asName: the whole word and its exact case, which is what
    ///   a name in code is.
    public static func search(
        _ text: String, at commit: String, repository: String, under root: URL, limit: Int,
        asName: Bool = false
    ) async throws -> (matches: [Match], more: Bool) {
        // shortcut: git folds case for ASCII only, so "Ä" does not find "ä"; use -P with (?i) if that bites.
        let outcome = try await reading(
            ["grep", "-I", asName ? "-w" : "-i", "-F", "-n", "-z", "--no-color", "-e", text, commit],
            repository: repository, under: root
        )
        // One is git's way of saying it found nothing.
        guard outcome.status == 0 || outcome.status == 1 else {
            throw Failure.failed(step: "search", why: outcome.why)
        }
        return matches(in: outcome.output, commit: commit, limit: limit)
    }

    /// git's "<commit>:<path>\0<line>\0<text>" lines, read.
    static func matches(in output: Data, commit: String, limit: Int) -> (matches: [Match], more: Bool) {
        var found: [Match] = []
        for line in String(decoding: output, as: UTF8.self).split(separator: "\n") {
            guard found.count < limit else { return (found, true) }
            let parts = line.split(separator: "\0", maxSplits: 2, omittingEmptySubsequences: false)
            guard parts.count == 3, let number = Int(parts[1]) else { continue }
            let path = parts[0].hasPrefix(commit + ":") ? parts[0].dropFirst(commit.count + 1) : parts[0]
            found.append(Match(path: String(path), line: number, text: String(parts[2])))
        }
        return (found, false)
    }

    // MARK: - Who wrote a line

    /// Who wrote the lines of a file, as it stood at a commit.
    ///
    /// The clone has no old versions of files, and left alone `git blame`
    /// fetches each it needs in a request of its own: minutes, for a file
    /// with a long history. So they are fetched at once beforehand, and
    /// stay for the next time.
    public static func origins(
        of file: FileAtCommit,
        repository: String,
        number: Int,
        under root: URL,
        token: String?,
        remote: String? = nil,
        progress: @escaping @Sendable (Stage) async -> Void = { _ in }
    ) async throws -> [LineOrigin] {
        guard let git = git() else { throw Failure.gitMissing }
        let clone = Git(
            git: git, environment: environment(token: token, base: ProcessInfo.processInfo.environment),
            repository: repository, store: store(for: repository, under: root)
        )
        let blame = ["--literal-pathspecs", "blame", "--incremental", file.commit, "--", file.path]

        return try await blameGate.through(repository) {
            let known = try await reading(
                ["cat-file", "-e", "\(file.commit)^{commit}"], repository: repository, under: root
            )
            if known.status != 0 {
                try await gate.through(repository) {
                    try await bring(file.commit, of: number, into: clone, from: remote, progress: progress)
                }
            }
            var outcome = try await reading(blame, repository: repository, under: root)
            if outcome.status != 0 {
                await progress(.fetching)
                try await fetchVersions(of: [file.path], at: file.commit, into: clone, under: root)
                outcome = try await reading(blame, repository: repository, under: root)
            }
            if outcome.status != 0 {
                // It had another name once. Apart, because looking for that
                // takes seconds in a long history.
                let names = try await formerNames(of: file, in: clone)
                try await fetchVersions(of: [file.path] + names, at: file.commit, into: clone, under: root)
                // Free to fetch what is still missing.
                outcome = try await clone.run(blame)
            }
            try clone.check(outcome, "find out who wrote \(file.path)")
            return GitBlame.origins(from: outcome.output, repository: repository)
        }
    }

    /// The pull request that brought a commit into the history of another,
    /// where it was merged with a merge commit.
    public static func pullRequest(
        bringing commit: String, into tip: String, repository: String, under root: URL
    ) async throws -> LineOrigin.PullRequest? {
        let log = try await reading(
            ["log", "--ancestry-path", "--reverse", "--topo-order", "--format=%H %P%x09%s", "\(commit)..\(tip)"],
            repository: repository, under: root
        )
        guard log.status == 0 else { throw Failure.failed(step: "read the history", why: log.why) }
        guard let merge = GitBlame.merge(bringing: commit, in: log.output),
            let url = URL(string: "https://github.com/\(repository)/pull/\(merge.number)")
        else { return nil }
        // GitHub writes the pull request's title under the subject.
        let body = try await reading(
            ["log", "-1", "--format=%b", merge.commit], repository: repository, under: root
        )
        let title = String(decoding: body.output, as: UTF8.self).split(whereSeparator: \.isNewline).first
        return .init(number: merge.number, title: title.map(String.init) ?? "", url: url)
    }

    /// Fetches every version of these files the clone does not have, in one
    /// request. Where that fails, `git blame` says why when it needs them.
    private static func fetchVersions(
        of paths: [String], at commit: String, into clone: Git, under root: URL
    ) async throws {
        let listed = try await reading(
            ["--literal-pathspecs", "rev-list", "--objects", "--missing=print", commit, "--"] + paths,
            repository: clone.repository, under: root
        )
        let missing = String(decoding: listed.output, as: UTF8.self)
            .split(separator: "\n").filter { $0.hasPrefix("?") }.map { $0.dropFirst() + "\n" }.joined()
        guard !missing.isEmpty else { return }
        _ = try await clone.run(
            ["fetch", "--quiet", "--no-tags", "--no-write-fetch-head", "--filter=blob:none", "--stdin", "origin"],
            input: Data(missing.utf8)
        )
    }

    /// What a file was called before, as far back as git can follow it.
    private static func formerNames(of file: FileAtCommit, in clone: Git) async throws -> [String] {
        let outcome = try await clone.run([
            "--literal-pathspecs", "log", "--follow", "--diff-filter=R", "--format=", "--name-status", "-z",
            file.commit, "--", file.path,
        ])
        // "R100", the old name and the new one, each ended by a nul.
        let fields = String(decoding: outcome.output, as: UTF8.self).split(separator: "\0").map(String.init)
        return stride(from: 1, to: fields.count, by: 3).map { fields[$0] }
    }

    /// Runs git on the clone with nothing fetched behind the reader's
    /// back: a file that is not there fails at once rather than waiting
    /// on GitHub, which is what makes the answers above safe to trust.
    private static func reading(
        _ arguments: [String], repository: String, under root: URL
    ) async throws -> Shell.Outcome {
        guard let git = git() else { throw Failure.gitMissing }
        var environment = environment(token: nil, base: ProcessInfo.processInfo.environment)
        environment["GIT_NO_LAZY_FETCH"] = "1"
        return try await Shell.run(
            git, ["-C", store(for: repository, under: root).path] + arguments,
            environment: environment
        )
    }

    /// What `prepare` is doing, for a button that has to say something
    /// while a first clone takes a minute.
    public enum Stage: Sendable, Equatable {
        case cloning
        case fetching
        case checkingOut

        /// The same moment as a step of the review it is part of.
        var step: FullReviewStep.Kind {
            switch self {
            case .cloning: .cloning
            case .fetching: .fetching
            case .checkingOut: .checkingOut
            }
        }
    }

    // MARK: - One at a time per repository

    /// Runs the git work for one repository one piece after another.
    ///
    /// Two reviews of the same repository at once are ordinary -- one is
    /// still reading when the next pull request is opened -- and two
    /// fetches or two `worktree add`s into one clone fight over its lock
    /// files. Different repositories do not wait for each other.
    private static let gate = Gate()

    /// The same for `git blame`, which every file on screen asks for at
    /// once. Apart, so that no review waits for a column of names.
    private static let blameGate = Gate()

    actor Gate {
        private var tails: [String: Task<Void, Never>] = [:]

        func through<T: Sendable>(
            _ key: String, _ work: @Sendable @escaping () async throws -> T
        ) async throws -> T {
            let before = tails[key]
            let task = Task {
                _ = await before?.value
                return try await work()
            }
            tails[key] = Task { _ = try? await task.value }
            return try await withTaskCancellationHandler {
                try await task.value
            } onCancel: {
                task.cancel()
            }
        }

        func through(_ key: String, _ work: @Sendable @escaping () async -> Void) async {
            _ = try? await through(key) { () async throws -> Bool in
                await work()
                return true
            }
        }
    }
}
