import Foundation

/// What a review reads around its diff: commits, checks, owners, pictures,
/// and who wrote a line.
///
/// None of it is what the review is about, so a failure is quiet unless
/// somebody asked: a diff without its owners is still a diff.
extension RefreshController {
    /// Everything that is wanted as soon as a diff is on screen.
    func loadAround(_ diff: OpenedDiff) {
        loadAnnotations(of: diff.pullRequestID)
        loadFacts(of: diff)
        loadCommits(for: diff.pullRequestID)
    }

    // MARK: - Commits

    /// Reads some commits of the pull request instead of all of it, or all
    /// of it again.
    public func read(_ range: CommitRange?, in opened: OpenedDiff) {
        let id = opened.pullRequestID
        state.readingCommits[id] = range
        guard let range, let item = state.pullRequest(withID: id) else { return }
        // One narrowing at a time.
        state.readingSince.remove(id)
        guard let span = range.span(in: item.repository) else { return }
        switch state.commitChanges[span] {
        case .failed, nil: break
        default: return
        }
        guard let service else {
            state.commitChanges[span] = .failed(GitHubError.noToken.localizedDescription)
            return
        }
        // A merge brings in what others did. Only the files under review
        // are of interest then; otherwise every file the commit touched,
        // whether the pull request ends up changing it or not.
        let files = range.mergesOthers ? opened.files : nil
        state.commitChanges[span] = .loading
        accountTask { [weak self] in
            do {
                let changes = try await service.changes(over: span, within: files)
                guard let self, !Task.isCancelled else { return }
                state.commitChanges[span] = changes
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.commitChanges[span] = .failed(error.localizedDescription)
            }
        }
    }

    /// Opens the review of a pull request at some of its commits.
    public func openReview(for id: String, at range: CommitRange) {
        accountTask { [weak self] in
            guard let self else { return }
            if state.openedDiff(for: id) == nil {
                loadDetailIfNeeded(for: id)
                loadReviewThreadsIfNeeded(for: id)
                guard let files = await files(for: id)?.value, let first = files.first,
                    let item = state.pullRequest(withID: id), !Task.isCancelled
                else { return }
                open(OpenedDiff(
                    pullRequestID: id, path: first.path, files: files, url: item.url,
                    commit: item.headCommit
                ))
            }
            if let opened = state.openedDiff(for: id) { read(range, in: opened) }
        }
    }

    // MARK: - Checks

    func loadAnnotations(of id: String) {
        guard let service, let item = state.pullRequest(withID: id) else { return }
        annotatedChecks[id] = item.checks
        accountTask { [weak self] in
            do {
                let found = try await service.annotations(pullRequestID: id)
                guard let self, !Task.isCancelled else { return }
                state.checkAnnotations[id] = found
            } catch {
                // Asked again when the checks next change.
                Log.api.error("annotations failed: \(error.localizedDescription, privacy: .public)")
            }
        }
    }

    /// Reads them again where the checks of an open review have moved on.
    func rereadAnnotations() {
        for diff in state.openedDiffs {
            // Dropped where somebody has pushed, and still offered here.
            loadCommits(for: diff.pullRequestID)
            guard let item = state.pullRequest(withID: diff.pullRequestID),
                annotatedChecks[item.id] != item.checks || item.checks == .pending
            else { continue }
            loadAnnotations(of: item.id)
        }
    }

    // MARK: - Facts

    func loadFacts(of diff: OpenedDiff) {
        let id = diff.pullRequestID
        guard let service, let item = state.pullRequest(withID: id),
            let commit = diff.commit ?? item.headCommit
        else { return }
        // Asked again where the owners could not be read the last time.
        if let known = state.reviewFacts[id], known.commit == commit, known.ownersProblem == nil { return }
        // Claimed, so a second opening does not ask again.
        state.reviewFacts[id] = ReviewFacts(commit: commit)
        let paths = diff.files.map(\.path)
        let login = state.viewer?.login

        accountTask { [weak self] in
            let base: (commit: String?, owners: CodeOwners?)
            do {
                base = try await service.reviewBase(pullRequestID: id)
            } catch {
                Log.api.error("owners failed: \(error.localizedDescription, privacy: .public)")
                self?.learn(id, commit) {
                    $0.ownersProblem = "The files you own are not marked. CODEOWNERS could not be read: "
                        + error.localizedDescription
                }
                return
            }
            if let start = base.commit,
                let common = try? await service.mergeBase(
                    inRepository: item.repository, base: start, head: commit
                )
            {
                self?.learn(id, commit) { $0.base = common }
            }
            guard let owners = base.owners, let login else { return }
            // Teams need a scope a token may not have. The person's own
            // name is known without it.
            var teams: [String] = []
            var problem: String?
            if owners.namesTeam(among: paths) {
                do {
                    teams = try await service.teams(of: login, inOrganizationOf: item.repository)
                } catch {
                    Log.api.error("teams failed: \(error.localizedDescription, privacy: .public)")
                    problem = "Files your teams own are not marked. Your teams could not be read, "
                        + "which takes a token with read:org: " + error.localizedDescription
                }
            }
            let names = Set(([login] + teams).map { $0.lowercased() })
            var owned: [String: [String]] = [:]
            for path in paths {
                let mine = owners.owners(of: path, among: names)
                if !mine.isEmpty { owned[path] = mine }
            }
            self?.learn(id, commit) {
                $0.owned = owned
                $0.ownersProblem = problem
            }
        }
        accountTask { [weak self] in
            guard let generated = try? await service.generated(
                among: paths, at: commit, inRepository: item.repository
            ) else { return }
            self?.learn(id, commit) { $0.generated = generated }
        }
    }

    /// Adds to what is known, unless it is about another commit by now.
    private func learn(_ id: String, _ commit: String, _ add: (inout ReviewFacts) -> Void) {
        guard !Task.isCancelled, state.reviewFacts[id]?.commit == commit else { return }
        add(&state.reviewFacts[id]!)
    }

    // MARK: - One file

    /// Who wrote the lines of a file, asked for once. From the app's own
    /// clone, which is made where there is none yet.
    public func loadOrigins(of file: FileAtCommit, in item: PullRequestItem) {
        switch state.lineOrigins[file] {
        case .loading, .loaded: return
        case .failed, nil: break
        }
        guard service != nil else {
            state.lineOrigins[file] = .failed(GitHubError.noToken.localizedDescription)
            return
        }
        state.lineOrigins[file] = .loading()
        let root = cloneRoot
        let token = token
        let report: @Sendable (RepositoryClones.Stage) async -> Void = { [weak self] stage in
            await self?.origins(of: file, areAt: stage)
        }
        accountTask { [weak self] in
            let answer: LineOriginsState
            do {
                answer = .loaded(try await RepositoryClones.origins(
                    of: file, repository: item.repository, number: item.number,
                    under: root, token: token, progress: report
                ))
            } catch {
                answer = .failed(error.localizedDescription)
            }
            guard let self, !Task.isCancelled else { return }
            state.lineOrigins[file] = answer
        }
    }

    /// The pull request a line came with, looked for once. Only for a line
    /// somebody asks about: it reads the history since.
    func pullRequest(of origin: LineOrigin, in file: FileAtCommit, of item: PullRequestItem) async -> LineOrigin.PullRequest? {
        if let named = origin.pullRequest { return named }
        let span = "\(origin.commit)..\(file.commit)"
        if let known = originPullRequests[span] { return known }
        guard service != nil else { return nil }
        do {
            let found = try await RepositoryClones.pullRequest(
                bringing: origin.commit, into: file.commit, repository: item.repository, under: cloneRoot
            )
            guard !Task.isCancelled else { return nil }
            originPullRequests[span] = .some(found)
            return found
        } catch {
            Log.api.error("no pull request for a line: \(error.localizedDescription, privacy: .public)")
            return nil
        }
    }

    private func origins(of file: FileAtCommit, areAt stage: RepositoryClones.Stage) {
        guard case .loading = state.lineOrigins[file] else { return }
        state.lineOrigins[file] = .loading(stage)
    }

    public func loadPicture(_ source: DiffImageSource) {
        guard state.diffImages[source] == nil, let service else { return }
        state.diffImages[source] = .loading
        accountTask { [weak self] in
            let answer: DiffImageState
            do {
                let data = try await service.picture(source)
                answer = data.count > DiffImages.mostBytes
                    ? .failed("This picture is too large to show here.") : .loaded(data)
            } catch {
                answer = .failed(error.localizedDescription)
            }
            guard let self, !Task.isCancelled else { return }
            state.diffImages[source] = answer
        }
    }

    // MARK: - Ticks and reactions

    /// Ticks several files off at once, or takes the ticks back.
    public func setViewed(_ viewed: Bool, paths: [String], in pullRequestID: String) {
        guard service != nil || state.isSample else { return }
        let wanted: FileViewedState = viewed ? .viewed : .unviewed
        var before: [String: FileViewedState] = [:]
        for path in paths {
            let now = state.viewedState(of: path, in: pullRequestID)
            if now != wanted { before[path] = now }
        }
        guard !before.isEmpty else { return }
        state.viewedFiles[pullRequestID, default: [:]].merge(before.mapValues { _ in wanted }) { $1 }
        guard let service else { return }
        let changed = before
        accountTask { [weak self] in
            do {
                try await service.setViewed(
                    viewed, pullRequestID: pullRequestID, paths: changed.keys.sorted()
                )
            } catch {
                guard let self, !Task.isCancelled else { return }
                Log.api.error("marking viewed failed: \(error.localizedDescription, privacy: .public)")
                state.viewedFiles[pullRequestID, default: [:]].merge(changed) { $1 }
            }
        }
    }

    /// Leaves a reaction on a comment, or takes one's own back.
    ///
    /// Shown at once and taken back where GitHub refuses.
    public func react(_ kind: Reaction.Kind, to comment: IssueComment) {
        guard comment.canReact else { return }
        let wanted = !(comment.reactions.first { $0.kind == kind }?.isMine ?? false)
        guard service != nil || state.isSample else { return }
        state.itemWork[comment.id] = nil
        state.change(comment.id) { $0.reactions = Reaction.after($0.reactions, setting: kind, to: wanted) }
        guard let service else { return }
        accountTask { [weak self] in
            do {
                try await service.setReaction(kind, on: comment.id, to: wanted)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.change(comment.id) {
                    $0.reactions = Reaction.after($0.reactions, setting: kind, to: !wanted)
                }
                state.itemWork[comment.id] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - In the editor

    /// The file an editor opens: from this person's own checkout where they
    /// have named the folder and it is there, otherwise from a tree of the
    /// app's own clone at the commit on screen. The note says when that
    /// tree is not at that commit.
    func fileForEditor(
        _ path: String, of item: PullRequestItem,
        progress: @escaping @Sendable (RepositoryClones.Stage) async -> Void
    ) async throws -> (file: URL, note: String?) {
        if let own = LocalCheckouts.file(path, of: item.repository, under: state.settings.checkoutsRoot) {
            return (own, nil)
        }
        guard let commit = commitBeingRead(of: item) else { throw EditorFailure.noCommit }
        let tree = try await RepositoryClones.prepareForEditor(
            repository: item.repository, number: item.number, commit: commit,
            under: cloneRoot, token: token, progress: progress
        )
        guard let file = LocalCheckouts.file(path, in: tree.folder) else {
            throw EditorFailure.noFile(path)
        }
        return (file, tree.keptAt.map {
            "Opened as you left it, at \($0.prefix(8)): you have changed files in this copy, so it was not moved to \(commit.prefix(8)). Lines may be off."
        })
    }

    /// Takes away the editor's trees of pull requests that are no longer
    /// open, except those somebody has worked in.
    func tidyEditorTrees() {
        guard let service, editorTreesTidied.map({ Date.now.timeIntervalSince($0) > 6 * 3600 }) ?? true
        else { return }
        editorTreesTidied = .now
        let root = cloneRoot
        accountTask {
            let trees = await Task.detached { RepositoryClones.editorTrees(under: root) }.value
            for tree in trees {
                // Not known is not closed: offline, or a token without
                // access, takes nothing away.
                guard !Task.isCancelled, (try? await service.isOpen(tree)) == false else { continue }
                _ = try? await RepositoryClones.releaseEditorTree(
                    for: tree.repository, number: tree.number, under: root
                )
            }
        }
    }
}

enum EditorFailure: LocalizedError, Equatable {
    case noCommit
    case noFile(String)

    var errorDescription: String? {
        switch self {
        case .noCommit:
            "GitHub has not said yet which commit this pull request is at. Refresh and try again."
        case .noFile(let path):
            "\(path) is not among the pull request's files at this commit. It may have been deleted."
        }
    }
}
