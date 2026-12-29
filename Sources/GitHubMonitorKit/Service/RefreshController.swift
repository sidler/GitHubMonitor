import Foundation

/// Owns the token, the refresh timer and the path from API to `AppState`.
@MainActor
public final class RefreshController {
    let state: AppState
    private let trendStore: TrendStore
    private let draftStore: DraftStore
    private(set) var service: GitHubService?
    /// The account's token, for the one thing that is not a request
    /// through the service: git, cloning and fetching for a full review.
    var token: String?
    /// The full reviews running, so Cancel can end them.
    private var fullReviewTasks: [String: Task<Void, Never>] = [:]
    private var timer: Task<Void, Never>?
    /// The state the checks were in when their annotations were read.
    var annotatedChecks: [String: ChecksStatus] = [:]
    /// The row each pull request's merge requirements were read for.
    var requirementsReadFor: [String: PullRequestItem] = [:]
    private var inFlight: Task<Void, Never>?
    /// The trends load, kept so a change of repository or resolution can
    /// call off the one still running.
    private var trendsTask: Task<Void, Never>?
    private var myTrendsTask: Task<Void, Never>?
    private var reviewerStatsTask: Task<Void, Never>?
    /// What that task is reading, so a view that asks again for the same
    /// thing does not cancel a read that is most of the way through one.
    private var reviewerStatsKey: String?
    /// Whether that task is still going.
    ///
    /// A finished task is not a cancelled one, so "is this already being
    /// read" could not be asked of the task alone: a read that failed left
    /// an uncancelled, completed task behind, and every later attempt
    /// returned its failure instead of trying again. Opening the view
    /// before the keychain had been read therefore stuck on "No GitHub
    /// token configured" until the repository was changed or the button
    /// pressed by hand.
    /// The file fetches in flight, so two asks for one pull request wait
    /// on one request.
    private var fileFetches: [String: Task<[ChangedFile]?, Never>] = [:]
    private var reviewerStatsRunning = false
    /// Which read the flag above belongs to, so a read that was cancelled
    /// half a minute ago cannot clear the flag of the one that replaced it.
    private var reviewerStatsGeneration = 0
    private var commentersTask: Task<Void, Never>?
    /// Every other fetch started on behalf of the signed-in account.
    ///
    /// Held so that stopping -- which is the first thing signing out does
    /// -- can call them all off. These were plain `Task { }` before:
    /// untracked and uncancellable, so a detail, a patch or a set of
    /// review comments asked for a moment before a sign-out landed a
    /// second afterwards and wrote the gone account's data back into the
    /// state `signOut()` had just cleared.
    private var accountTasks: [Int: Task<Void, Never>] = [:]
    /// What the question on screen is asking about. Held here rather than
    /// in the state the question is drawn from, because it is the
    /// controller's business and nothing draws it.
    private var askedEvent: ApprovalQuery.Event = .approve
    private var nextAccountTask = 0
    /// Passed back as If-Modified-Since so unchanged polls cost no rate limit.
    private var lastModified: String?
    /// Which shape of the notifications question the cached `lastModified`
    /// belongs to. Changing the reasons in settings changes what is asked
    /// for, and a 304 against the old question would hand back the old
    /// answer for as long as nothing else moved.
    private var lastNotificationScope: Bool?
    /// GitHub's requested minimum interval, which overrides a shorter setting.
    private var githubPollInterval: TimeInterval?

    /// Not part of the account: it runs signed out too, and `stop()` leaves
    /// it alone.
    private(set) lazy var updates = UpdateChecker(
        settings: state.settings,
        client: GitHubClient(token: nil, watch: watching())
    )

    public init(
        state: AppState,
        trendStore: TrendStore = TrendStore(),
        draftStore: DraftStore = DraftStore()
    ) {
        self.state = state
        self.trendStore = trendStore
        self.draftStore = draftStore
        // Before anything is fetched: a review somebody was half way
        // through writing yesterday should be there when the window
        // opens, not when the first refresh lands.
        for draft in draftStore.all() {
            state.reviewDrafts[draft.pullRequestID] = draft
        }
    }

    // MARK: - Lifecycle

    /// Picks up a stored token and starts refreshing. Safe to call once at
    /// launch; does nothing harmful when no token is stored.
    /// Reports whether a usable token was found, so the caller can decide
    /// whether to put the user in front of the token field.
    ///
    /// Reads the keychain off the main actor on purpose: that read can put an
    /// authorisation dialog on screen, and doing it synchronously freezes the
    /// whole interface — including the window behind the dialog — until the
    /// user answers.
    @discardableResult
    public func start() async -> Bool {
        let result = await Task.detached(priority: .userInitiated) {
            Result { try Keychain.readToken() }
        }.value

        switch result {
        case .success(let token):
            guard let token, !token.isEmpty else {
                state.hasToken = false
                return false
            }
            adopt(token: token)
            // Not awaited: the first refresh should not hold up the window.
            Task { await refresh() }
            // The dashboard may already be on screen and waiting for this.
            if case .unconfigured = state.dashboard,
               !state.settings.dashboardRepository.isEmpty
            {
                accountTask { [weak self] in await self?.loadDashboard() }
            }
            restartTimer()
            return true

        case .failure(let error):
            state.hasToken = false
            state.loadState = .failed("Keychain unavailable: \(error.localizedDescription)")
            return false
        }
    }

    private func adopt(token: String) {
        self.token = token
        service = GitHubService(token: token, watch: watching())
        // The pictures in a body are fetched with the account, and the
        // view that draws them has no business knowing what an account
        // is. It is handed the one thing it needs.
        BodyImageCache.shared.fetch = { [service] url in
            guard let service else { throw GitHubError.noToken }
            return try await service.image(at: url)
        }
        state.hasToken = true
    }

    /// Restarts the periodic refresh, e.g. after the interval is changed.
    public func restartTimer() {
        timer?.cancel()
        timer = Task { [weak self] in
            while !Task.isCancelled {
                guard let interval = self?.effectiveInterval else { return }
                try? await Task.sleep(for: .seconds(interval))
                guard !Task.isCancelled else { return }
                await self?.refresh()
            }
        }
    }

    /// The user's interval, floored by our own minimum and by whatever GitHub
    /// asks for in `X-Poll-Interval`. Polling faster than GitHub requests is
    /// what gets clients throttled.
    var effectiveInterval: TimeInterval {
        max(
            state.settings.refreshInterval,
            max(Settings.minimumRefreshInterval, githubPollInterval ?? 0)
        )
    }

    /// Starts a fetch belonging to the signed-in account.
    ///
    /// The work still answers for its own errors; what this adds is that
    /// `stop()` can reach it, and that it lets go of itself when it is
    /// done so the bag does not grow with every pane opened.
    ///
    /// A cancelled request throws, so each of these guards its writes with
    /// `Task.isCancelled` before making them -- otherwise cancelling would
    /// merely turn the stale write into a stale error message.
    func accountTask(_ work: @escaping () async -> Void) {
        let id = nextAccountTask
        nextAccountTask += 1
        accountTasks[id] = Task { [weak self] in
            await work()
            self?.accountTasks[id] = nil
        }
    }

    // MARK: - Labels

    /// Reads a repository's labels for the picker, once per question.
    ///
    /// Already asked is already answered: the picker calls this on every
    /// keystroke, and the answers do not change between two of them.
    public func loadLabels(for repository: String, matching query: String = "") {
        let request = LabelRequest(repository: repository, query: query)
        guard state.repositoryLabels[request] == nil, let service else { return }

        state.repositoryLabels[request] = .loading
        accountTask { [weak self] in
            do {
                let catalogue = try await service.labels(
                    inRepository: repository, matching: query
                )
                guard let self, !Task.isCancelled else { return }
                state.repositoryLabels[request] = .loaded(catalogue)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.repositoryLabels[request] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Reviewers

    /// Who may be asked to review this repository, once per filter.
    public func loadReviewers(for repository: String, matching query: String = "") {
        let listing = ReviewerListing(repository: repository, query: query)
        guard state.repositoryReviewers[listing] == nil, let service else { return }

        state.repositoryReviewers[listing] = .loading
        accountTask { [weak self] in
            do {
                let catalogue = try await service.reviewerCandidates(listing)
                guard let self, !Task.isCancelled else { return }
                state.repositoryReviewers[listing] = .loaded(catalogue)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.repositoryReviewers[listing] = .failed(error.localizedDescription)
            }
        }
    }

    /// Asks somebody for a review, and offers the way back.
    ///
    /// Sent straight away rather than behind a confirmation. A review
    /// request is not an approval -- nothing is said in anybody's name
    /// and no code moves -- but it does put work in front of a colleague,
    /// which a label never does. So instead of a question before, there
    /// is a way back after: the pane keeps the request for a few seconds
    /// and offers to withdraw it.
    public func requestReview(from candidate: ReviewerCandidate, on item: PullRequestItem) {
        guard let service else { return }

        state.reviewRequestUndo = ReviewRequestUndo(
            pullRequestID: item.id,
            repository: item.repository,
            number: item.number,
            login: candidate.login
        )

        accountTask { [weak self] in
            do {
                try await service.requestReview(from: candidate.id, on: item.id)
                guard let self, !Task.isCancelled else { return }
                // The pane lists the reviewers from the detail, so the
                // name only appears once the detail has been read again.
                reloadDetail(for: item.id)
                await expireUndo(for: item.id, login: candidate.login)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.reviewRequestUndo?.failure = error.localizedDescription
            }
        }
    }

    /// Asks a reviewer whose review was dismissed to look again.
    ///
    /// The same act as asking somebody new -- work in front of a
    /// colleague -- so it keeps the same way back rather than a question
    /// in front. By login, because that is what a reviewer row holds.
    ///
    /// Only where the review was dismissed. A dismissed review is one
    /// GitHub has set aside and nobody has replaced: the pull request is
    /// waiting on a person who has no longer been asked, which is the
    /// one state where a row is wrong until somebody acts.
    public func requestReviewAgain(from reviewer: ReviewerStatus, on item: PullRequestItem) {
        guard let service, reviewer.state == .dismissed, !reviewer.isTeam else { return }

        state.reviewRequestUndo = ReviewRequestUndo(
            pullRequestID: item.id,
            repository: item.repository,
            number: item.number,
            login: reviewer.name
        )

        accountTask { [weak self] in
            do {
                try await service.requestReview(
                    from: reviewer.name, repository: item.repository, number: item.number
                )
                guard let self, !Task.isCancelled else { return }
                reloadDetail(for: item.id)
                await expireUndo(for: item.id, login: reviewer.name)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.reviewRequestUndo?.failure = error.localizedDescription
            }
        }
    }

    /// Takes the last request back.
    public func undoReviewRequest() {
        guard let undo = state.reviewRequestUndo, !undo.isWorking, let service else { return }
        state.reviewRequestUndo?.isWorking = true

        accountTask { [weak self] in
            do {
                try await service.withdrawReviewRequest(
                    from: undo.login, repository: undo.repository, number: undo.number
                )
                guard let self, !Task.isCancelled else { return }
                state.reviewRequestUndo = nil
                reloadDetail(for: undo.pullRequestID)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.reviewRequestUndo?.isWorking = false
                state.reviewRequestUndo?.failure = error.localizedDescription
            }
        }
    }

    public func dismissReviewRequestUndo() {
        state.reviewRequestUndo = nil
    }

    /// Puts the offer away once its window has passed, unless something
    /// else has happened since.
    private func expireUndo(for pullRequestID: String, login: String) async {
        try? await Task.sleep(for: .seconds(ReviewerQuery.undoWindow))
        guard !Task.isCancelled else { return }
        guard
            let undo = state.reviewRequestUndo,
            undo.pullRequestID == pullRequestID,
            undo.login == login,
            // A failure stays on screen: it is news, not an offer, and it
            // is put away by hand.
            undo.failure == nil,
            !undo.isWorking
        else { return }
        state.reviewRequestUndo = nil
    }

    // MARK: - Commits

    /// Reads a pull request's commits, once.
    ///
    /// Asked for when the section is opened rather than when the pane
    /// is: a pane is opened by arrowing down a list, and a request per
    /// row of a list is how a rate limit is spent on nothing.
    public func loadCommits(for pullRequestID: String) {
        guard state.pullRequestCommits[pullRequestID] == nil, let service else { return }

        state.pullRequestCommits[pullRequestID] = .loading
        accountTask { [weak self] in
            do {
                let commits = try await service.commits(ofPullRequest: pullRequestID)
                guard let self, !Task.isCancelled else { return }
                state.pullRequestCommits[pullRequestID] = .loaded(commits)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.pullRequestCommits[pullRequestID] = .failed(error.localizedDescription)
            }
        }
    }

    /// Lets them be read again, for the pane's reload button.
    public func reloadCommits(for pullRequestID: String) {
        state.pullRequestCommits[pullRequestID] = nil
        loadCommits(for: pullRequestID)
    }

    // MARK: - Mentions

    /// Reads who may be named with an `@`, once per question.
    ///
    /// Asked without a narrowing first, and narrowed only where that page
    /// turned out not to hold the name being typed -- most repositories
    /// have fewer mentionable users than one page, and for those the
    /// whole thing is answered once and filtered here on every keystroke
    /// after that.
    public func loadMentions(for repository: String, matching query: String = "") {
        let request = MentionRequest(repository: repository, query: query)
        guard state.repositoryMentions[request] == nil, let service else { return }

        state.repositoryMentions[request] = .loading
        accountTask { [weak self] in
            do {
                let catalogue = try await service.mentionableUsers(
                    inRepository: repository, matching: query
                )
                guard let self, !Task.isCancelled else { return }
                state.repositoryMentions[request] = .loaded(catalogue)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.repositoryMentions[request] = .failed(error.localizedDescription)
            }
        }
    }

    /// Asks for whatever answering this query will need.
    ///
    /// Kept apart from reading the answer because the reading happens
    /// while a view is being drawn, and a fetch started from there would
    /// be writing state in the middle of a redraw. The view asks when
    /// what was typed changes; it reads whenever it draws.
    public func askForMentions(in repository: String, matching query: String) {
        loadMentions(for: repository)
        guard
            case .loaded(let page) = state.repositoryMentions[
                MentionRequest(repository: repository, query: "")
            ],
            MentionQuery.needsNarrowing(query, in: page)
        else { return }
        loadMentions(for: repository, matching: query)
    }

    /// The names worth offering for what has been typed.
    ///
    /// A pure read: the page already in hand, filtered, and the narrowed
    /// answer where one has arrived.
    public func mentionCandidates(
        in repository: String, matching query: String
    ) -> [MentionableUser] {
        if case .loaded(let narrowed) = state.repositoryMentions[
            MentionRequest(repository: repository, query: query)
        ] {
            return MentionQuery.matches(query, in: narrowed.users)
        }
        guard case .loaded(let page) = state.repositoryMentions[
            MentionRequest(repository: repository, query: "")
        ] else { return [] }
        return MentionQuery.matches(query, in: page.users)
    }

    /// Puts a label on an item or takes it off, showing it at once.
    ///
    /// Shown before GitHub has agreed, and put back if it does not. This
    /// is the one write in the app that needs no question in front of it:
    /// nobody is told, nothing is published, and undoing it is the same
    /// click again. What it must not do is lie -- so a refusal returns the
    /// label to where it was, and the Requests tab has what GitHub said.
    public func setLabel(
        _ label: IssueLabel, on itemID: String, isPullRequest: Bool, to wanted: Bool
    ) {
        guard label.isReal, let service else { return }

        let before = labels(of: itemID, isPullRequest: isPullRequest)
        apply(
            LabelChange.after(before, setting: label, to: wanted),
            to: itemID, isPullRequest: isPullRequest
        )

        accountTask { [weak self] in
            do {
                try await service.setLabel(label.id, on: itemID, to: wanted)
            } catch {
                guard let self, !Task.isCancelled else { return }
                apply(before, to: itemID, isPullRequest: isPullRequest)
            }
        }
    }

    /// Moves an issue to another column of a board it sits on.
    ///
    /// Shown before GitHub has agreed, and put back if it does not --
    /// the labels' bargain, for the same reason: nobody is notified, and
    /// the way back is the same menu again.
    ///
    /// Only the detail is written. Boards are shown in the pane and in
    /// the linked-ticket fold, never on a row, so there is no list copy
    /// to keep in step.
    public func setProjectStatus(
        _ status: ProjectStatus, on issueID: String, in project: LinkedProject
    ) {
        guard let service, let projectID = project.projectID,
            let itemID = project.itemID, let fieldID = project.statusFieldID
        else { return }

        guard case .loaded(let detail) = state.issueDetails[issueID] else { return }
        let before = detail.projects
        apply(LinkedProject.after(before, moving: itemID, to: status), to: issueID)

        accountTask { [weak self] in
            do {
                try await service.setProjectStatus(
                    option: status.id, field: fieldID, item: itemID, project: projectID
                )
            } catch {
                guard let self, !Task.isCancelled else { return }
                apply(before, to: issueID)
            }
        }
    }

    private func apply(_ projects: [LinkedProject], to issueID: String) {
        guard case .loaded(let detail) = state.issueDetails[issueID] else { return }
        state.issueDetails[issueID] = .loaded(detail.withProjects(projects))
    }

    /// What the item carries now, read the way the pane reads it.
    ///
    /// The pane shows the detail's labels and falls back to the list's
    /// copy while the detail has none. Reading only the detail therefore
    /// answered "nothing" for an issue whose labels were plainly on
    /// screen -- and taking a label off a set of nothing left the chip
    /// where it was while GitHub went ahead and removed it.
    private func labels(of itemID: String, isPullRequest: Bool) -> [IssueLabel] {
        if isPullRequest {
            if case .loaded(let detail) = state.pullRequestDetails[itemID], !detail.labels.isEmpty {
                return detail.labels
            }
            return state.allPullRequests.first { $0.id == itemID }?.labels ?? []
        }
        if case .loaded(let detail) = state.issueDetails[itemID], !detail.labels.isEmpty {
            return detail.labels
        }
        return state.allIssues.first { $0.id == itemID }?.labels ?? []
    }

    /// Writes the change everywhere the labels are shown.
    ///
    /// Both the detail and the list: the pane reads one or the other,
    /// and the row beside it reads the list. Writing to the detail alone
    /// left the row saying the old thing until the next refresh, and
    /// said nothing at all where the detail had not arrived yet.
    private func apply(_ labels: [IssueLabel], to itemID: String, isPullRequest: Bool) {
        if isPullRequest {
            if case .loaded(let detail) = state.pullRequestDetails[itemID] {
                state.pullRequestDetails[itemID] = .loaded(detail.withLabels(labels))
            }
            state.listPullRequests = state.listPullRequests.mapValues { items in
                items.map { $0.id == itemID ? $0.withLabels(labels) : $0 }
            }
            state.visiting = state.visiting.map {
                $0.id == itemID ? $0.withLabels(labels) : $0
            }
            return
        }
        if case .loaded(let detail) = state.issueDetails[itemID] {
            state.issueDetails[itemID] = .loaded(detail.withLabels(labels))
        }
        state.listIssues = state.listIssues.mapValues { items in
            items.map { $0.id == itemID ? $0.withLabels(labels) : $0 }
        }
    }

    /// Hands every answer from GitHub to the log the Requests tab reads.
    ///
    /// A hop to the main actor per request, which is nothing beside the
    /// request itself, and it means the client stays as it was: it knows
    /// nothing about the app's state, only that somebody wants telling.
    private func watching() -> @Sendable (RequestRecord) -> Void {
        { [state] record in
            Task { @MainActor in state.requests.add(record) }
        }
    }

    public func stop() {
        timer?.cancel()
        timer = nil
        inFlight?.cancel()
        inFlight = nil
        // Everything else that is in the air. Cancelling the list refresh
        // alone left the three charts and eleven per-item fetches running,
        // each still holding the service of the account being left.
        trendsTask?.cancel()
        trendsTask = nil
        myTrendsTask?.cancel()
        myTrendsTask = nil
        commentersTask?.cancel()
        commentersTask = nil
        for task in accountTasks.values { task.cancel() }
        accountTasks.removeAll()
    }

    // MARK: - Token

    /// Stores a token, verifies it and reports what is wrong if anything is.
    /// Returns the viewer on success so the caller can show who signed in.
    @discardableResult
    public func signIn(token: String) async -> Result<Viewer, GitHubError> {
        let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return .failure(.noToken) }

        let candidate = GitHubService(token: trimmed)
        do {
            let viewer = try await candidate.viewer()
            guard viewer.scopes.isComplete else {
                // Deliberately not stored: a token that cannot do the job
                // would leave the app in a permanently failing state.
                return .failure(.missingScopes(viewer.scopes.missing))
            }

            try await Task.detached(priority: .userInitiated) {
                try Keychain.writeToken(trimmed)
            }.value
            service = candidate
            state.viewer = viewer
            state.hasToken = true
            await refresh()
            restartTimer()
            return .success(viewer)
        } catch let error as GitHubError {
            Log.api.error("sign-in failed: \(error.localizedDescription, privacy: .public)")
            return .failure(error)
        } catch {
            return .failure(.transport(error.localizedDescription))
        }
    }

    /// Forgets the token and everything it fetched.
    ///
    /// All of it, not just the lists: a diff left open belongs to a private
    /// repository, and so do the details, previews and charts behind it.
    /// Signing out has to leave nothing of the account on screen or in
    /// memory.
    public func signOut() {
        try? Keychain.deleteToken()
        stop()
        service = nil
        token = nil
        for task in fullReviewTasks.values { task.cancel() }
        fullReviewTasks = [:]
        state.fullReviews = [:]
        approvedByViewer = [:]
        newsWatch = NewsWatch()
        lastModified = nil
        lastNotificationScope = nil

        state.viewer = nil
        state.hasToken = false
        state.listPullRequests = [:]
        state.visiting = []
        state.listIssues = [:]
        state.listUnread = [:]
        state.notifications = []
        state.notificationsTruncation = nil
        state.previews = [:]
        state.linkedSummaries = [:]
        state.bodyLinks.clear()
        linksInFlight = []
        state.notificationThreads = [:]
        state.pullRequestDetails = [:]
        state.mergeRequirements = [:]
        requirementsReadFor = [:]
        state.issueDetails = [:]
        state.changedFiles = [:]
        // Whole files are an account's source code, as much as a patch is.
        state.fileContents = [:]
        state.fileContentsInFlight = []
        state.viewedFiles = [:]
        state.reviewThreads = [:]
        // Every review window with it: each one shows an account's code
        // and its conversations, and those may not stand after a sign-out.
        // Whatever was written and not sent stays on disk.
        state.openedDiffs = []
        state.readingSince = []
        state.changesSince = [:]
        state.readingCommits = [:]
        state.commitChanges = [:]
        state.checkAnnotations = [:]
        state.reviewFacts = [:]
        state.lineOrigins = [:]
        originPullRequests = [:]
        state.diffImages = [:]
        annotatedChecks = [:]
        state.approval = .idle
        state.merging = .idle
        state.itemWork = [:]
        state.unsentReplies = [:]
        state.repositoryAssignees = [:]
        state.checkProblems = [:]
        // A repository's labels and the people who may be named in it are
        // as much the account's business as anything else here: on a
        // private repository both are a list of a team's work and a list
        // of its members.
        state.repositoryLabels = [:]
        state.repositoryMentions = [:]
        state.pullRequestCommits = [:]
        state.markedPullRequestIDs = []
        state.inspectedPullRequestID = nil
        state.inspectedIssueID = nil
        state.inspectedNotificationID = nil
        state.expandedNotificationID = nil
        state.workloadSelection = nil
        state.dashboard = .unconfigured
        state.trends = .unconfigured
        state.myTrends = .unconfigured
        state.repositoryCommenters = .unconfigured
        state.budgets = RateBudgets()
        state.lastRefreshCost = nil
        state.listFailures = [:]
        state.loadState = .idle
    }

    // MARK: - Refresh

    /// Pull requests this person approved from here, and when. Kept until
    /// GitHub's own answers show the approval, because until then a refresh
    /// would put the row back the way it was before it.
    private var approvedByViewer: [String: Date] = [:]

    /// The rows the guess has been written into since GitHub last spoke.
    ///
    /// `applyOwnApprovals` writes `.approved` into the row and
    /// `forgetSettledApprovals` used to read that same field back as proof
    /// that GitHub had caught up -- so the second call dropped the guess,
    /// and the next refresh put the lagging search answer on screen. The
    /// approval the user had just made disappeared from the row, which is
    /// the one thing this machinery exists to prevent. Cleared when a
    /// refresh replaces the rows, because only then is what they say
    /// GitHub's own account of them.
    private var approvalsApplied: Set<String> = []

    /// Coalesces concurrent calls: a manual refresh during a scheduled one
    /// joins it rather than issuing a second set of requests.
    /// Reads again whatever is on screen.
    ///
    /// Each chart page already had a button for this and ⌘R did not
    /// reach it. The three calls below are exactly the ones those
    /// buttons make, so the key and the button cannot drift apart.
    public func refreshShown() async {
        switch RefreshTarget.showing(state.sidebarSelection) {
        case .lists: await refresh()
        case .workload: await loadDashboard()
        case .trends: await loadTrends(force: true)
        case .myTrends: await loadMyTrends(force: true)
        }
    }

    public func refresh() async {
        if let inFlight {
            await inFlight.value
            // Only where it asked what this call wanted asked. A refresh
            // fixes its searches when it starts, so one already running
            // cannot answer for a list switched on, a preset added or a
            // repository filter changed since -- and `refresh()` is what
            // those changes call to make the result appear at once rather
            // than at the next tick. Joining such a refresh reported
            // success without the new query ever having been sent.
            guard inFlightSearches != searches() else { return }
        }
        let task = Task { await performRefresh() }
        inFlight = task
        await task.value
        inFlight = nil
    }

    /// The searches this refresh runs.
    ///
    /// Only the lists that are shown somewhere or that speak up: one that
    /// appears in neither the menu bar, the popover nor the window is a list
    /// nobody is looking at, and every search costs a request. Switching one back on triggers
    /// a refresh, so it fills in at once rather than at the next tick.
    private func searches() -> [ListSearch] {
        state.settings.savedLists
            .filter {
                $0.isRunnable
                    && (state.settings.listVisibility.isShownAnywhere($0.id)
                        || state.settings.notifiedLists.contains($0.id))
            }
            .flatMap {
                ListQuery.searches(
                    for: $0,
                    repositoryFilters: state.settings.repositoryFilters
                )
            }
    }

    /// The searches the refresh now running went out with, so a call that
    /// wants something else can tell that it was not asked.
    private var inFlightSearches: [ListSearch] = []

    private func performRefresh() async {
        // Fixed here, at the top of the task, so that what is recorded is
        // exactly what is sent.
        let wanted = searches()
        inFlightSearches = wanted

        guard let service else {
            state.loadState = .failed(GitHubError.noToken.localizedDescription)
            return
        }

        // Sit a refresh out rather than run into the wall: every list would
        // fail at once, and the last known state is worth more than a screen
        // of errors. The charts already stop short of this for the same
        // reason, one threshold higher.
        if state.budgets.shouldPause() {
            state.loadState = .paused(until: state.budgets.graphQL?.resetAt)
            return
        }

        state.loadState = .loading
        do {
            // The login is needed for the search qualifiers; resolve it once
            // and keep it for later refreshes.
            let viewer: Viewer
            if let known = state.viewer {
                viewer = known
            } else {
                viewer = try await service.viewer()
                guard !Task.isCancelled else { return }
                state.viewer = viewer
            }

            // Not pasted into the queries -- `@me` means something to
            // GitHub already -- but the review requests come back naming
            // people, and only the login says which of them is this person.
            // Whether to put each round on screen as it lands.
            //
            // Only while there is nothing there to disturb, which in
            // practice means the first load after launch -- the one that
            // used to leave the window empty for as long as every list
            // took together. On a later refresh the rows stay as they are
            // until the whole answer is in: a list that shrank to thirty
            // and grew back would read as the refresh flickering rather
            // than working.
            let fillAsItArrives = state.listPullRequests.isEmpty && state.listIssues.isEmpty

            let fetched = try await service.lists(
                wanted,
                viewer: viewer.login,
                projects: viewer.scopes.has(LinkedItemQuery.projectScope)
            ) { [state] partial in
                guard fillAsItArrives, !Task.isCancelled else { return }
                // The rows only. Totals, unread and the budget are what
                // the finished answer says, and a part of an answer has
                // no business speaking for them.
                state.listPullRequests = partial.pullRequests
                self.forgetWhatMovedOn()
                state.listIssues = partial.issues
            }
            // Cancelled means the token is going or the app is closing.
            // Writing what came back would put a signed-out account's rows
            // back on screen, so nothing is written past this point.
            guard !Task.isCancelled else { return }

            let results = fetched.results
            if let budget = fetched.budget {
                state.budgets.graphQL = budget
                // What GitHub charged for this refresh, for the sentence in
                // settings. Its own figure, not the difference between two
                // readings: details, diffs and linked summaries are fetched
                // between refreshes, and a difference would charge the
                // refresh for those as well.
                state.lastRefreshCost = budget.cost
            }
            state.listPullRequests = results.pullRequests
            forgetWhatMovedOn()
            state.listIssues = results.issues
            await visitAgain(service)
            guard !Task.isCancelled else { return }
            forgetWhatMovedOn()
            rereadAnnotations()
            rereadOpenDetails()
            tidyEditorTrees()
            state.listUnread = fetched.unread
            state.listFailures = fetched.failures
            // These rows are GitHub's own account, so whatever it says
            // about an approval now counts as its answer.
            approvalsApplied.removeAll()
            applyOwnApprovals()

            // Before the news is looked for: what comes back is news.
            let stillPutOff = state.settings.putOff.pruned(knowing: state.allPullRequests)
            if stillPutOff != state.settings.putOff { state.settings.putOff = stillPutOff }

            // A row that is gone takes its detail with it -- and the pane
            // describing it, which would otherwise sit there for good.
            let livePullRequests = Set(state.allPullRequests.map(\.id))
            state.pullRequestDetails = state.pullRequestDetails.filter {
                livePullRequests.contains($0.key)
            }
            state.mergeRequirements = state.mergeRequirements.filter {
                livePullRequests.contains($0.key)
            }
            requirementsReadFor = requirementsReadFor.filter { livePullRequests.contains($0.key) }
            state.changedFiles = state.changedFiles.filter { livePullRequests.contains($0.key) }
            state.viewedFiles = state.viewedFiles.filter { livePullRequests.contains($0.key) }
            state.reviewThreads = state.reviewThreads.filter {
                livePullRequests.contains($0.key)
            }
            // Rows that have gone are no longer selected, or a refresh
            // would leave a review to open for something that is not there.
            state.markedPullRequestIDs.formIntersection(livePullRequests)
            if let inspected = state.inspectedPullRequestID, !livePullRequests.contains(inspected) {
                state.inspectedPullRequestID = nil
            }

            // Descriptions already read for numbers go with their rows.
            state.bodyLinks.keep(livePullRequests.union(Set(state.allIssues.map(\.id))))

            let liveIssues = Set(state.allIssues.map(\.id))
            state.issueDetails = state.issueDetails.filter { liveIssues.contains($0.key) }
            if let inspected = state.inspectedIssueID, !liveIssues.contains(inspected) {
                state.inspectedIssueID = nil
            }

            // `participating=true` drops everything the reader is not part
            // of, which on a busy account is half the stream -- but only
            // where none of it was wanted. `NotificationQuery` decides.
            let participating = NotificationQuery.participating(
                for: state.settings.notificationReasons
            )
            if lastNotificationScope != participating {
                lastModified = nil
                lastNotificationScope = participating
            }
            let fetch = try await service.notifications(
                since: lastModified, participating: participating
            )
            guard !Task.isCancelled else { return }
            lastModified = fetch.lastModified
            githubPollInterval = fetch.pollInterval
            if let budget = fetch.budget { state.budgets.rest = budget }
            // A 304 means nothing changed; keeping the current list is the
            // point of asking conditionally.
            if let items = fetch.items {
                state.notifications = items
                state.notificationsTruncation = fetch.truncation
                // Drop previews for threads that are gone, so the cache does
                // not grow for the life of the process.
                let live = Set(items.map(\.id))
                state.previews = state.previews.filter { live.contains($0.key) }
                prefetchPreviews()
            }

            Notifier.post(news(from: wanted))
            state.loadState = .loaded(.now)
        } catch let error as GitHubError {
            // Not when it was called off: signing out cancels this and then
            // sets the state to idle, and a cancelled request throws like
            // any other -- so without this the footer of a signed-out
            // window reads "cancelled".
            guard !Task.isCancelled else { return }
            Log.api.error("refresh failed: \(error.localizedDescription, privacy: .public)")
            state.loadState = .failed(error.localizedDescription)
        } catch {
            guard !Task.isCancelled else { return }
            state.loadState = .failed(error.localizedDescription)
        }
    }

    /// What happened since the last refresh, in the lists that speak up.
    private var newsWatch = NewsWatch()

    private func news(from searches: [ListSearch]) -> [News] {
        let asked = Set(searches.map(\.listID))
        let answered = state.settings.savedLists.filter {
            asked.contains($0.id) && state.listFailures[$0.id] == nil
        }
        return newsWatch.look(
            at: answered.map { list in
                NewsWatch.Snapshot(
                    list: list,
                    pullRequests: list.content == .pullRequests ? state.pullRequests(in: list) : [],
                    issues: list.content == .issues ? state.issues(in: list) : [],
                    isCutShort: state.unshown(in: list) > 0
                )
            },
            mentions: state.visibleNotifications,
            filters: state.settings.repositoryFilters,
            watched: state.settings.notifiedLists
        )
    }

    // MARK: - Trends

    /// The lowest GraphQL budget the trends fetch will start another period
    /// on. A year of history is the app's most expensive request by far,
    /// and the lists people actually work from must not go dark because a
    /// chart ate the hour's quota.
    static let quotaFloor = 500

    /// Loads the trend charts, one period at a time.
    ///
    /// Publishes after every period so the charts fill in as they arrive:
    /// a year of history takes long enough that a spinner would be the
    /// wrong answer. A cached history is shown first and refreshed behind
    /// it, so the view is never empty when something is known.
    public func loadTrends(force: Bool = false) async {
        // Switching the resolution while a year is still coming in would
        // otherwise leave two loads writing periods into the same charts.
        trendsTask?.cancel()
        let task = Task { await performTrendsLoad(force: force) }
        trendsTask = task
        await task.value
    }

    private func performTrendsLoad(force: Bool) async {
        let repository = state.settings.dashboardRepository
            .trimmingCharacters(in: .whitespaces)
        let resolution = state.settings.trendResolution

        guard !repository.isEmpty else {
            state.trends = .unconfigured
            return
        }

        let cached = trendStore.load(repository: repository, resolution: resolution)
        if let cached, !force, !cached.isStale, cached.isComplete {
            state.trends = .loaded(cached)
            return
        }

        guard let service else {
            // The token is read asynchronously at launch, so this view can
            // open before it arrives. Staying unconfigured lets the reload
            // pick it up, rather than recording a failure that outlives
            // the cause -- which is what the dashboard already does.
            state.trends = .unconfigured
            return
        }

        // Whatever is known stays on screen while the periods come in.
        state.trends = .loading(cached)

        let periods = TrendMath.periods(resolution)

        // What was already open when the window begins, kept by id and
        // added to period by period.
        //
        // A standing count cannot be worked out one period at a time the
        // way the others can: a pull request opened in March and still open
        // in July belongs to every bar in between. Without this first read
        // the early bars would count only what the window itself created,
        // and a backlog that has been there for a year would appear to grow
        // out of nothing.
        var standing: [String: BacklogPullRequest] = [:]
        var shortOfBacklog = false
        var openingQuota: Int?
        if let first = periods.first {
            do {
                let opening = try await service.backlog(
                    matching: BacklogQuery.openingQuery(
                        repository: repository,
                        before: first.start
                    ),
                    quotaFloor: Self.quotaFloor
                )
                for item in opening.items { standing[item.key] = item }
                shortOfBacklog = opening.total > BacklogQuery.searchCap || opening.ranOut
                openingQuota = opening.remainingQuota
            } catch {
                guard !Task.isCancelled else { return }
                // One chart's worth of trouble, not six. This read is the
                // heaviest search the app makes and the only one that is
                // not bounded by a period, so it is also the likeliest to
                // fail -- and the five charts beside it need nothing from
                // it. Carrying on with an empty backlog draws them all and
                // says which one is short, which is what every other
                // failure in this function already does.
                shortOfBacklog = true
            }
        }

        var fresh = TrendData(repository: repository, resolution: resolution)
        for period in periods {
            guard !Task.isCancelled else { return }
            do {
                // The three parts of a period do not depend on each
                // other, and a period is slow enough to be worth splitting.
                // Periods themselves stay sequential: GitHub asks that
                // requests for one user go one after another.
                async let mergedTask = service.mergedTimings(
                    repository: repository,
                    period: period
                )
                async let openedTask = service.openedCounts(
                    repository: repository,
                    period: period
                )
                // Only the pull requests this period created that outlived
                // it: the rest were never open at any boundary, and in a
                // busy repository they are most of what was created.
                async let survivingTask = service.backlog(
                    matching: BacklogQuery.query(repository: repository, period: period),
                    quotaFloor: Self.quotaFloor
                )
                let merged = try await mergedTask
                let opened = try await openedTask
                let surviving = try await survivingTask

                for item in surviving.items { standing[item.key] = item }
                if surviving.total > BacklogQuery.searchCap || surviving.ranOut {
                    shortOfBacklog = true
                }

                fresh.buckets.append(
                    TrendMath.bucket(
                        period: period,
                        merged: merged.timings,
                        openedByPeople: opened.byPeople,
                        openedByEveryone: opened.byEveryone,
                        backlog: Array(standing.values)
                    )
                )
                fresh.fetchedAt = .now
                state.trends = .loading(fresh)

                // Stop while there is still enough budget for the lists.
                //
                // The lower of the two readings, not whichever one came
                // back: these two searches run at once, and taking the
                // first answer meant a stale-higher number let the loop
                // start another period it could not afford.
                let remainingQuota = [
                    opened.remainingQuota, merged.remainingQuota, surviving.remainingQuota,
                    // The opening read can be ten pages of the heaviest
                    // search here. Leaving its reading out meant the loop
                    // entered the first period with no idea what it had
                    // already spent.
                    openingQuota,
                ]
                    .compactMap { $0 }
                    .min()
                openingQuota = nil
                if let remaining = remainingQuota, remaining < Self.quotaFloor {
                    fresh.truncationReason =
                        "Stopped after \(fresh.buckets.count) periods: GitHub's hourly query budget was running low."
                    break
                }
            } catch let error as GitHubError {
                // Periods already fetched are worth showing; only the empty
                // case is a failure.
                guard !Task.isCancelled else { return }
                guard !fresh.buckets.isEmpty else {
                    state.trends = .failed(error.localizedDescription)
                    return
                }
                fresh.truncationReason = error.localizedDescription
                break
            } catch {
                guard !Task.isCancelled else { return }
                guard !fresh.buckets.isEmpty else {
                    state.trends = .failed(error.localizedDescription)
                    return
                }
                fresh.truncationReason = error.localizedDescription
                break
            }
        }

        guard !Task.isCancelled else { return }
        // Said rather than drawn short: GitHub's search stops at a thousand
        // results and reports no error for it, so an "open pull requests"
        // line that is quietly missing a slice would look like good news.
        if shortOfBacklog {
            // Added to whatever else is there rather than claiming the one
            // slot. The two are independent, and the case where both apply
            // is exactly the case where the open-pull-request line is most
            // wrong -- which, left unsaid, reads as good news.
            let short =
                "More open pull requests than GitHub's search will list: the "
                + "\"Open pull requests\" chart counts fewer than there were."
            fresh.truncationReason = fresh.truncationReason.map { "\($0) \(short)" } ?? short
        }
        state.trends = .loaded(fresh)
        trendStore.save(fresh)
    }

    /// Reads who reviewed what in the workload repository.
    ///
    /// One search over the whole window rather than a period at a time:
    /// the figures are a ranking, and a ranking has to be worked out of
    /// one body of pull requests or its rows cannot be compared.
    public func loadReviewerStats(force: Bool = false) async {
        let key = state.settings.dashboardRepository
            .trimmingCharacters(in: .whitespaces)
            + "|" + state.settings.reviewerStatsPeriod.rawValue

        // Already reading exactly this. Starting again would cancel a read
        // most of the way through a minute and a half of work and begin it
        // from the first month -- which, asked twice, never finishes at
        // all.
        if !force, reviewerStatsKey == key, reviewerStatsRunning,
            let running = reviewerStatsTask, !running.isCancelled {
            return await running.value
        }

        reviewerStatsTask?.cancel()
        reviewerStatsKey = key
        reviewerStatsRunning = true
        reviewerStatsGeneration += 1
        let generation = reviewerStatsGeneration
        let task = Task { [weak self] in
            await self?.performReviewerStatsLoad(force: force)
            guard let self, generation == reviewerStatsGeneration else { return }
            reviewerStatsRunning = false
        }
        reviewerStatsTask = task
        await task.value
    }

    private func performReviewerStatsLoad(force: Bool) async {
        let repository = state.settings.dashboardRepository
            .trimmingCharacters(in: .whitespaces)
        let period = state.settings.reviewerStatsPeriod

        guard !repository.isEmpty else {
            state.reviewerStats = .unconfigured
            return
        }
        if !force, let known = state.reviewerStats.data,
            known.repository == repository, known.period == period {
            return
        }
        guard let service else {
            // Not yet rather than failed, as the dashboard does: the
            // keychain read may still be in flight when this view opens.
            state.reviewerStats = .unconfigured
            return
        }

        let since = period.since()
        let slices = ReviewerStatsQuery.slices(since: since)
        var found: [String: ReviewedPullRequest] = [:]
        var total = 0
        var capped = false
        var done = 0

        // Published after every month, not at the end. A busy repository
        // takes a minute and a half to read, and a minute and a half of
        // spinner is indistinguishable from a minute and a half of
        // nothing working -- which is exactly how it was read.
        func publish(_ truncation: String?) {
            state.reviewerStats = .loaded(
                ReviewerStatsData(
                    repository: repository,
                    period: period,
                    since: since,
                    stats: ReviewerStatsMath.summarise(Array(found.values), since: since),
                    pullRequests: found.count,
                    months: (done: done, of: slices.count),
                    truncationReason: truncation
                )
            )
        }

        state.reviewerStats = .loading

        for slice in slices {
            guard !Task.isCancelled else { return }
            do {
                let read = try await service.reviewerStats(
                    repository: repository, range: slice, quotaFloor: Self.quotaFloor
                )
                for pullRequest in read.pullRequests { found[pullRequest.key] = pullRequest }
                total += read.total
                capped = capped || read.capped
                done += 1

                guard !Task.isCancelled else { return }
                if read.ranOut {
                    publish(
                        "Stopped after \(done) of \(slices.count) months:"
                            + " GitHub's hourly query budget was running low."
                    )
                    return
                }
                publish(nil)
            } catch {
                guard !Task.isCancelled else { return }
                // Months already read are worth showing; only the empty
                // case is a failure.
                guard done > 0 else {
                    state.reviewerStats = .failed(error.localizedDescription)
                    return
                }
                publish(error.localizedDescription)
                return
            }
        }

        guard !Task.isCancelled else { return }
        publish(
            capped
                ? "A month in this window held more pull requests than GitHub's search"
                    + " will hand back, so some are missing."
                : nil
        )
        _ = total
    }

    /// Loads the charts about one's own pull requests, period by period.
    ///
    /// Same shape as the repository trends -- cached, published as the
    /// periods arrive, stopping if the quota runs low -- but scoped to the
    /// signed-in user and to whatever repository filters the lists work
    /// under, so it describes the same body of work.
    public func loadMyTrends(force: Bool = false) async {
        myTrendsTask?.cancel()
        let task = Task { await performMyTrendsLoad(force: force) }
        myTrendsTask = task
        await task.value
    }

    private func performMyTrendsLoad(force: Bool) async {
        guard let service else {
            // A refresh that cannot run should not erase what is on screen.
            // Everywhere else here follows the same rule: a 304 keeps the
            // list, and a failed period keeps the ones already fetched.
            if state.myTrends.data == nil { state.myTrends = .unconfigured }
            return
        }

        let login: String
        if let viewer = state.viewer {
            login = viewer.login
        } else {
            do {
                let viewer = try await service.viewer()
                state.viewer = viewer
                login = viewer.login
            } catch {
                guard !Task.isCancelled else { return }
                state.myTrends = .failed(error.localizedDescription)
                return
            }
        }

        let resolution = state.settings.trendResolution
        let cached = trendStore.loadMine(login: login, resolution: resolution)
        if let cached, !force, !cached.isStale, cached.isComplete {
            state.myTrends = .loaded(cached)
            return
        }

        state.myTrends = .loading(cached)

        let filters = state.settings.repositoryFilters
        var fresh = MyTrendData(login: login, resolution: resolution)
        for period in TrendMath.periods(resolution) {
            guard !Task.isCancelled else { return }
            do {
                async let openedTask = service.myPullRequests(
                    matching: MyTrendQuery.openedQuery(
                        login: login,
                        repositoryFilters: filters,
                        period: period
                    )
                )
                async let mergedTask = service.mergedTimings(
                    matching: MyTrendQuery.mergedQuery(
                        login: login,
                        repositoryFilters: filters,
                        period: period
                    )
                )
                async let answeredTask = service.reviewResponses(
                    matching: MyTrendQuery.reviewedQuery(
                        login: login,
                        repositoryFilters: filters,
                        period: period
                    ),
                    viewer: login
                )
                let opened = try await openedTask
                let merged = try await mergedTask
                let answered = try await answeredTask

                fresh.buckets.append(
                    TrendMath.myBucket(
                        period: period,
                        opened: opened.facts,
                        merged: merged.timings,
                        responses: answered.responses
                    )
                )
                fresh.fetchedAt = .now
                state.myTrends = .loading(fresh)

                let quota = [opened.remainingQuota, merged.remainingQuota, answered.remainingQuota]
                    .compactMap { $0 }
                    .min()
                if let quota, quota < Self.quotaFloor {
                    fresh.truncationReason =
                        "Stopped after \(fresh.buckets.count) periods: GitHub's hourly query budget was running low."
                    break
                }
            } catch {
                guard !Task.isCancelled else { return }
                guard !fresh.buckets.isEmpty else {
                    state.myTrends = .failed(error.localizedDescription)
                    return
                }
                fresh.truncationReason = error.localizedDescription
                break
            }
        }

        guard !Task.isCancelled else { return }
        state.myTrends = .loaded(fresh)
        trendStore.save(fresh)
    }

    /// Reads who comments across the whole dashboard repository.
    ///
    /// Its own fetch, and only when that side of the switch is showing: it
    /// covers every pull request in the repository rather than the handful
    /// you opened, which is a different order of magnitude.
    public func loadRepositoryCommenters(force: Bool = false) async {
        commentersTask?.cancel()
        let task = Task { await performCommentersLoad(force: force) }
        commentersTask = task
        await task.value
    }

    private func performCommentersLoad(force: Bool) async {
        let repository = state.settings.dashboardRepository
            .trimmingCharacters(in: .whitespaces)
        guard !repository.isEmpty else {
            state.repositoryCommenters = .unconfigured
            return
        }

        let resolution = state.settings.trendResolution
        let cached = trendStore.loadCommenters(repository: repository, resolution: resolution)
        if let cached, !force, !cached.isStale, cached.isComplete {
            state.repositoryCommenters = .loaded(cached)
            return
        }

        guard let service else {
            // Not yet rather than failed. This one is driven by a
            // `.task(id:)` that only fires again when its key changes, so
            // a failure recorded here stood until the reader changed the
            // resolution or the repository by hand.
            state.repositoryCommenters = .unconfigured
            return
        }

        state.repositoryCommenters = .loading(cached)

        var fresh = CommenterData(repository: repository, resolution: resolution)
        for period in TrendMath.periods(resolution) {
            guard !Task.isCancelled else { return }
            do {
                let page = try await service.myPullRequests(
                    matching: MyTrendQuery.repositoryQuery(repository: repository, period: period)
                )
                fresh.add(page.facts)
                state.repositoryCommenters = .loading(fresh)

                if let remaining = page.remainingQuota, remaining < Self.quotaFloor {
                    fresh.truncationReason =
                        "Stopped after \(fresh.periodsRead) periods: GitHub's hourly query budget was running low."
                    break
                }
            } catch {
                guard !Task.isCancelled else { return }
                guard fresh.periodsRead > 0 else {
                    state.repositoryCommenters = .failed(error.localizedDescription)
                    return
                }
                fresh.truncationReason = error.localizedDescription
                break
            }
        }

        guard !Task.isCancelled else { return }
        state.repositoryCommenters = .loaded(fresh)
        trendStore.save(fresh)
    }

    // MARK: - Dashboard

    /// Loads every open pull request in the dashboard repository.
    ///
    /// Separate from the refresh cycle: it covers a whole repository rather
    /// than the user's own queue, and is only worth fetching while that view
    /// is open.
    public func loadDashboard() async {
        let repository = state.settings.dashboardRepository
            .trimmingCharacters(in: .whitespaces)
        guard !repository.isEmpty else {
            state.dashboard = .unconfigured
            return
        }
        guard let service else {
            // The token is read asynchronously at launch, so this view can
            // open before it arrives. Staying unconfigured lets the reload
            // below pick it up, rather than showing a spurious failure.
            state.dashboard = .unconfigured
            return
        }

        state.dashboard = .loading
        do {
            let fetched = try await service.repositoryPullRequests(repository)
            if let budget = fetched.budget { state.budgets.graphQL = budget }
            state.dashboard = .loaded(DashboardData.summarise(
                fetched.entries,
                repository: repository,
                unread: fetched.unread
            ))
        } catch let error as GitHubError {
            Log.api.error("dashboard failed: \(error.localizedDescription, privacy: .public)")
            state.dashboard = .failed(error.localizedDescription)
        } catch {
            state.dashboard = .failed(error.localizedDescription)
        }
    }

    // MARK: - Pull request detail

    /// Opens the detail pane for a pull request, fetching its detail the
    /// first time.
    public func inspect(_ item: PullRequestItem) {
        // The list's selection too, so the highlight follows the pane
        // when the move came from the menu, the arrow keys or "Show in
        // list" rather than from a click.
        state.markedPullRequestIDs = [item.id]
        state.inspectedPullRequestID = item.id
        loadDetailIfNeeded(for: item.id)
    }

    /// Moves the detail pane one row up or down the list on screen.
    ///
    /// Behind the menu items, and behind them the keyboard: a list bound to
    /// the same selection already moves with the arrow keys, but only while
    /// it has focus, and the pane should be reachable from anywhere in the
    /// window.
    public func moveInspection(by offset: Int) {
        switch state.sidebarSelection {
        case .list:
            switch state.selectedList?.content {
            case .pullRequests:
                if let next = Self.step(
                    state.inspectableItems,
                    from: state.inspectedPullRequestID,
                    by: offset
                ) {
                    inspect(next)
                }
            case .issues:
                if let next = Self.step(
                    state.inspectableIssues,
                    from: state.inspectedIssueID,
                    by: offset
                ) {
                    inspect(next)
                }
            case nil:
                break
            }
        case .mentions:
            if let next = Self.step(
                state.inspectableNotifications,
                from: state.inspectedNotificationID,
                by: offset
            ) {
                inspect(next)
            }
        case .dashboard:
            if let next = Self.step(
                state.inspectableWorkload,
                from: state.workloadSelection?.id,
                by: offset
            ) {
                state.workloadSelection = next
            }
        case .trends, .myTrends, .settings:
            break
        }
    }

    /// The row `offset` steps along from the one open now.
    ///
    /// Stops at the ends rather than wrapping: a list that jumps from the
    /// last row back to the first loses the reader's place, and in a long
    /// queue it is not even visible that it happened.
    static func step<Item: Identifiable>(
        _ items: [Item],
        from current: Item.ID?,
        by offset: Int
    ) -> Item? {
        guard !items.isEmpty else { return nil }
        guard
            let current,
            let index = items.firstIndex(where: { $0.id == current })
        else {
            // Nothing open yet: start at the end the user is heading for.
            return offset < 0 ? items.last : items.first
        }
        let next = index + offset
        return items.indices.contains(next) ? items[next] : nil
    }

    // MARK: - Putting off

    /// Takes pull requests out of the lists for a while.
    public func putOff(_ ids: [String], _ choice: PutOff.Choice) {
        var putOff = state.settings.putOff
        for id in ids {
            guard let item = state.pullRequest(withID: id),
                let record = choice.putOff(item)
            else { continue }
            putOff[id] = record
        }
        state.settings.putOff = putOff
        // The pane goes with the row it describes.
        state.markedPullRequestIDs.subtract(ids)
        if let inspected = state.inspectedPullRequestID, ids.contains(inspected) {
            closeInspector()
        }
    }

    public func bringBack(_ ids: [String]) {
        for id in ids {
            state.settings.putOff[id] = nil
            newsWatch.expect(id)
        }
    }

    /// Closes whichever detail the pane is showing.
    public func closeInspector() {
        state.markedPullRequestIDs = []
        state.inspectedPullRequestID = nil
        state.inspectedIssueID = nil
        state.inspectedNotificationID = nil
        state.workloadSelection = nil
    }

    /// Lists a workload bar's pull requests, or puts them away when that bar
    /// is the one already open.
    ///
    /// Clicking the same bar twice closes the pane: a chart has no row to
    /// click away from, so without this the only way out would be the pane's
    /// own button.
    public func toggleWorkload(_ selection: WorkloadSelection) {
        state.workloadSelection = state.workloadSelection == selection ? nil : selection
    }

    /// Refetches even when a detail is cached, for the pane's reload button.
    ///
    /// The ticks and the review comments go with it. Both are claimed by
    /// their loaders before the request goes out and left claimed when it
    /// fails, which is what stops a redraw asking again -- but it also
    /// meant one failed request hid a pull request's review comments for
    /// the life of the process, with nothing able to ask a second time.
    /// This button is that second time. It is also the answer to a diff
    /// that has moved on: after a force-push, comments anchored to the old
    /// line numbers are worse than none.
    /// Notes which commit a pull request's cached detail belongs to.
    ///
    /// Written when the first of the four is fetched rather than by each
    /// of them: they are dropped together, so they cannot afterwards come
    /// from different commits.
    private func rememberCommit(of item: PullRequestItem) {
        guard state.detailCommits[item.id] == nil, let head = item.headCommit else { return }
        state.detailCommits[item.id] = head
    }

    /// Drops what belongs to a commit that is no longer the head.
    ///
    /// Dropped rather than fetched again: most of these are pull requests
    /// nobody is looking at, and a request each would be a refresh spent
    /// on panes nobody has open. The one being inspected is asked for
    /// again straight away, because somebody is reading it.
    func forgetWhatMovedOn() {
        let moved = AppState.movedOn(state.allPullRequests, fetchedAt: state.detailCommits)
        guard !moved.isEmpty else { return }
        for id in moved {
            state.detailCommits[id] = nil
            state.pullRequestDetails[id] = nil
            state.mergeRequirements[id] = nil
            state.changedFiles[id] = nil
            state.viewedFiles[id] = nil
            state.reviewThreads[id] = nil
            state.pullRequestCommits[id] = nil
        }
        if let inspected = state.inspectedPullRequestID, moved.contains(inspected) {
            loadDetailIfNeeded(for: inspected)
            loadFilesIfNeeded(for: inspected)
        }
    }

    public func reloadDetail(for id: String) {
        state.detailCommits[id] = nil
        state.pullRequestDetails[id] = nil
        state.mergeRequirements[id] = nil
        state.changedFiles[id] = nil
        state.viewedFiles[id] = nil
        state.reviewThreads[id] = nil
        loadDetailIfNeeded(for: id)
    }

    /// Fetches a pull request's detail unless it is already there.
    ///
    /// Public because the selection can move without going through
    /// `inspect`: the list is bound straight to it, so the arrow keys change
    /// the id and the window controller asks for the payload afterwards.
    public func loadDetailIfNeeded(for id: String) {
        // Already fetched or in flight.
        guard state.pullRequestDetails[id] == nil else { return }
        if let item = state.pullRequest(withID: id) { rememberCommit(of: item) }
        guard let service else {
            state.pullRequestDetails[id] = .failed(GitHubError.noToken.localizedDescription)
            return
        }

        state.pullRequestDetails[id] = .loading
        accountTask { [weak self] in
            do {
                let detail = try await service.pullRequestDetail(id: id)
                guard let self, !Task.isCancelled else { return }
                state.pullRequestDetails[id] = .loaded(detail)
                // A detail fetched moments after approving can still answer
                // with the review set from before it.
                applyOwnApprovals()
            } catch let error as GitHubError {
                guard let self, !Task.isCancelled else { return }
                Log.api.error("detail failed: \(error.localizedDescription, privacy: .public)")
                state.pullRequestDetails[id] = .failed(error.localizedDescription)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.pullRequestDetails[id] = .failed(error.localizedDescription)
            }
        }

        loadFilesIfNeeded(for: id)
        loadMergeRequirements(for: id)
    }

    /// The files a pull request touches, fetched beside its detail.
    ///
    /// Its own request and its own state: it goes to the REST API, which has
    /// an hourly budget of its own, and it is the slower of the two -- the
    /// rest of the pane should not wait behind a diff.
    public func loadFilesIfNeeded(for id: String) {
        _ = files(for: id)
    }

    /// The same fetch, as something that can be waited on.
    ///
    /// Opening several reviews at once has to know when each one's files
    /// have arrived, and the fire-and-forget version only wrote them into
    /// the state. One task per pull request is kept so that a second ask
    /// while the first is still in flight waits for it rather than
    /// fetching the same list again -- which is what a row already being
    /// read and then selected for review would otherwise do.
    @discardableResult
    func files(for id: String) -> Task<[ChangedFile]?, Never>? {
        if case .loaded(let ready) = state.changedFiles[id] {
            return Task { ready }
        }
        if let running = fileFetches[id] { return running }
        guard let service, let item = state.pullRequest(withID: id) else { return nil }

        rememberCommit(of: item)
        state.changedFiles[id] = .loading
        loadViewedFilesIfNeeded(for: id)

        let task = Task { [weak self] () -> [ChangedFile]? in
            defer { self?.fileFetches[id] = nil }
            do {
                let files = try await service.changedFiles(
                    repository: item.repository, number: item.number
                )
                guard let self, !Task.isCancelled else { return nil }
                state.changedFiles[id] = .loaded(files)
                return files
            } catch let error as GitHubError {
                guard let self, !Task.isCancelled else { return nil }
                Log.api.error("files failed: \(error.localizedDescription, privacy: .public)")
                state.changedFiles[id] = .failed(error.localizedDescription)
                return nil
            } catch {
                guard let self, !Task.isCancelled else { return nil }
                state.changedFiles[id] = .failed(error.localizedDescription)
                return nil
            }
        }
        fileFetches[id] = task
        return task
    }

    // MARK: - Opening reviews

    /// How many reviews one command will open.
    ///
    /// Each is a detail, a file list and a set of review threads --
    /// three requests, two of them against the hourly REST allowance --
    /// and a window of its own. Twelve tabs is already more than anybody
    /// reads in a sitting; a stray Command-A over a list of four hundred
    /// should not spend the hour's budget and fill the screen.
    public static let maximumReviewsAtOnce = 12

    /// Opens a review for each of these, one tab apiece.
    ///
    /// Every file list is asked for at once and the tabs are opened in
    /// the list's order as each answer arrives. The waiting is all
    /// network -- one `pulls/N/files` measured at 0.47 seconds -- so
    /// fetching them one after another spent that once per tab: six
    /// seconds for twelve of them, which is what opening several
    /// reviews felt like. Asked together it is one wait for all of them.
    ///
    /// Started together, awaited in order. The order is the list's, and
    /// it decides which window the rest become tabs of; opening them as
    /// they happened to come back would have made that the luck of the
    /// network.
    ///
    /// Twelve concurrent reads are nothing to GitHub -- they are twelve
    /// requests of an hourly five thousand, and the secondary limit is
    /// about sustained bursts rather than a dozen at once.
    public func openReviews(for ids: [String]) {
        let wanted = Array(ids.prefix(Self.maximumReviewsAtOnce))
        guard !wanted.isEmpty else { return }

        // Asked for before anything is awaited, which is what overlaps
        // them. The detail and the conversations go out now too: they
        // are wanted by the time the window is up, and nothing waits on
        // them.
        for id in wanted {
            loadDetailIfNeeded(for: id)
            loadReviewThreadsIfNeeded(for: id)
        }
        let fetches = wanted.map { (id: $0, files: files(for: $0)) }

        accountTask { [weak self] in
            for fetch in fetches {
                guard let self, !Task.isCancelled else { return }
                await openReview(for: fetch.id, files: await fetch.files?.value)
            }
        }
    }

    // MARK: - Opening one by its address

    /// Visits still being opened, which a refresh must not tidy away.
    private var arriving: Set<String> = []

    /// Opens a pull request that need not be in any list.
    ///
    /// Answers with its id, and says out loud what went wrong, unlike
    /// opening a row: somebody typed an address and is waiting for a window.
    @discardableResult
    public func openReview(at address: PullRequestAddress) async throws -> String {
        let known = state.allPullRequests.first {
            $0.number == address.number
                && $0.repository.caseInsensitiveCompare(address.repository) == .orderedSame
        }
        let item: PullRequestItem
        if let known {
            item = known
        } else {
            guard let service else { throw GitHubError.noToken }
            let account = token
            guard let found = try await service.pullRequest(at: address) else {
                throw VisitFailure.notFound(address)
            }
            item = found
            // Signed out while it was being asked for.
            guard token == account, !Task.isCancelled else { throw GitHubError.noToken }
            state.visiting.removeAll { $0.id == item.id }
            state.visiting.append(item)
        }

        guard state.openedDiff(for: item.id) == nil else { return item.id }
        arriving.insert(item.id)
        defer { arriving.remove(item.id) }
        loadDetailIfNeeded(for: item.id)
        loadReviewThreadsIfNeeded(for: item.id)
        // One that failed before is asked again: this is a new request.
        if case .failed = state.changedFiles[item.id] { state.changedFiles[item.id] = nil }
        let files = await files(for: item.id)?.value
        if let files, !files.isEmpty {
            await openReview(for: item.id, files: files)
            return item.id
        }
        state.visiting.removeAll { $0.id == item.id }
        if case .failed(let why) = state.changedFiles[item.id] { throw VisitFailure.files(why) }
        throw VisitFailure.empty(address)
    }

    /// Opens the review of the pull request a notification is about.
    public func openReview(for notification: NotificationItem) {
        guard let address = notification.pullRequest,
            state.itemWork[notification.id]?.isWorking != true
        else { return }
        state.itemWork[notification.id] = .working("Opening\u{2026}")
        accountTask { [weak self] in
            do {
                try await self?.openReview(at: address)
                self?.state.itemWork[notification.id] = nil
            } catch {
                guard !Task.isCancelled else { return }
                self?.state.itemWork[notification.id] = .failed(error.localizedDescription)
            }
        }
    }

    /// Reads the visiting pull requests again and lets go of those whose
    /// review has been closed.
    private func visitAgain(_ service: GitHubService) async {
        let wanted = state.visiting.map(\.id).filter {
            state.openedDiff(for: $0) != nil || arriving.contains($0)
        }
        state.visiting.removeAll { !wanted.contains($0.id) }
        guard !wanted.isEmpty, let fresh = try? await service.pullRequests(withIDs: wanted),
            !Task.isCancelled
        else { return }
        let byID = Dictionary(fresh.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        state.visiting = state.visiting.map { byID[$0.id] ?? $0 }
    }

    private func openReview(for id: String, files: [ChangedFile]?) async {
        guard
            let item = state.pullRequest(withID: id),
            let first = files?.first,
            let files,
            !Task.isCancelled
        else { return }
        open(
            OpenedDiff(
                pullRequestID: id, path: first.path, files: files,
                url: item.url, commit: item.headCommit
            )
        )
    }

    // MARK: - Viewed files

    /// Which files GitHub says this person has ticked off.
    ///
    /// Its own request beside the patches: the patches come from REST,
    /// which does not carry the tick, and this comes from GraphQL, which
    /// does not carry the patch. Joined on the path, which is what both
    /// sides key on.
    ///
    /// A failure here is quiet. The diff is readable without the ticks, and
    /// an error banner over somebody's review for a checkbox would be worse
    /// than the missing checkbox.
    public func loadViewedFilesIfNeeded(for id: String) {
        guard state.viewedFiles[id] == nil, let service else { return }
        // Claimed straight away, so a second opening does not ask again
        // while the first is still in flight.
        state.viewedFiles[id] = [:]

        accountTask { [weak self] in
            do {
                let fetched = try await service.viewedFiles(pullRequestID: id)
                guard let self, !Task.isCancelled else { return }
                // Merged rather than assigned: a tick set while this was in
                // flight is newer than what the request went out to ask.
                state.viewedFiles[id] = fetched.states.merging(
                    state.viewedFiles[id] ?? [:]
                ) { _, mine in mine }
                if let budget = fetched.budget { state.budgets.graphQL = budget }
            } catch {
                Log.api.error("viewed files failed: \(error.localizedDescription, privacy: .public)")
                // Left empty rather than nil: asking again on every redraw
                // would spend the budget on an answer that just failed.
            }
        }
    }

    // MARK: - Review comments

    /// The conversations hanging off the diff, fetched when it is opened.
    ///
    /// Not with the file list: this query carries every comment body, and
    /// arrowing down a list of pull requests should not pay for the
    /// discussion on each of them.
    ///
    /// Quiet on failure, for the same reason as the ticks: a diff with no
    /// comments beside it is still a diff, and an error banner over
    /// somebody's review would be worse than their absence.
    /// Fetches the whole of a file, for the lines a patch leaves out.
    ///
    /// Once per blob and never twice at a time: a blob is named by its
    /// own contents, so what has been read cannot have changed, and a
    /// second press while the first request is in the air would be a
    /// second request for the same answer.
    public func loadFileContent(blob: String, inRepository repository: String) {
        guard
            state.fileContents[blob] == nil,
            !state.fileContentsInFlight.contains(blob)
        else { return }
        guard let service else { return }
        state.fileContentsInFlight.insert(blob)
        Task { [weak self] in
            guard let self else { return }
            defer { state.fileContentsInFlight.remove(blob) }
            do {
                let found = try await service.fileContents(
                    inRepository: repository, blobs: [blob]
                )
                for (blob, content) in found { state.fileContents[blob] = content }
            } catch {
                // Said where the row is, rather than swallowed: somebody
                // pressed something and is owed an answer.
                state.fileContents[blob] = .missing
            }
        }
    }

    public func loadReviewThreadsIfNeeded(for id: String) {
        guard state.reviewThreads[id] == nil, let service else { return }
        // Claimed straight away, so reopening the diff while the first
        // request is in flight does not start a second.
        state.reviewThreads[id] = []

        accountTask { [weak self] in
            do {
                let fetched = try await service.reviewThreads(pullRequestID: id)
                guard let self, !Task.isCancelled else { return }
                state.reviewThreads[id] = fetched.threads
                if let budget = fetched.budget { state.budgets.graphQL = budget }
            } catch {
                Log.api.error(
                    "review threads failed: \(error.localizedDescription, privacy: .public)"
                )
                // Left empty rather than nil: asking again on every redraw
                // would spend the budget on an answer that just failed.
            }
        }
    }

    /// Ticks a file off, or takes the tick back, on GitHub and here.
    ///
    /// Shown straight away and corrected if GitHub refuses. A tick is a
    /// private, reversible note to yourself that nobody else sees, so it
    /// asks nothing first -- unlike the approval, which is public and
    /// final.
    public func setViewed(_ viewed: Bool, path: String, in pullRequestID: String) {
        guard service != nil || state.isSample else { return }
        let previous = state.viewedState(of: path, in: pullRequestID)
        guard previous != (viewed ? .viewed : .unviewed) else { return }

        state.viewedFiles[pullRequestID, default: [:]][path] = viewed ? .viewed : .unviewed

        // Made-up files have nowhere to be sent. The tick stands on its own
        // so the folding, and the scroll that follows it, can be worked.
        guard let service else { return }

        accountTask { [weak self] in
            do {
                try await service.setViewed(viewed, pullRequestID: pullRequestID, path: path)
            } catch {
                guard let self, !Task.isCancelled else { return }
                Log.api.error("marking viewed failed: \(error.localizedDescription, privacy: .public)")
                // Put back what it was, rather than leave a tick on screen
                // that GitHub does not have.
                state.viewedFiles[pullRequestID, default: [:]][path] = previous
            }
        }
    }

    // MARK: - Links

    /// References a request is already out for, so a second panel opening
    /// on the same link does not start a race with the first.
    private var linksInFlight: Set<String> = []

    /// Looks up the issues and pull requests named by an item, once.
    ///
    /// Only what is not already known, and only when a panel actually asks:
    /// a link nobody opens costs nothing. What comes back is kept for the
    /// run -- what an issue is about does not change between two glances at
    /// the same diff.
    public func loadLinksIfNeeded(_ references: [ItemReference]) {
        let wanted = references.filter(needsLookup)
        guard !wanted.isEmpty else { return }
        guard let service else {
            // Said rather than left spinning -- but `needsLookup` treats a
            // failure as worth another try, so a panel opened in the moment
            // before `start()` has read the keychain answers itself the
            // next time it is opened.
            for reference in wanted {
                state.linkedSummaries[reference.id] = .failed(
                    GitHubError.noToken.localizedDescription
                )
            }
            return
        }

        for reference in wanted {
            state.linkedSummaries[reference.id] = .loading
            linksInFlight.insert(reference.id)
        }

        // Read once, here: ProjectsV2 sits behind a scope of its own and
        // its columns behind a second one, and asking for either with a
        // token that lacks it has GitHub refuse the whole query rather
        // than leave the field out.
        let scopes = state.viewer?.scopes
        let projects = scopes?.has(LinkedItemQuery.projectScope) ?? false
        let columns = scopes?.has(LinkedItemQuery.columnScope) ?? false

        accountTask { [weak self] in
            // One request per batch, in turn rather than at once: each is
            // charged, and the budget reading that comes back with the last
            // one should be the last word.
            for batch in LinkedItemQuery.batches(wanted) {
                do {
                    let fetched = try await service.linkedItems(
                        batch, projects: projects, columns: columns
                    )
                    guard let self, !Task.isCancelled else { return }
                    for reference in batch {
                        // Absent from an answer that did ask for it is the
                        // same as not there.
                        state.linkedSummaries[reference.id] =
                            fetched.summaries[reference] ?? .missing
                        linksInFlight.remove(reference.id)
                    }
                    if let budget = fetched.budget { state.budgets.graphQL = budget }
                } catch {
                    guard let self, !Task.isCancelled else { return }
                    Log.api.error("links failed: \(error.localizedDescription, privacy: .public)")
                    for reference in batch {
                        state.linkedSummaries[reference.id] = .failed(error.localizedDescription)
                        linksInFlight.remove(reference.id)
                    }
                }
            }
        }
    }

    /// Whether this one is worth asking about now.
    ///
    /// A failure is worth another try -- the token may have arrived since,
    /// or the network come back -- but only when nothing is already on its
    /// way for it, or the older answer would land on top of the newer one.
    private func needsLookup(_ reference: ItemReference) -> Bool {
        guard !linksInFlight.contains(reference.id) else { return false }
        switch state.linkedSummaries[reference.id] {
        case nil, .failed: return true
        case .loading, .loaded, .missing: return false
        }
    }

    /// Asks again for one link, after a failure or because it is stale.
    public func reloadLink(_ reference: ItemReference) {
        guard !linksInFlight.contains(reference.id) else { return }
        state.linkedSummaries[reference.id] = nil
        loadLinksIfNeeded([reference])
    }

    // MARK: - Writing a review

    /// Adds a remark to the review being written for this pull request,
    /// starting one if there is none.
    ///
    /// Kept rather than sent. A reviewer reads a diff, says several
    /// things, and then says what they think of the whole -- sending each
    /// remark as it is written would notify the author five times about
    /// one reading.
    public func addRemark(
        to item: PullRequestItem, path: String, line: Int, startLine: Int? = nil,
        side: ReviewThread.Side, body: String
    ) {
        let written = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else { return }

        var draft = draft(for: item)
        draft.add(
            DraftComment(
                path: path, line: line, startLine: startLine, side: side, body: written,
                code: code(
                    at: (startLine ?? line)...line, of: path, side: side,
                    in: filesOnScreen(of: item.id)
                )
            )
        )
        keep(draft)
    }

    /// The review being written for this pull request, or a new one bound
    /// to the commit on screen.
    ///
    /// The commit of the diff that is open, not the newest head: a refresh
    /// may have learned of a push while an older diff is still being read,
    /// and the remarks are about what is being read.
    private func draft(for item: PullRequestItem) -> ReviewDraft {
        state.reviewDrafts[item.id]
            ?? ReviewDraft(pullRequestID: item.id, commit: commitBeingRead(of: item))
    }

    /// The commit whose diff is on screen, or the head where none is.
    func commitBeingRead(of item: PullRequestItem) -> String? {
        state.openedDiff(for: item.id)?.commit ?? item.headCommit
    }

    private func filesOnScreen(of id: String) -> [ChangedFile] {
        if let opened = state.openedDiff(for: id) { return opened.files }
        if case .loaded(let files) = state.changedFiles[id] { return files }
        return []
    }

    private func code(
        at lines: ClosedRange<Int>, of path: String, side: ReviewThread.Side,
        in files: [ChangedFile]
    ) -> RemarkedCode? {
        files.first { $0.path == path }?.patch.flatMap {
            RemarkAnchoring.code(at: lines, side: side, in: $0)
        }
    }

    /// Narrows a review to what changed since the last one, or shows all
    /// of it again.
    public func readSince(_ span: ReviewSpan?, in opened: OpenedDiff) {
        guard let span else {
            state.readingSince.remove(opened.pullRequestID)
            return
        }
        state.readingSince.insert(opened.pullRequestID)
        state.readingCommits[opened.pullRequestID] = nil
        // One that failed is asked for again; the rest stands.
        switch state.changesSince[span] {
        case .failed, nil: break
        default: return
        }
        guard let service else {
            state.changesSince[span] = .failed(GitHubError.noToken.localizedDescription)
            return
        }
        state.changesSince[span] = .loading
        accountTask { [weak self] in
            do {
                let changes = try await service.changes(over: span, within: opened.files)
                guard let self, !Task.isCancelled else { return }
                state.changesSince[span] = changes
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.changesSince[span] = .failed(error.localizedDescription)
            }
        }
    }

    /// Moves a half-written review to the diff that is about to be read.
    ///
    /// Done as the diff opens rather than when the push is noticed: only
    /// then are the new files here, and only then is anybody looking who
    /// can deal with a remark that lost its lines.
    public func carryDraft(for id: String, to commit: String?, files: [ChangedFile]) {
        guard let commit, let draft = state.reviewDrafts[id], let written = draft.commit
        else { return }
        let moved = written == commit
            ? draft.rememberingCode(from: files) : draft.carried(to: commit, files: files)
        if moved != draft { keep(moved) }
    }

    /// Opens a diff, with the review being written brought along to it.
    public func open(_ diff: OpenedDiff) {
        carryDraft(for: diff.pullRequestID, to: diff.commit, files: diff.files)
        state.openDiff(diff)
        loadAround(diff)
    }

    /// Makes a comment for the conversation out of a remark that has no
    /// line any more.
    public func makeNote(of id: UUID, in pullRequestID: String) {
        guard var draft = state.reviewDrafts[pullRequestID] else { return }
        draft.makeNote(of: id)
        keep(draft)
    }

    /// What this review says about the whole pull request, and what it
    /// says in the conversation tab.
    ///
    /// Kept rather than sent, like every other box in a diff: one press
    /// sends what somebody wrote while reading. A draft is made for them
    /// if there is none, so a review that is only a sentence about the
    /// whole still has somewhere to live until it goes.
    public func setReviewBody(_ text: String, on item: PullRequestItem) {
        change(item) { $0.body = text }
    }

    public func setConversationNote(_ text: String, on item: PullRequestItem) {
        change(item) { $0.conversation = text }
    }

    /// A draft with one field changed, kept or thrown away.
    ///
    /// Thrown away when nothing is left in it: a draft holding two empty
    /// strings would keep the window asking whether to discard an unsent
    /// review that nobody wrote.
    private func change(_ item: PullRequestItem, _ edit: (inout ReviewDraft) -> Void) {
        var draft = draft(for: item)
        edit(&draft)
        if draft.isEmpty {
            discardDraft(for: item.id)
        } else {
            keep(draft)
        }
    }

    public func changeRemark(_ id: UUID, in pullRequestID: String, to body: String) {
        guard var draft = state.reviewDrafts[pullRequestID] else { return }
        draft.change(id, to: body)
        keep(draft)
    }

    public func removeRemark(_ id: UUID, in pullRequestID: String) {
        guard var draft = state.reviewDrafts[pullRequestID] else { return }
        draft.remove(id)
        keep(draft)
    }

    /// A note for the conversation, changed or emptied. Emptied means
    /// gone: a note with nothing in it is not one anybody meant to send.
    public func changeNote(_ id: UUID, in pullRequestID: String, to body: String) {
        guard var draft = state.reviewDrafts[pullRequestID],
            let index = draft.notes.firstIndex(where: { $0.id == id })
        else { return }
        let written = body.trimmingCharacters(in: .whitespacesAndNewlines)
        if written.isEmpty {
            draft.notes.remove(at: index)
        } else {
            draft.notes[index].body = written
        }
        draft.isEmpty ? discardDraft(for: pullRequestID) : keep(draft)
    }

    public func removeNote(_ id: UUID, in pullRequestID: String) {
        changeNote(id, in: pullRequestID, to: "")
    }

    // MARK: - Full review

    /// Checks the pull request out at its own commit and has Claude Code
    /// read it with the whole repository open.
    ///
    /// Owned here rather than by the button: it takes minutes, and the
    /// diff it was started from may be closed long before it finishes.
    /// What it proposes goes into the draft whatever is on screen.
    public func startFullReview(of item: PullRequestItem, files: [ChangedFile]) {
        guard state.fullReviews[item.id]?.isRunning != true else { return }
        // The commit the files are from, which is not the head once somebody
        // has pushed over an open diff.
        guard let commit = commitBeingRead(of: item) else {
            state.fullReviews[item.id] = .failed(
                "This pull request has not been read since the app learned which commit it is at. Refresh and try again."
            )
            return
        }
        let root = RepositoryClones.root(from: state.settings.fullReviewRoot)
        let brief = state.settings.fullReviewBrief
        let voice = state.settings.fullReviewVoice
        let repositoryBrief = RepositoryBriefs.brief(
            for: item.repository, in: state.settings.repositoryBriefs
        )
        let token = token
        let id = item.id
        // The tickets the pull request says it resolves: the number its
        // title opens with, and whatever GitHub has it closing. A ticket it
        // only mentions is context, not the thing to check it against.
        let wanted = state.links(of: item).filter { $0.kind == .closes }.map(\.reference)
        var run = FullReviewRun()
        run.begin(.ticket)
        state.fullReviews[id] = run

        // Built out here, where `self` is not yet the task's captured
        // variable: a closure that crosses into git's or Claude's work may
        // hold a weak reference to the controller, not to a variable of a
        // task.
        let report: @Sendable (RepositoryClones.Stage) async -> Void = { [weak self] stage in
            await self?.update(id) { $0.begin(stage.step) }
        }
        // Heard on the thread reading Claude's output, many times a
        // minute. Queued on the main queue rather than sent as tasks of
        // their own, so they arrive in the order they happened.
        let saw: @Sendable (ReviewActivity) -> Void = { [weak self] activity in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.update(id) { $0.saw(activity) } }
            }
        }

        fullReviewTasks[id] = Task { [weak self] in
            var tree: URL?
            do {
                let tickets = await self?.tickets(wanted) ?? []
                let read = Set(tickets.map(\.reference))
                self?.update(id) {
                    $0.read(
                        tickets: tickets.map(\.reference.id),
                        unread: wanted.filter { !read.contains($0) }.map(\.id)
                    )
                }
                let discussion = await self?.discussion(of: item) ?? ReviewDiscussion()
                try Task.checkCancellation()
                let prepared = try await RepositoryClones.prepare(
                    repository: item.repository, number: item.number, commit: commit,
                    under: root, token: token, progress: report
                )
                tree = prepared
                try Task.checkCancellation()
                self?.update(id) { $0.begin(.reading) }
                let outcome = try await FullReview.run(
                    on: files, in: prepared, brief: brief, voice: voice,
                    repositoryBrief: repositoryBrief, tickets: tickets,
                    discussion: discussion, onActivity: saw
                )
                try Task.checkCancellation()
                self?.land(outcome, on: item, commit: commit, files: files)
            } catch is CancellationError {
                // Stopped at somebody's word: nothing to say, nothing kept.
                self?.state.fullReviews[id] = nil
            } catch {
                if Task.isCancelled {
                    self?.state.fullReviews[id] = nil
                } else {
                    self?.update(id) { $0.end(.failed(error.localizedDescription)) }
                    Notifier.say(
                        "Full review failed", about: item, saying: error.localizedDescription
                    )
                }
            }
            if let tree {
                await RepositoryClones.release(tree, repository: item.repository, under: root)
            }
            self?.fullReviewTasks[id] = nil
        }
    }

    /// The pull requests lines came with, nil inside where there is none.
    var originPullRequests: [String: LineOrigin.PullRequest?] = [:]

    /// When the editor's trees were last looked through.
    var editorTreesTidied: Date?

    /// Where the app's clones live, for a reader of one.
    public var cloneRoot: URL { RepositoryClones.root(from: state.settings.fullReviewRoot) }

    /// Brings every file of the pull request's commit into the app's
    /// clone, for browsing the whole checkout.
    ///
    /// The full review's own steps -- clone or fetch, check out -- and its
    /// tree taken away again at once: checking out is what fetches the
    /// files, and they stay in the clone after the tree has gone.
    public func loadCheckout(
        of item: PullRequestItem, commit: String,
        progress: @escaping @Sendable (RepositoryClones.Stage) async -> Void
    ) async throws {
        let root = cloneRoot
        let tree = try await RepositoryClones.prepare(
            repository: item.repository, number: item.number, commit: commit,
            under: root, token: token,
            // A tree of its own: the review's is cleared by every prepare,
            // and one may be reading it right now.
            into: RepositoryClones.folder(for: item.repository, under: root)
                .appendingPathComponent("load-\(item.number)"),
            progress: progress
        )
        await RepositoryClones.release(tree, repository: item.repository, under: root)
    }

    /// The tickets a full review checks the change against: the ones
    /// already looked up for the panel beside the diff, and the rest asked
    /// for now. One that cannot be had is left out rather than holding up
    /// the review; the run says which.
    private func tickets(_ references: [ItemReference]) async -> [LinkedSummary] {
        func known() -> [LinkedSummary] {
            references.compactMap {
                if case .loaded(let summary) = state.linkedSummaries[$0.id] { summary } else { nil }
            }
        }
        let missing = references.filter {
            if case .loaded = state.linkedSummaries[$0.id] { false } else { true }
        }
        if let service, !missing.isEmpty,
            let fetched = try? await service.linkedItems(missing) {
            for (reference, summary) in fetched.summaries {
                state.linkedSummaries[reference.id] = summary
            }
        }
        return known()
    }

    /// What has been said about the pull request so far, sent and unsent.
    ///
    /// Asked for afresh: a second reading is started because something was
    /// answered or pushed, and what was fetched with the diff may be from
    /// before that. Where GitHub does not answer, what is already here has
    /// to do -- a review that knows less is still worth having.
    private func discussion(of item: PullRequestItem) async -> ReviewDiscussion {
        if let service {
            if let fresh = try? await service.reviewThreads(pullRequestID: item.id) {
                state.reviewThreads[item.id] = fresh.threads
            }
            if let fresh = try? await service.pullRequestDetail(id: item.id) {
                state.pullRequestDetails[item.id] = .loaded(fresh)
                applyOwnApprovals()
            }
        }
        var said = ReviewDiscussion(
            threads: state.reviewThreads[item.id] ?? [], draft: state.reviewDrafts[item.id]
        )
        if case .loaded(let detail) = state.pullRequestDetails[item.id] {
            said.description = detail.body
            said.summaries = detail.summaries
            said.comments = detail.comments
        }
        return said
    }

    /// Changes a run that is still going. A late word from git or Claude
    /// about one that has been stopped must not bring it back to life.
    private func update(_ pullRequestID: String, _ change: (inout FullReviewRun) -> Void) {
        guard var run = state.fullReviews[pullRequestID], run.isRunning else { return }
        change(&run)
        state.fullReviews[pullRequestID] = run
    }

    /// Reads the reviewer's own latest reviews and has Claude Code write
    /// down how they review, into the full review's settings.
    ///
    /// Only at somebody's press: what is sent is their review text from
    /// every repository, private ones included, whole.
    public func learnVoice() {
        guard !state.voiceAnalysis.isRunning else { return }
        guard let service, let login = state.viewer?.login else {
            state.voiceAnalysis = .failed("Sign in first: the reviews are read with your account.")
            return
        }
        state.voiceAnalysis = .fetching(0)
        let counted: @Sendable (Int) async -> Void = { [weak self] found in
            await MainActor.run { [weak self] in
                guard self?.state.voiceAnalysis.isRunning == true else { return }
                self?.state.voiceAnalysis = .fetching(found)
            }
        }

        Task { [weak self] in
            do {
                let reviews = try await service.writtenReviews(
                    by: login, wanted: VoiceProfile.wanted, progress: counted
                )
                self?.state.voiceAnalysis = .reading
                let (profile, used, cost) = try await VoiceProfile.run(on: reviews)
                guard let self else { return }
                state.settings.fullReviewVoice = profile
                state.settings.fullReviewVoiceLearned = Date()
                state.settings.fullReviewVoiceReviews = used
                state.voiceAnalysis = .done(cost: cost)
            } catch {
                self?.state.voiceAnalysis = .failed(error.localizedDescription)
            }
        }
    }

    public func cancelFullReview(of pullRequestID: String) {
        fullReviewTasks[pullRequestID]?.cancel()
    }

    /// What a full review found, put into the draft as suggestions.
    ///
    /// The summary joins whatever the review already says about the whole
    /// rather than replacing it: somebody may have written a sentence of
    /// their own before pressing the button, and that is theirs.
    ///
    /// It read one commit, and by the time it is done the review may stand
    /// on another. Whichever side is not on screen is the one that moves.
    private func land(
        _ outcome: FullReview.Outcome, on item: PullRequestItem, commit: String,
        files: [ChangedFile]
    ) {
        var found = ReviewDraft(pullRequestID: item.id, commit: commit)
        for remark in outcome.remarks {
            found.add(
                DraftComment(
                    path: remark.path, line: remark.line, side: .new,
                    body: remark.badged, suggested: true,
                    code: code(at: remark.line...remark.line, of: remark.path, side: .new, in: files)
                )
            )
        }
        if let opened = state.openedDiff(for: item.id), let reading = opened.commit,
            reading != commit {
            found = found.carried(to: reading, files: opened.files)
        } else {
            carryDraft(for: item.id, to: commit, files: files)
        }
        if !found.comments.isEmpty {
            var draft = state.reviewDrafts[item.id] ?? found
            if state.reviewDrafts[item.id] != nil { draft.comments += found.comments }
            keep(draft)
        }
        if outcome.summary != nil || !outcome.notes.isEmpty {
            change(item) { draft in
                if let summary = outcome.summary { draft.propose(summary: summary) }
                draft.notes += outcome.notes.map {
                    DraftNote(
                        body: FullReview.written($0, repository: item.repository, commit: commit),
                        suggested: true
                    )
                }
            }
        }
        update(item.id) {
            $0.end(
                .done(
                    remarks: outcome.remarks.count, notes: outcome.notes.count,
                    cost: outcome.cost, commit: commit
                )
            )
        }
        let count = outcome.remarks.count + outcome.notes.count
        Notifier.say(
            "Full review done", about: item,
            saying: count == 0
                ? "Nothing worth remarking on."
                : "\(count) finding\(count == 1 ? "" : "s") waiting in your review."
        )
    }

    /// Answers a conversation somebody else began. Kept with the rest of
    /// the draft rather than sent, which is what makes a review one
    /// thing rather than a trickle of notifications.
    public func addReply(
        to thread: ReviewThread, of item: PullRequestItem, body: String
    ) {
        let written = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else { return }

        var draft = draft(for: item)
        draft.add(
            DraftComment(
                path: thread.path,
                // Where the thread hangs, so the reply is drawn with it.
                // A thread GitHub no longer places has no line of its
                // own; nought is a place in no file, which is as honest
                // as it gets and never reaches GitHub -- a reply names
                // its thread and nothing else.
                line: thread.anchorLine ?? 0,
                side: thread.side,
                replyTo: thread.id,
                body: written
            )
        )
        keep(draft)
    }

    /// Settles a conversation, or unsettles it.
    ///
    /// Sent at once rather than kept with the draft: it is not a remark,
    /// nobody is notified, and the same click undoes it. What it does
    /// need is for the diff to agree straight away, so the thread is
    /// marked here and GitHub is told afterwards.
    public func setResolved(_ resolved: Bool, thread: ReviewThread, in pullRequestID: String) {
        guard let service else { return }
        apply(resolved, to: thread.id, in: pullRequestID)

        accountTask { [weak self] in
            do {
                try await service.setResolved(resolved, thread: thread.id)
            } catch {
                guard let self, !Task.isCancelled else { return }
                // Put it back. A thread that looks settled and is not is
                // a question somebody has stopped seeing.
                apply(!resolved, to: thread.id, in: pullRequestID)
                Log.api.error(
                    "resolve failed: \(error.localizedDescription, privacy: .public)"
                )
            }
        }
    }

    private func apply(_ resolved: Bool, to threadID: String, in pullRequestID: String) {
        guard var threads = state.reviewThreads[pullRequestID] else { return }
        guard let index = threads.firstIndex(where: { $0.id == threadID }) else { return }
        threads[index] = threads[index].settled(resolved)
        state.reviewThreads[pullRequestID] = threads
    }

    /// Strikes the conversation remark from the draft, the moment it is
    /// GitHub's, so nothing can send it twice.
    private func clearConversationNote(for pullRequestID: String) {
        guard var draft = state.reviewDrafts[pullRequestID] else { return }
        draft.conversation = ""
        if draft.isEmpty {
            discardDraft(for: pullRequestID)
        } else {
            keep(draft)
        }
    }

    /// Throws the whole thing away, on purpose and at somebody's word.
    public func discardDraft(for pullRequestID: String) {
        state.reviewDrafts[pullRequestID] = nil
        draftStore.remove(pullRequestID: pullRequestID)
    }

    /// On screen and on disk in one place, so the two cannot disagree.
    private func keep(_ draft: ReviewDraft) {
        state.reviewDrafts[draft.pullRequestID] = draft.isEmpty ? nil : draft
        draftStore.save(draft)
    }

    // MARK: - Merging

    /// Reads the pull request again, and puts the question up if nothing
    /// is in the way.
    ///
    /// The check comes before the question, as with approving: confirming
    /// something that then turns out not to have happened is worse than a
    /// moment's wait. It asks for more than the approval does because
    /// more can have changed -- somebody may have merged it, closed it,
    /// pushed to it, or broken it against its base since the last
    /// refresh, and the repository's own rule about how it may be merged
    /// is a setting rather than a fact.
    public func askToMerge(_ item: PullRequestItem) async {
        guard let service else {
            state.merging = .failed(
                pullRequestID: item.id,
                message: GitHubError.noToken.localizedDescription
            )
            return
        }
        if let blocker = MergeQuery.blocker(for: item) {
            state.merging = .failed(pullRequestID: item.id, message: blocker)
            return
        }

        state.merging = .checking(pullRequestID: item.id)
        do {
            let readiness = try await service.mergeReadiness(of: item.id)
            guard !Task.isCancelled else { return }
            if let refusal = MergeQuery.refusal(
                comparing: readiness, against: item.headCommit
            ) {
                state.merging = .failed(pullRequestID: item.id, message: refusal)
                return
            }
            state.merging = .confirming(
                pullRequestID: item.id,
                methods: readiness.methods,
                // The commit that was read is the commit that is merged.
                commit: readiness.commit
            )
        } catch {
            guard !Task.isCancelled else { return }
            state.merging = .failed(pullRequestID: item.id, message: error.localizedDescription)
        }
    }

    /// Puts the question away without merging anything.
    public func cancelMerge() {
        if case .confirming = state.merging { state.merging = .idle }
    }

    /// Merges it, the way that was chosen, at the commit that was read.
    @discardableResult
    /// The commit is passed in rather than read back out of the state,
    /// and that is the whole repair: closing a dialog sets this state to
    /// `idle` synchronously, while the chosen button's work is a `Task`
    /// that begins a turn later. Reading `.confirming` here therefore
    /// never found it -- the guard sent every press away, quietly and
    /// without merging anything, which looked from the outside exactly
    /// like a button that did nothing.
    ///
    /// Nothing is lost by dropping that guard. The commit still comes
    /// from the question that was on screen, and GitHub is told to
    /// refuse anything else: `expectedHeadOid` is the real guarantee
    /// here, not a check this app makes against its own state.
    public func merge(
        _ item: PullRequestItem, using method: MergeQuery.Method, at commit: String
    ) async -> Bool {
        guard let service else {
            state.merging = .failed(
                pullRequestID: item.id,
                message: GitHubError.noToken.localizedDescription
            )
            return false
        }

        state.merging = .sending(pullRequestID: item.id)
        do {
            try await service.merge(
                pullRequestID: item.id, method: method, expectedHead: commit
            )
            state.merging = .idle
            // What the lists say about it is now wrong in a way nobody
            // should have to wait out: it is merged, and the row that
            // says "waiting on you" is about work that is finished.
            await refresh()
            return true
        } catch {
            state.merging = .failed(pullRequestID: item.id, message: error.localizedDescription)
            return false
        }
    }

    // MARK: - The pull request's own switches

    /// Does something to a pull request, and reads it again afterwards.
    ///
    /// Bound to the commit the row shows. Where somebody has pushed since,
    /// GitHub refuses, and says why.
    public func perform(_ action: PullRequestAction, on item: PullRequestItem) {
        work(on: item.id, saying: action.progress) { service in
            try await service.perform(action, on: item.id, head: item.headCommit)
        } then: { controller in
            await controller.readDetailAgain(for: item.id)
        }
    }

    /// Runs the failed checks of a pull request again.
    public func rerunFailedChecks(of item: PullRequestItem) {
        guard case .loaded(let detail) = state.pullRequestDetails[item.id] else { return }
        let runs = CheckQuery.failedRuns(of: detail.checks, in: item.repository)
        guard !runs.isEmpty else { return }
        work(on: item.id, saying: "Starting the failed checks again\u{2026}") { service in
            for run in runs {
                try await service.rerunFailedJobs(inRepository: item.repository, run: run)
            }
        } then: { controller in
            await controller.readDetailAgain(for: item.id)
        }
    }

    // MARK: - Issues, from their pane

    public func close(_ item: IssueItem, as reason: ConversationQuery.Closing) {
        work(on: item.id, saying: "Closing\u{2026}") { service in
            try await service.close(issue: item.id, as: reason)
        } then: { controller in
            await controller.readIssueAgain(item.id)
        }
    }

    public func reopen(_ item: IssueItem) {
        work(on: item.id, saying: "Reopening\u{2026}") { service in
            try await service.reopen(issue: item.id)
        } then: { controller in
            await controller.readIssueAgain(item.id)
        }
    }

    private func readIssueAgain(_ id: String) async {
        let scopes = state.viewer?.scopes
        guard let service, state.issueDetails[id] != nil,
            let detail = try? await service.issueDetail(
                id: id,
                projects: scopes?.has(LinkedItemQuery.projectScope) ?? false,
                columns: scopes?.has(LinkedItemQuery.columnScope) ?? false
            ), !Task.isCancelled
        else { return }
        state.issueDetails[id] = .loaded(detail)
    }

    public func loadAssignees(for repository: String, matching query: String = "") {
        let listing = ReviewerListing(repository: repository, query: query)
        guard state.repositoryAssignees[listing] == nil, let service else { return }
        state.repositoryAssignees[listing] = .loading
        accountTask { [weak self] in
            do {
                let people = try await service.assigneeCandidates(listing)
                guard let self, !Task.isCancelled else { return }
                state.repositoryAssignees[listing] = .loaded(people)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.repositoryAssignees[listing] = .failed(error.localizedDescription)
            }
        }
    }

    /// Gives an issue to somebody, or takes it from them.
    ///
    /// Shown at once and put back if GitHub refuses, the labels' bargain:
    /// the way back is the same click.
    public func setAssigned(_ assigned: Bool, _ person: ReviewerCandidate, on issueID: String) {
        guard let service, case .loaded(let detail) = state.issueDetails[issueID] else { return }
        let others = detail.assignees.filter {
            $0.caseInsensitiveCompare(person.login) != .orderedSame
        }
        state.issueDetails[issueID] = .loaded(
            detail.withAssignees(assigned ? others + [person.login] : others)
        )
        state.itemWork[issueID] = nil
        accountTask { [weak self] in
            do {
                try await service.setAssigned(assigned, user: person.id, on: issueID)
            } catch {
                guard let self, !Task.isCancelled else { return }
                if case .loaded(let now) = state.issueDetails[issueID] {
                    state.issueDetails[issueID] = .loaded(now.withAssignees(detail.assignees))
                }
                state.itemWork[issueID] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Saying something at once

    /// Writes a comment on an issue or a pull request, outside any review.
    ///
    /// The words stay in the box until GitHub has them, so a failure costs
    /// a second press and not a second writing.
    public func reply(on subjectID: String) {
        let written = (state.unsentReplies[subjectID] ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let key = Self.replyKey(subjectID)
        guard !written.isEmpty, state.itemWork[key]?.isWorking != true else { return }
        guard let service else {
            state.itemWork[key] = .failed(GitHubError.noToken.localizedDescription)
            return
        }
        state.itemWork[key] = .working("Sending\u{2026}")
        accountTask { [weak self] in
            do {
                let comment = try await service.comment(on: subjectID, body: written)
                guard let self, !Task.isCancelled else { return }
                state.unsentReplies[subjectID] = nil
                state.itemWork[key] = nil
                if let comment { state.append(comment, to: subjectID) }
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.itemWork[key] = .failed(error.localizedDescription)
            }
        }
    }

    /// Where the sending of a reply is followed. Apart from the subject's
    /// own work: a comment can go out while a branch is being updated.
    public static func replyKey(_ subjectID: String) -> String { "reply.\(subjectID)" }

    /// Rewrites one of one's own comments.
    public func change(_ comment: IssueComment, to body: String) {
        let written = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let kind = comment.editing, !written.isEmpty, written != comment.body,
            state.itemWork[comment.id]?.isWorking != true
        else { return }
        guard let service else {
            state.itemWork[comment.id] = .failed(GitHubError.noToken.localizedDescription)
            return
        }
        state.itemWork[comment.id] = .working("Saving\u{2026}")
        accountTask { [weak self] in
            do {
                try await service.change(comment: comment.id, kind, to: written)
                guard let self, !Task.isCancelled else { return }
                state.itemWork[comment.id] = nil
                state.rewrite(comment.id, to: written)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.itemWork[comment.id] = .failed(error.localizedDescription)
            }
        }
    }

    /// Asks GitHub to do something, says so while it does, and reads again
    /// what it changed.
    private func work(
        on id: String, saying what: String,
        _ request: @escaping @Sendable (GitHubService) async throws -> Void,
        then follow: @escaping @MainActor (RefreshController) async -> Void
    ) {
        guard state.itemWork[id]?.isWorking != true else { return }
        guard let service else {
            state.itemWork[id] = .failed(GitHubError.noToken.localizedDescription)
            return
        }
        state.itemWork[id] = .working(what)
        accountTask { [weak self] in
            do {
                try await request(service)
                // GitHub takes the request at once and does the work after:
                // a merge commit is made, a run is put in its queue. Read
                // straight away, everything would still look as it was.
                try? await Task.sleep(for: .seconds(2))
                guard let self, !Task.isCancelled else { return }
                await refresh()
                await follow(self)
                state.itemWork[id] = nil
            } catch {
                guard let self, !Task.isCancelled else { return }
                Log.api.error("action failed: \(error.localizedDescription, privacy: .public)")
                state.itemWork[id] = .failed(error.localizedDescription)
            }
        }
    }

    /// Reads a pull request's detail without taking the old one away first,
    /// so the pane changes where something changed and stays where it is.
    func readDetailAgain(for id: String) async {
        loadMergeRequirements(for: id)
        guard let service, let detail = try? await service.pullRequestDetail(id: id),
            !Task.isCancelled, state.pullRequest(withID: id) != nil
        else { return }
        state.pullRequestDetails[id] = .loaded(detail)
        applyOwnApprovals()
    }

    /// Asks a failed check what was wrong, unless it has said already.
    public func loadProblems(of check: CheckRun) {
        guard let id = check.runID, let service else { return }
        switch state.checkProblems[check.id] {
        case .loading, .loaded: return
        case .failed, nil: break
        }
        state.checkProblems[check.id] = .loading
        accountTask { [weak self] in
            do {
                let answer = try await service.problems(ofCheck: id)
                guard let self, !Task.isCancelled else { return }
                state.checkProblems[check.id] = .loaded(answer.problems, summary: answer.summary)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.checkProblems[check.id] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Approving

    /// Looks at the head commit, and puts the question up if it still
    /// matches the diff that was read.
    ///
    /// The check comes before the question rather than after: confirming
    /// something that then turns out not to have happened is worse than a
    /// moment's wait.
    public func askToApprove(
        _ item: PullRequestItem, event: ApprovalQuery.Event = .approve
    ) async {
        askedEvent = event
        guard let service else {
            state.approval = .failed(
                pullRequestID: item.id,
                message: GitHubError.noToken.localizedDescription
            )
            return
        }

        state.approval = .checking(pullRequestID: item.id)
        do {
            let head = try await service.head(of: item.id)
            if let refusal = ApprovalQuery.refusal(
                comparing: head, against: commitBeingRead(of: item)
            ) {
                state.approval = .failed(
                    pullRequestID: item.id,
                    message: refusal.localizedDescription
                )
                return
            }
            state.approval = .confirming(pullRequestID: item.id)
        } catch {
            state.approval = .failed(pullRequestID: item.id, message: error.localizedDescription)
        }
    }

    /// Puts the question away without writing anything.
    public func cancelApproval() {
        if case .confirming = state.approval { state.approval = .idle }
    }

    /// Sends the approval, bound to the commit whose diff was on screen.
    ///
    /// Returns whether GitHub took it, so the caller can put the diff away
    /// only when something actually happened.
    @discardableResult
    public func approve(_ item: PullRequestItem) async -> Bool {
        guard let service, let commit = commitBeingRead(of: item) else {
            state.approval = .failed(
                pullRequestID: item.id,
                message: "This pull request has not been read since the app learned to approve. Refresh and try again."
            )
            return false
        }

        let draft = state.reviewDrafts[item.id]
        let remarks = draft?.comments ?? []
        // The remarks were written against a particular diff. If the
        // branch has moved since, those line numbers point at other code
        // -- and attaching somebody's words to code they never read is
        // the one way this can go wrong that nobody could undo.
        if let written = draft?.commit, written != commit {
            state.approval = .failed(
                pullRequestID: item.id,
                message: "Somebody pushed since these remarks were written. Open the diff again: remarks whose lines are still there move with them."
            )
            return false
        }
        if let lost = draft?.adrift.count, lost > 0 {
            state.approval = .failed(
                pullRequestID: item.id,
                message: lost == 1
                    ? "One remark lost its lines to a push. Decide what becomes of it on the conversation page."
                    : "\(lost) remarks lost their lines to a push. Decide what becomes of them on the conversation page."
            )
            return false
        }

        let event = askedEvent
        state.approval = .sending(pullRequestID: item.id)
        do {
            // Before the review, not after it. Whichever goes second can
            // fail with the first already sent, and a second press would
            // then send that first thing again -- a duplicate review, or
            // a duplicate comment. Put the comment first and that press
            // is safe: nothing has gone yet when it fails. Once it has
            // gone it is struck from the draft, so a review that fails
            // after it can be tried again without saying it twice.
            if let note = draft?.writtenConversation {
                try await service.comment(on: item.id, body: note)
                clearConversationNote(for: item.id)
            }
            // The same bargain, one at a time: each is struck the moment
            // it is GitHub's, so a failure part way leaves only the ones
            // that have not gone, and a second press sends none twice.
            for note in draft?.writtenNotes ?? [] {
                try await service.comment(on: item.id, body: note.body)
                removeNote(note.id, in: item.id)
            }
            // A verdict is worth sending with no words behind it;
            // "Comment" with no words is the empty envelope GitHub
            // refuses. So where the only thing written was a remark for
            // the conversation -- which has just gone -- there is no
            // review left to send and the press is already done.
            if event == .comment, remarks.isEmpty, draft?.writtenBody == nil {
                state.approval = .idle
                discardDraft(for: item.id)
                accountTask { [weak self] in await self?.refreshApproved(item) }
                return true
            }
            if draft?.needsPendingReview == true {
                try await service.submitReview(
                    pullRequestID: item.id,
                    commit: commit,
                    event: event,
                    openings: draft?.openings ?? [],
                    replies: draft?.replies ?? [],
                    body: draft?.writtenBody
                )
            } else {
                try await service.submitReview(
                    pullRequestID: item.id,
                    commit: commit,
                    event: event,
                    remarks: remarks,
                    body: draft?.writtenBody
                )
            }
            state.approval = .idle
            // Sent is sent: an unsent review is worth keeping, and this
            // one is GitHub's now.
            discardDraft(for: item.id)
            guard event == .approve else {
                accountTask { [weak self] in await self?.refreshApproved(item) }
                return true
            }
            // Counted straight away, in the row and in the pane beside it.
            // Not the pull request's own decision: two approvals may be
            // required, and GitHub is the only one who knows.
            countApproval(of: item)
            // Not awaited. The diff closes on this returning, and the
            // refresh that replaces the guess with GitHub's own account
            // takes seconds -- holding a window open over a review that is
            // finished, to wait for a confirmation of something already
            // confirmed. The row and the pane already show the approval.
            accountTask { [weak self] in await self?.refreshApproved(item) }
            return true
        } catch {
            Log.api.error("approve failed: \(error.localizedDescription, privacy: .public)")
            state.approval = .failed(pullRequestID: item.id, message: error.localizedDescription)
            return false
        }
    }

    private func countApproval(of item: PullRequestItem) {
        approvedByViewer[item.id] = .now
        applyOwnApprovals()
    }

    /// Re-applies what this person has approved but GitHub has not admitted
    /// to yet.
    ///
    /// A refresh replaces the rows wholesale, and the rows come from a
    /// search -- the most lagged index GitHub has, routinely a minute or
    /// more behind a write. Without this the approval appears, the refresh
    /// lands, and it vanishes again until the index catches up, which is
    /// exactly what the optimistic count was there to prevent.
    private func applyOwnApprovals() {
        guard !approvedByViewer.isEmpty else { return }
        forgetSettledApprovals()

        for (listID, items) in state.listPullRequests {
            for (index, row) in items.enumerated() where approvedByViewer[row.id] != nil {
                guard row.viewerReview?.state != .approved else { continue }
                state.listPullRequests[listID]?[index] = row.countingViewerApproval()
                approvalsApplied.insert(row.id)
            }
        }
        for (index, row) in state.visiting.enumerated() where approvedByViewer[row.id] != nil {
            guard row.viewerReview?.state != .approved else { continue }
            state.visiting[index] = row.countingViewerApproval()
            approvalsApplied.insert(row.id)
        }

        // The pane lists the reviewers, and it is open behind the diff that
        // was approved from.
        guard let viewer = state.viewer else { return }
        for id in approvedByViewer.keys {
            guard case .loaded(let detail) = state.pullRequestDetails[id] else { continue }
            guard !detail.reviewers.contains(where: {
                !$0.isTeam && $0.state == .approved
                    && $0.name.caseInsensitiveCompare(viewer.login) == .orderedSame
            }) else { continue }
            state.pullRequestDetails[id] = .loaded(
                detail.countingApproval(by: viewer.login, avatarURL: viewer.avatarURL)
            )
        }
    }

    /// Drops what GitHub has caught up on, and what has waited long enough
    /// that carrying it further would be asserting rather than covering.
    private func forgetSettledApprovals() {
        for (id, approvedAt) in approvedByViewer {
            // Not a row this put the approval into itself.
            let settled = !approvalsApplied.contains(id)
                && state.pullRequest(withID: id)?.viewerReview?.state == .approved
            if settled || Date.now.timeIntervalSince(approvedAt) > Self.approvalGrace {
                approvedByViewer[id] = nil
            }
        }
    }

    /// How long an approval of ours outlives GitHub's silence about it.
    static let approvalGrace: TimeInterval = 600

    /// Fetches the list and this one pull request again, so GitHub's own
    /// account replaces the guess as soon as it has one.
    ///
    /// The list first: it decides whether the pull request is still there at
    /// all, and a detail reloaded before that would be thrown away by the
    /// pruning that follows it. Whatever the refresh brings back, the
    /// approval is put back on top of it until GitHub reports it too.
    private func refreshApproved(_ item: PullRequestItem) async {
        await refresh()
        guard state.pullRequest(withID: item.id) != nil else { return }
        state.pullRequestDetails[item.id] = nil
        loadDetailIfNeeded(for: item.id)
    }

    // MARK: - Issues

    /// Opens the detail pane for an issue, fetching its body the first time.
    public func inspect(_ item: IssueItem) {
        state.inspectedIssueID = item.id
        loadIssueDetailIfNeeded(for: item.id)
    }

    /// Refetches a cached issue detail, for the pane's reload button.
    public func reloadIssueDetail(for id: String) {
        state.issueDetails[id] = nil
        loadIssueDetailIfNeeded(for: id)
    }

    /// Fetches an issue's body and the end of its thread unless they are
    /// already there.
    ///
    /// Public for the same reason as the pull request detail: the list is
    /// bound straight to the selection, so the arrow keys open an issue
    /// without anything having asked for its text.
    public func loadIssueDetailIfNeeded(for id: String) {
        guard state.issueDetails[id] == nil else { return }
        guard let service else {
            state.issueDetails[id] = .failed(GitHubError.noToken.localizedDescription)
            return
        }

        state.issueDetails[id] = .loading
        // Read before the task, where self is still here: a board is
        // behind a scope of its own and its columns behind a second, and
        // asking for either without it has GitHub refuse the whole query.
        let scopes = state.viewer?.scopes
        let projects = scopes?.has(LinkedItemQuery.projectScope) ?? false
        let columns = scopes?.has(LinkedItemQuery.columnScope) ?? false

        accountTask { [weak self] in
            do {
                let detail = try await service.issueDetail(
                    id: id, projects: projects, columns: columns
                )
                guard let self, !Task.isCancelled else { return }
                state.issueDetails[id] = .loaded(detail)
            } catch let error as GitHubError {
                guard let self, !Task.isCancelled else { return }
                Log.api.error("issue detail failed: \(error.localizedDescription, privacy: .public)")
                state.issueDetails[id] = .failed(error.localizedDescription)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.issueDetails[id] = .failed(error.localizedDescription)
            }
        }
    }

    // MARK: - Notifications

    /// Opens or closes a message inline in the popover.
    ///
    /// The popover has nowhere else to put it, so it expands the row; the
    /// window has a pane and uses `inspect` instead. The two are kept apart
    /// on purpose -- reading one in the popover should not rearrange a
    /// window behind it.
    public func togglePreview(for item: NotificationItem) {
        guard state.expandedNotificationID != item.id else {
            state.expandedNotificationID = nil
            return
        }
        state.expandedNotificationID = item.id
        loadPreviewIfNeeded(for: item)
    }

    /// Shows a notification in the window's detail pane.
    public func inspect(_ item: NotificationItem) {
        state.inspectedNotificationID = item.id
        loadPreviewIfNeeded(for: item)
        loadThreadIfNeeded(for: item)
    }

    /// Fetches the conversation behind a notification unless it is already
    /// there.
    ///
    /// Only for the window's pane: the popover expands a row to a few lines
    /// and the single comment it already has is enough for that.
    public func loadThreadIfNeeded(for item: NotificationItem) {
        guard state.notificationThreads[item.id] == nil else { return }
        guard let url = item.subjectAPIURL, ThreadQuery.subject(from: url) != nil else {
            // A commit or a release has no conversation to read; the pane
            // falls back to the message the notification carries.
            state.notificationThreads[item.id] = .failed("No conversation to show")
            return
        }
        guard let service else {
            state.notificationThreads[item.id] = .failed(GitHubError.noToken.localizedDescription)
            return
        }

        state.notificationThreads[item.id] = .loading
        accountTask { [weak self] in
            do {
                let thread = try await service.thread(at: url)
                guard let self, !Task.isCancelled else { return }
                state.notificationThreads[item.id] = .loaded(thread)
            } catch let error as GitHubError {
                guard let self, !Task.isCancelled else { return }
                Log.api.error("thread failed: \(error.localizedDescription, privacy: .public)")
                state.notificationThreads[item.id] = .failed(error.localizedDescription)
            } catch {
                guard let self, !Task.isCancelled else { return }
                state.notificationThreads[item.id] = .failed(error.localizedDescription)
            }
        }
    }

    /// Refetches a conversation, for the pane's reload button.
    public func reloadThread(for item: NotificationItem) {
        state.notificationThreads[item.id] = nil
        loadThreadIfNeeded(for: item)
    }

    /// Fetches a notification's message unless it is already there.
    ///
    /// Public for the same reason as the pull request detail: the list is
    /// bound straight to the selection, so the arrow keys open a
    /// notification without anything having asked for its body.
    public func loadPreviewIfNeeded(for item: NotificationItem) {
        // Already fetched, or being fetched: nothing more to do.
        guard state.previews[item.id] == nil else { return }
        guard item.latestCommentAPIURL != nil else {
            // Nothing to fetch, so nothing to wait for: a review request or
            // a state change has no comment, and a spinner in its place
            // would never resolve.
            state.previews[item.id] = .loaded(.none)
            return
        }
        state.previews[item.id] = .loading
        accountTask { [weak self] in await self?.fetchPreview(for: item) }
    }

    /// Reads the comments behind the notifications just loaded.
    ///
    /// The list names the sender, and the notifications API does not: the
    /// only place a person's name appears is the comment itself. Fetching
    /// them up front is what lets every row say who wrote it rather than
    /// only the row that happens to be open.
    ///
    /// Once per thread, not once per refresh -- the cache is keyed by
    /// thread id, so a steady inbox costs nothing. Capped and sequential,
    /// because an inbox left alone for a week should not turn one refresh
    /// into a burst of requests.
    private func prefetchPreviews() {
        var fetchable: [NotificationItem] = []
        for item in state.notifications where state.previews[item.id] == nil {
            guard item.latestCommentAPIURL != nil else {
                state.previews[item.id] = .loaded(.none)
                continue
            }
            guard fetchable.count < Self.previewPrefetchLimit else { continue }
            // Claimed before the fetching starts, so a row opened meanwhile
            // does not ask for the same comment a second time.
            state.previews[item.id] = .loading
            fetchable.append(item)
        }

        guard !fetchable.isEmpty else { return }
        accountTask { [weak self] in
            for item in fetchable {
                guard !Task.isCancelled else { return }
                await self?.fetchPreview(for: item)
            }
        }
    }

    static let previewPrefetchLimit = 25

    private func fetchPreview(for item: NotificationItem) async {
        guard let url = item.latestCommentAPIURL else {
            // Review requests and state changes have no comment to show,
            // and no sender either.
            state.previews[item.id] = .loaded(.none)
            return
        }
        guard let service else {
            state.previews[item.id] = .failed(GitHubError.noToken.localizedDescription)
            return
        }

        do {
            state.previews[item.id] = .loaded(try await service.comment(at: url))
        } catch let error as GitHubError {
            state.previews[item.id] = .failed(error.localizedDescription)
        } catch {
            state.previews[item.id] = .failed(error.localizedDescription)
        }
    }

    /// Marks a thread read on GitHub and removes it locally.
    ///
    /// This is a write that also empties the thread from the GitHub web inbox,
    /// so it runs only from an explicit button press.
    public func markRead(_ item: NotificationItem) async {
        await putAway(item, saying: "mark as read") { try await $0.markRead(threadID: item.id) }
    }

    /// Files a thread away: gone from GitHub's inbox as well, until
    /// something new happens in it.
    public func markDone(_ item: NotificationItem) async {
        await putAway(item, saying: "mark as done") { try await $0.markDone(threadID: item.id) }
    }

    /// Stops hearing about a thread, and files it away.
    public func unsubscribe(_ item: NotificationItem) async {
        await putAway(item, saying: "unsubscribe") {
            try await $0.unsubscribe(threadID: item.id)
            try await $0.markDone(threadID: item.id)
        }
    }

    private func putAway(
        _ item: NotificationItem, saying what: String,
        _ request: @Sendable (GitHubService) async throws -> Void
    ) async {
        guard let service else { return }
        do {
            try await request(service)
            state.notifications.removeAll { $0.id == item.id }
            state.previews[item.id] = nil
            state.notificationThreads[item.id] = nil
            // Read where it was open, whichever of the two that was.
            if state.expandedNotificationID == item.id {
                state.expandedNotificationID = nil
            }
            if state.inspectedNotificationID == item.id {
                state.inspectedNotificationID = nil
            }
        } catch let error as GitHubError {
            state.loadState = .failed("Could not \(what): \(error.localizedDescription)")
        } catch {
            state.loadState = .failed("Could not \(what): \(error.localizedDescription)")
        }
    }

    /// Marks every currently visible notification read, one request each.
    public func markAllVisibleRead() async {
        for item in state.visibleNotifications {
            await markRead(item)
        }
    }
}
