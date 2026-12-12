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
        progress: @escaping @Sendable (Stage) async -> Void = { _ in }
    ) async throws -> URL {
        guard let git = git() else { throw Failure.gitMissing }
        let environment = environment(
            token: token, base: ProcessInfo.processInfo.environment
        )
        let store = store(for: repository, under: root)
        let tree = tree(for: repository, number: number, under: root)
        let source = remote ?? Self.remote(for: repository)

        return try await gate.through(repository) {
            func step(_ named: String, _ arguments: [String]) async throws {
                let outcome = try await Shell.run(git, arguments, environment: environment)
                guard outcome.status == 0 else {
                    if refusal(outcome.why) { throw Failure.refused(repository) }
                    throw Failure.failed(step: named, why: outcome.why)
                }
            }

            if !FileManager.default.fileExists(atPath: store.appendingPathComponent("HEAD").path) {
                await progress(.cloning)
                try FileManager.default.createDirectory(
                    at: store.deletingLastPathComponent(), withIntermediateDirectories: true
                )
                try? FileManager.default.removeItem(at: store)
                try await step(
                    "clone \(repository)",
                    ["clone", "--bare", "--filter=blob:none", "--quiet", source, store.path]
                )
            } else {
                await progress(.fetching)
            }

            try await step(
                "fetch pull request #\(number)",
                [
                    "-C", store.path, "fetch", "--quiet", "--filter=blob:none", "origin",
                    "+refs/pull/\(number)/head:refs/review/\(number)",
                ]
            )

            let known = try await Shell.run(
                git, ["-C", store.path, "cat-file", "-e", "\(commit)^{commit}"],
                environment: environment
            )
            guard known.status == 0 else { throw Failure.commitMissing(commit) }

            // Whatever an earlier run left behind for this pull request.
            await clear(tree, from: store, git: git, environment: environment)

            await progress(.checkingOut)
            try await step(
                "check out #\(number)",
                ["-C", store.path, "worktree", "add", "--detach", "--quiet", tree.path, commit]
            )
            return tree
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
