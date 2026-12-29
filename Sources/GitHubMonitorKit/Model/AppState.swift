import Foundation
import CoreGraphics
import Observation

/// A view the window can be opened on, for the menu bar's entry points and
/// the development hooks.
///
/// A list is named rather than enumerated now that lists are made by the
/// user: anything that is not one of the fixed views is taken as a list's id
/// or title.
public enum MainWindowTab: Hashable, Sendable {
    case list(String)
    case mentions
    case dashboard
    case trends
    case myTrends
    case settings

    public init(name: String) {
        switch name {
        case "mentions": self = .mentions
        case "dashboard": self = .dashboard
        case "trends": self = .trends
        case "myTrends": self = .myTrends
        case "settings": self = .settings
        default: self = .list(name)
        }
    }
}

public enum SettingsTab: String, Hashable, CaseIterable, Sendable {
    case account
    case lists
    case filters
    case general
    case fullReview
    case requests
}

/// A pull request's diff, open over the window.
///
/// In the app's state rather than the pane's, because the overlay is put up
/// by the window itself: the pane is 400 points wide and an overlay inside
/// it could never be anything else.
public struct OpenedDiff: Equatable, Sendable {
    public let pullRequestID: String
    /// The file to put at the top when the overlay opens.
    ///
    /// Set once, here, and not touched again: the overlay keeps its own
    /// place while it is up. Writing every scroll back into the app's state
    /// rebuilt the overlay on each frame and handed its scroll view a
    /// position, which SwiftUI took for an instruction -- so the file being
    /// read was pulled back to the top and the diff could barely be
    /// scrolled within a file at all.
    public let path: String?
    /// The diff itself, taken when it was opened.
    ///
    /// Carried here rather than read from `changedFiles` as it goes: that
    /// dictionary is rebuilt by every refresh, and a refresh arriving while
    /// someone reads a diff would take the diff away from under them. What
    /// is on screen is one diff at one commit, and it stays that until it
    /// is closed -- the same reason the approval is bound to a commit.
    public let files: [ChangedFile]
    /// Kept here for the same reason: the links in the overlay must still
    /// work for a pull request that has left the lists while it was open.
    public let url: URL
    /// The head commit these files were taken at.
    ///
    /// What is on screen is one diff at one commit. Knowing which one
    /// lets the diff say so when the pull request has moved past it --
    /// without that, the code being read and the list of commits beside
    /// it can disagree with nothing to show which is older.
    public let commit: String?

    public init(
        pullRequestID: String,
        path: String?,
        files: [ChangedFile],
        url: URL,
        commit: String? = nil
    ) {
        self.pullRequestID = pullRequestID
        self.path = path
        self.files = Self.alphabetical(files)
        self.url = url
        self.commit = commit
    }

    /// By path, which is the order the tree beside the diff is in and the
    /// order GitHub shows.
    ///
    /// The lists elsewhere put the largest file first -- in a pane four
    /// inches wide the useful question is where the work is. A diff is not
    /// that: it is read top to bottom, and a reader following the tree down
    /// the side wants the column beside it to move the same way.
    ///
    /// Done here rather than at the one place that builds this today, so a
    /// second way of opening a diff cannot arrive in a different order.
    ///
    /// The query's own order rather than a second rule written here: two
    /// rules for one order are two orders the day one of them changes.
    static func alphabetical(_ files: [ChangedFile]) -> [ChangedFile] {
        ChangedFilesQuery.ordered(files)
    }
}

/// An approval, from the click to whatever GitHub answered.
public enum ApprovalState: Equatable, Sendable {
    case idle
    /// Looking at the head commit, before anything is written.
    case checking(pullRequestID: String)
    /// The check passed and the question is on screen.
    ///
    /// Part of the app's state rather than the overlay's: every step here
    /// rebuilds the overlay, and a question that lived inside it was thrown
    /// away by the very change that was supposed to raise it.
    case confirming(pullRequestID: String)
    /// Waiting for the mutation.
    case sending(pullRequestID: String)
    /// Refused before it was sent, or rejected by GitHub. Either way
    /// nothing was written.
    case failed(pullRequestID: String, message: String)

    public var pullRequestID: String? {
        switch self {
        case .idle: nil
        case .checking(let id), .confirming(let id), .sending(let id): id
        case .failed(let id, _): id
        }
    }

    public var isBusy: Bool {
        switch self {
        case .checking, .sending: true
        case .idle, .confirming, .failed: false
        }
    }

    public func isConfirming(_ pullRequestID: String) -> Bool {
        if case .confirming(let id) = self { return id == pullRequestID }
        return false
    }

    public func message(for pullRequestID: String) -> String? {
        guard case .failed(let id, let message) = self, id == pullRequestID else { return nil }
        return message
    }
}

public enum LoadState: Equatable, Sendable {
    case idle
    /// Refreshing has stopped until GitHub restores the allowance.
    case paused(until: Date?)
    case loading
    case loaded(Date)
    case failed(String)
}

/// Single source of truth shared by the status item, the popover and the
/// main window.
@MainActor
@Observable
public final class AppState {
    public let settings: Settings

    /// What each list brought back, keyed by the list's id.
    ///
    /// Two dictionaries rather than one of a mixed type: a list shows one
    /// kind of thing, and every view that reads these already knows which.
    public var listPullRequests: [String: [PullRequestItem]] = [:]
    /// Pull requests opened by their address, which no list has to hold.
    /// Kept while their review is open, and part of `allPullRequests` for
    /// as long: a review asks its pull request for everything it offers.
    public var visiting: [PullRequestItem] = []
    public var listIssues: [String: [IssueItem]] = [:]
    public var notifications: [NotificationItem] = []
    public var loadState: LoadState = .idle {
        didSet {
            if case .loaded = loadState { hasLoadedOnce = true }
        }
    }

    /// Whether a refresh has ever succeeded since the app started.
    ///
    /// What tells a stale count from a count that never existed. Recorded
    /// here, off `loadState` itself, rather than at each place that marks a
    /// success: there are two of those today and the next one would forget.
    public private(set) var hasLoadedOnce = false
    /// Whether the contents are made up.
    ///
    /// Sample data exists so the whole interface can be worked without a
    /// token, and a control that does nothing is not worked. What would
    /// otherwise go to GitHub is kept locally instead.
    public private(set) var isSample = false
    /// Whether the sample's diff is the large one, for looking at how the
    /// overlay behaves under a review nobody would enjoy.
    public var isBigSample = false
    /// True once a token has been found in the Keychain.
    public var hasToken: Bool = false
    /// Who the token belongs to, once verified.
    public var viewer: Viewer?
    /// Comment bodies, fetched only when a row is opened.
    public var previews: [String: PreviewState] = [:]
    /// Linked issues and pull requests that have been looked up, keyed by
    /// "owner/name#number".
    ///
    /// Kept for the run: a summary is opened to answer a question, and
    /// asking GitHub again every time the same panel is opened would spend
    /// the budget on an answer that has not changed.
    /// Set where the notification walk stopped at its cap, so a short
    /// list says it is short rather than looking complete.
    public var notificationsTruncation: String?
    /// Who may be asked to review, per repository and filter.
    public var repositoryReviewers: [ReviewerListing: ReviewerCatalogueState] = [:]
    /// The review request just made, while there is still a way back.
    public var reviewRequestUndo: ReviewRequestUndo?
    public var linkedSummaries: [String: LinkedSummaryState] = [:]
    /// Numbers read out of descriptions, so a body is parsed once rather
    /// than on every pass a view makes over it.
    let bodyLinks = BodyLinkCache()
    /// Which files of which pull request have been ticked off, by pull
    /// request id and then by path.
    ///
    /// Beside the patches rather than inside them: ticking a file off does
    /// not change its diff, and rebuilding the whole file list for a
    /// checkbox would throw away the scroll position with it.
    public var viewedFiles: [String: [String: FileViewedState]] = [:]
    /// The conversations hanging off each pull request's diff, by its id.
    /// Empty rather than missing once asked for, so a failed request is not
    /// retried on every redraw.
    public var reviewThreads: [String: [ReviewThread]] = [:]

    /// A repository's labels as the picker last read them, by
    /// "owner/name" and by what was typed when it asked.
    ///
    /// Keyed by both because the narrowing is GitHub's: typing "bug" is a
    /// different question with a different answer, and answering it from
    /// the unnarrowed list would mean holding every label of every
    /// repository in a queue just in case.
    public var repositoryLabels: [LabelRequest: LabelCatalogueState] = [:]

    /// A pull request's commits, once somebody has asked for them.
    ///
    /// Kept per pull request and for as long as the window is open: the
    /// section is shut when a pane opens, so this stays empty for every
    /// pull request nobody looked into.
    public var pullRequestCommits: [String: CommitsState] = [:]

    /// Who may be named with an `@`, per repository and per narrowing.
    ///
    /// Kept beside the labels because it is the same kind of thing: a
    /// fact about a repository that a field wants the instant somebody
    /// starts typing, and that does not change between two keystrokes.
    public var repositoryMentions: [MentionRequest: MentionCatalogueState] = [:]

    /// Every request to GitHub and what came back, for the Requests tab
    /// in Settings. Held in memory only: it answers "what is happening
    /// now", and a log that outlived the question would be a file nobody
    /// asked for carrying somebody's repository names.
    public var requests = RequestLog()
    /// The conversation behind a notification, fetched when its pane opens.
    /// A mention lives in a comment, so the pane needs more than the one
    /// message the notification points at.
    public var notificationThreads: [String: IssueDetailState] = [:]
    /// The notification expanded inline in the popover, which has nowhere
    /// else to put a message.
    ///
    /// Separate from the window's, so opening one in the popover does not
    /// open a detail pane in a window behind it -- and closing it there does
    /// not close what is being read here.
    public var expandedNotificationID: String?
    /// The notification the window's detail pane is describing.
    public var inspectedNotificationID: String?
    /// The pull request shown in the detail pane, if it is open.
    public var inspectedPullRequestID: String?
    /// Every pull request row the list has selected.
    ///
    /// Separate from the one the pane is about, which is the question a
    /// pane can answer: it describes one pull request, and a pane cannot
    /// describe five. Selecting several is for doing something to all of
    /// them -- opening each for review in its own tab -- while the pane
    /// keeps showing whichever one it was already about.
    public var markedPullRequestIDs: Set<String> = [] {
        didSet {
            // One row selected is the ordinary case, and the pane follows
            // it. Several, or none, leave the pane where it was: putting
            // it away is the close button's job and the Escape key's, not
            // a side effect of holding Command and clicking a second row.
            if markedPullRequestIDs.count == 1 {
                inspectedPullRequestID = markedPullRequestIDs.first
            }
        }
    }

    /// The selected pull requests, in the order on screen.
    ///
    /// The order is what decides which review window the rest become tabs
    /// of, so it has to be the list's and not a set's accidental one.
    /// Falls back to the raw set where no list is on screen, which is
    /// better than refusing to open anything.
    public var orderedMarkedPullRequestIDs: [String] {
        guard let list = selectedList, list.content == .pullRequests else {
            return Array(markedPullRequestIDs)
        }
        return markedPullRequests(in: list).map(\.id)
    }

    /// The selected pull requests, in the order the list has them.
    ///
    /// The order matters: the reviews open in it, and the first of them
    /// is the window the rest become tabs of. A set has no order, so this
    /// takes the list's.
    public func markedPullRequests(in list: SavedList) -> [PullRequestItem] {
        pullRequests(in: list).filter { markedPullRequestIDs.contains($0.id) }
    }
    /// The issue shown in the detail pane, if it is open.
    public var inspectedIssueID: String?
    /// Issue bodies and threads, fetched per issue when its pane is opened.
    public var issueDetails: [String: IssueDetailState] = [:]
    /// Detail payloads, fetched per pull request when its pane is opened.
    public var pullRequestDetails: [String: DetailState] = [:]
    /// What each still needs before it can merge, read beside its detail.
    public var mergeRequirements: [String: MergeRequirementsState] = [:]
    /// The files each opened pull request touches. Kept beside the detail
    /// rather than inside it: it is a second request, to a different API,
    /// and one arriving should not wait on the other.
    public var changedFiles: [String: ChangedFilesState] = [:]

    /// The head commit each pull request's cached detail belongs to.
    ///
    /// Its detail, its files, its commits and its conversations are all
    /// fetched once and then claimed, which is what stops a redraw asking
    /// again. It also meant that after somebody pushed, the diff went on
    /// showing the code of the commit it had been read at -- while the
    /// list of commits beside it, fetched later, named the new one. Two
    /// things on screen disagreeing, with nothing saying which was old.
    ///
    /// Recorded when the first of them is fetched and compared against
    /// the head on every refresh.
    public var detailCommits: [String: String] = [:]

    /// Pull requests whose cached detail belongs to a commit that is no
    /// longer the head.
    ///
    /// A row without a head commit says nothing either way and is left
    /// alone: GitHub not naming one is not the same as it having changed.
    public static func movedOn(
        _ items: [PullRequestItem], fetchedAt: [String: String]
    ) -> [String] {
        items.compactMap { item in
            guard
                let head = item.headCommit,
                let fetched = fetchedAt[item.id],
                fetched != head
            else { return nil }
            return item.id
        }
    }

    /// Whole files, keyed by the blob they were fetched by.
    ///
    /// By blob rather than by path and pull request: a blob is named by
    /// its own contents, so the same file at the same revision in two
    /// pull requests is one entry. Fetched only when somebody asks to see
    /// around a hunk -- a review of forty-three files should not pull
    /// forty-three files nobody opened.
    public var fileContents: [String: FileContent] = [:]
    /// Blobs with a request already in the air, so a second press does
    /// not send a second one.
    public var fileContentsInFlight: Set<String> = []
    /// Set to whatever the first visible list is at launch; the fallback
    /// only matters until `normaliseSelection()` runs in `init`.
    public var sidebarSelection: SidebarSelection = .dashboard {
        didSet {
            // A question asked of one list, not a setting: standing in
            // front of another one, it would narrow a list nobody had
            // asked it about.
            if sidebarSelection != oldValue {
                legendFilter = nil
                labelFilter = nil
                titleFilter = ""
            }
        }
    }
    /// The symbol in the legend the list is narrowed to while somebody is
    /// looking at it.
    ///
    /// Not saved anywhere. It is a way of reading what is on screen --
    /// "show me the failing ones" -- and a list that came back tomorrow
    /// still hiding most of itself would be a list nobody trusts.
    public var legendFilter: LegendSymbol?
    /// The label the list is narrowed to while somebody is looking at it.
    ///
    /// Alongside the legend rather than instead of it: "the failing ones"
    /// and "the ones tagged Lloyds" are different questions and asking
    /// both at once is the useful case. Each has its own way out.
    ///
    /// The whole label rather than its name, so the chip at the top of the
    /// window can be drawn in the colour that was pressed. Matched by
    /// name, though: two repositories give the same label different ids,
    /// and a list spanning both should narrow to all of it.
    public var labelFilter: IssueLabel?
    /// What was typed into the box over the list, which narrows it to
    /// the titles carrying it.
    ///
    /// Beside the other two narrowings, and forgotten with them when the
    /// sidebar moves on: it is a question asked of the list in front of
    /// you, not a setting.
    public var titleFilter = ""
    public var selectedSettingsTab: SettingsTab = .account
    /// The dashboard's own fetch, separate from the refresh cycle: it covers
    /// a whole repository and is only wanted while that view is open.
    public var dashboard: DashboardState = .unconfigured
    /// The bar of the workload chart whose pull requests are being listed.
    public var workloadSelection: WorkloadSelection?
    /// The trend charts, which have their own fetch again: a year of
    /// history is far too expensive to hang off the refresh timer.
    public var trends: TrendState = .unconfigured
    /// The same, for one's own pull requests rather than a repository's.
    public var myTrends: MyTrendState = .unconfigured
    /// Who does the reviewing in the workload repository, and how long
    /// the rest of the team waits on them. Its own fetch for the same
    /// reason the trends have one: it reads months of history.
    public var reviewerStats: ReviewerStatsState = .unconfigured
    /// Who comments across a whole repository -- read only while that side
    /// of the switch is showing, since it covers every pull request in it.
    public var repositoryCommenters: CommenterState = .unconfigured
    /// What the last refresh of the lists cost, as GitHub charged it. Nil
    /// until one has finished.
    public var lastRefreshCost: Int?
    /// Lists GitHub refused, by list id, with what it said.
    ///
    /// Held per list rather than for the refresh as a whole: one search
    /// written with a qualifier GitHub will not take used to stop every
    /// other list, and said so in a status line that named none of them.
    public var listFailures: [String: String] = [:]

    /// How many rows each list is not showing, where paging was cut short.
    /// Empty for every list that was read to the end, which is nearly all
    /// of them.
    public var listUnread: [String: Int] = [:]

    /// Where an approval stands, for the one pull request being approved.
    public var approval: ApprovalState = .idle
    public var merging: MergeState = .idle
    /// What is being done to something from its pane, by its id: a pull
    /// request, an issue, a comment being rewritten.
    public var itemWork: [String: ItemWork] = [:]
    /// Comments being written in a pane, by what they are written on. Kept
    /// here so that looking at another row does not lose half a sentence.
    public var unsentReplies: [String: String] = [:]
    /// Who an issue may be given to, per repository and filter.
    public var repositoryAssignees: [ReviewerListing: ReviewerCatalogueState] = [:]
    /// Why checks failed, by the check's id, for the ones somebody opened.
    public var checkProblems: [String: CheckProblemsState] = [:]
    /// Reviews somebody is part way through writing, by pull request.
    ///
    /// Also on disk: these are the one thing in this app that is not a
    /// copy of something GitHub already has, and losing them to a quit is
    /// the one thing nobody forgives.
    public var reviewDrafts: [String: ReviewDraft] = [:]

    /// Full reviews running or run, by pull request.
    ///
    /// Here rather than in the button, because a run takes minutes and
    /// belongs to the pull request: closing the diff part way through
    /// must neither stop it nor lose what it found.
    public var fullReviews: [String: FullReviewRun] = [:]
    /// Where learning the reviewer's own voice stands.
    public var voiceAnalysis: VoiceAnalysisState = .idle

    /// The diffs being read, one window each, oldest first.
    ///
    /// A list rather than one, because a review is a window now and a
    /// window is not the sort of thing there is only one of. At most one
    /// entry per pull request: two windows on the same diff would be two
    /// views of one unsent draft, which is two truths about one thing.
    public var openedDiffs: [OpenedDiff] = []

    /// The reviews narrowed to what changed since the reader's last one.
    public var readingSince: Set<String> = []
    /// The commits being read instead of the whole pull request, by its id.
    public var readingCommits: [String: CommitRange] = [:]
    /// What commits changed. Apart from `changesSince`, which holds only
    /// the files the pull request ends up changing.
    public var commitChanges: [ReviewSpan: SpanChanges] = [:]
    /// What the checks said about lines, by pull request.
    public var checkAnnotations: [String: CheckAnnotations] = [:]
    /// The merge base, the generated files and the owners, by pull request.
    public var reviewFacts: [String: ReviewFacts] = [:]
    /// Who wrote the lines of a file, once somebody asked about one.
    public var lineOrigins: [FileAtCommit: LineOriginsState] = [:]
    /// The pictures of the diffs that are open.
    public var diffImages: [DiffImageSource: DiffImageState] = [:]
    /// What changed over a span of commits. Kept for as long as the app
    /// runs: two commits never come to differ by something else.
    public var changesSince: [ReviewSpan: SpanChanges] = [:]

    /// Whether any diff is open at all.
    public var isReadingADiff: Bool { !openedDiffs.isEmpty }

    /// Opens one, or hands an open one a newer copy of itself.
    public func openDiff(_ diff: OpenedDiff) {
        if let index = openedDiffs.firstIndex(where: {
            $0.pullRequestID == diff.pullRequestID
        }) {
            openedDiffs[index] = diff
        } else {
            openedDiffs.append(diff)
        }
    }

    public func openedDiff(for pullRequestID: String) -> OpenedDiff? {
        openedDiffs.first { $0.pullRequestID == pullRequestID }
    }

    public func closeDiff(_ pullRequestID: String) {
        openedDiffs.removeAll { $0.pullRequestID == pullRequestID }
        readingSince.remove(pullRequestID)
        readingCommits[pullRequestID] = nil
        // Megabytes, and of no use to anybody without a diff around them.
        if openedDiffs.isEmpty { diffImages = [:] }
    }

    /// What is left of GitHub's two hourly allowances, as last reported.
    public var budgets = RateBudgets()
    /// Whether this window is in a tab group showing its tab bar.
    ///
    /// The window draws its own title into the content, where AppKit would
    /// have drawn it. A tab bar puts the same title in the tab, and sits
    /// between the two -- so the one drawn by hand ends up underneath it.
    /// With a tab bar there is nothing left for it to say.
    public var isTabBarVisible = false

    /// Whether the content column is scrolled away from its top. The title
    /// bar band only needs a material once rows are passing behind it.
    public var isContentScrolled = false
    /// Whether the sidebar is collapsed. The content column draws the window
    /// title, and when the sidebar goes the traffic lights land where that
    /// title starts.
    public var isSidebarCollapsed = false
    /// How wide the toolbar's own controls are, so a long title truncates
    /// before it runs under them rather than behind them.
    public var toolbarControlsWidth: CGFloat = 0

    public init(settings: Settings) {
        self.settings = settings
        // Start on the first list that is shown in the window; the stored
        // default cannot know which lists exist, and starting on one that is
        // not in the sidebar would show a view with no way back to it.
        if let first = settings.savedLists.first(where: {
            settings.listVisibility.isShown($0.id, in: .window)
        }) {
            sidebarSelection = .list(id: first.id, repository: nil)
        }
        normaliseSelection()
    }

    // MARK: - Conversations

    /// Puts a comment that was just written into every place that shows
    /// that conversation, at its end.
    func append(_ comment: IssueComment, to subjectID: String) {
        if case .loaded(var detail) = issueDetails[subjectID] {
            detail.comments.append(comment)
            detail.totalComments += 1
            issueDetails[subjectID] = .loaded(detail)
        }
        if case .loaded(var detail) = pullRequestDetails[subjectID] {
            detail.comments.append(comment)
            detail.totalComments += 1
            pullRequestDetails[subjectID] = .loaded(detail)
        }
        for (id, thread) in notificationThreads {
            guard case .loaded(var detail) = thread, detail.subjectID == subjectID else { continue }
            detail.comments.append(comment)
            detail.totalComments += 1
            notificationThreads[id] = .loaded(detail)
        }
    }

    /// Changes the words of a comment wherever it is on screen.
    func rewrite(_ commentID: String, to body: String) {
        change(commentID) { $0.body = body }
    }

    /// Changes a comment wherever it is on screen.
    func change(_ commentID: String, _ alter: (inout IssueComment) -> Void) {
        func rewritten(_ comments: [IssueComment]) -> [IssueComment]? {
            guard let index = comments.firstIndex(where: { $0.id == commentID }) else { return nil }
            var changed = comments
            alter(&changed[index])
            return changed
        }
        for (id, detail) in issueDetails {
            guard case .loaded(var detail) = detail, let changed = rewritten(detail.comments)
            else { continue }
            detail.comments = changed
            issueDetails[id] = .loaded(detail)
        }
        for (id, detail) in pullRequestDetails {
            guard case .loaded(var detail) = detail, let changed = rewritten(detail.comments)
            else { continue }
            detail.comments = changed
            pullRequestDetails[id] = .loaded(detail)
        }
        for (id, detail) in notificationThreads {
            guard case .loaded(var detail) = detail, let changed = rewritten(detail.comments)
            else { continue }
            detail.comments = changed
            notificationThreads[id] = .loaded(detail)
        }
        for (id, threads) in reviewThreads {
            for (index, thread) in threads.enumerated() {
                guard let changed = rewritten(thread.comments) else { continue }
                reviewThreads[id]?[index].comments = changed
            }
        }
    }

    // MARK: - Lists

    public var lists: [SavedList] { settings.savedLists }

    public func list(withID id: String) -> SavedList? { settings.list(withID: id) }

    /// The list the sidebar is pointing at, if it is pointing at one.
    public var selectedList: SavedList? {
        guard let id = sidebarSelection.listID else { return nil }
        return list(withID: id)
    }

    /// One list's rows, after the filters that are applied here rather than
    /// in the search: drafts, which the toggle has to hide without a round
    /// trip, what has been put off, and the issue types switched off for
    /// that list.
    public func pullRequests(in list: SavedList) -> [PullRequestItem] {
        let hidden = settings.putOff
        let items = undrafted(list)
        guard !hidden.isEmpty else { return sorted(items, by: list.sort) }
        return sorted(items.filter { hidden[$0.id]?.hides($0) != true }, by: list.sort)
    }

    /// What this list would hold and does not, because it was put off.
    /// Narrowed to the repository the sidebar points at, as the list is.
    public func selectedPutOff(in list: SavedList) -> [PullRequestItem] {
        let hidden = settings.putOff
        guard !hidden.isEmpty else { return [] }
        return narrow(
            sorted(undrafted(list).filter { hidden[$0.id]?.hides($0) == true }, by: list.sort),
            to: sidebarSelection.repository, by: \.repository
        )
    }

    private func undrafted(_ list: SavedList) -> [PullRequestItem] {
        let items = listPullRequests[list.id] ?? []
        return list.includeDrafts ? items : items.filter { !$0.isDraft }
    }

    public func issues(in list: SavedList) -> [IssueItem] {
        IssueFilter.sorted(
            (listIssues[list.id] ?? []).filter { !list.hiddenTypes.contains($0.typeName) },
            by: list.sort
        )
    }

    /// Where what is on screen lives on github.com, or nil where it has
    /// no address of its own.
    ///
    /// Narrowed the way the sidebar is: standing on one repository's
    /// entry, the link opens that repository's share of the list and not
    /// the whole of it.
    public var shownOnGitHub: URL? {
        switch sidebarSelection {
        case .list:
            guard let list = selectedList else { return nil }
            return GitHubSearchLink.address(
                for: list,
                repositoryFilters: settings.repositoryFilters,
                narrowedTo: sidebarSelection.repository
            )
        // Notifications are not a search and have no query to carry
        // across; the page itself is the equivalent.
        case .mentions:
            return URL(string: "https://github.com/notifications")
        case .dashboard, .trends, .myTrends, .settings:
            return nil
        }
    }

    /// What the sidebar, the status bar and the menu bar all count for one
    /// list. One definition, so they cannot drift apart.
    /// How many a list is not showing, because it ran past what the app
    /// will page through. Zero for every list that fits.
    public func unshown(in list: SavedList) -> Int {
        listUnread[list.id] ?? 0
    }

    public func count(of list: SavedList) -> Int {
        switch list.content {
        case .pullRequests: pullRequests(in: list).count
        case .issues: issues(in: list).count
        }
    }

    /// Newest first, on whichever date the list is ordered by.
    ///
    /// Sorted here rather than in the parser so switching the order is
    /// instant: the data is already in hand, and a refetch to reverse a list
    /// would spend a request on something arithmetic.
    private func sorted(_ items: [PullRequestItem], by sort: ListSort) -> [PullRequestItem] {
        guard sort != .waiting else { return byWaiting(items) }
        if sort == .size {
            // One GitHub gave no size for goes last rather than first: it is
            // not a pull request without changes.
            return items.sorted {
                let (one, other) = ($0.size?.lines ?? .max, $1.size?.lines ?? .max)
                return one == other ? $0.updatedAt > $1.updatedAt : one < other
            }
        }
        return items.sorted { lhs, rhs in
            let left = lhs.date(for: sort.date)
            let right = rhs.date(for: sort.date)
            // Timestamps do collide -- a batch opened by a bot shares a
            // second. Falling back to the id keeps rows from swapping places
            // on every refresh.
            return left == right ? lhs.id > rhs.id : left > right
        }
    }

    /// Longest-waiting first, and everything nobody asked of you after it.
    ///
    /// The tail keeps its usual order rather than being dropped: a list is
    /// still a list of what it searched for, and a pull request with no
    /// request naming this person -- their own, or one asked of a team --
    /// has no place in the ordering the sort is about.
    private func byWaiting(_ items: [PullRequestItem]) -> [PullRequestItem] {
        let waiting = items
            .filter { $0.reviewRequestedAt != nil }
            .sorted { lhs, rhs in
                let left = lhs.reviewRequestedAt!
                let right = rhs.reviewRequestedAt!
                return left == right ? lhs.id > rhs.id : left < right
            }
        let rest = sorted(items.filter { $0.reviewRequestedAt == nil }, by: .updated)
        return waiting + rest
    }

    /// The same, narrowed to the repository the sidebar points at.
    public func selectedPullRequests(in list: SavedList) -> [PullRequestItem] {
        narrow(pullRequests(in: list), to: sidebarSelection.repository, by: \.repository)
    }

    public func selectedIssues(in list: SavedList) -> [IssueItem] {
        narrow(issues(in: list), to: sidebarSelection.repository, by: \.repository)
    }

    /// What the list actually draws: the selection, narrowed again by
    /// whichever legend symbol has been pressed.
    ///
    /// Apart from `legendBase` because the legend itself is built from
    /// that one. Built from this, pressing a symbol would leave a legend
    /// of exactly one entry, and no way back.
    public func shownPullRequests(in list: SavedList) -> [PullRequestItem] {
        let items = legendBase(in: list)
        guard let legendFilter else { return items }
        return items.filter { legendFilter.matches($0) }
    }

    public func shownIssues(in list: SavedList) -> [IssueItem] {
        let items = issueLegendBase(in: list)
        guard let legendFilter else { return items }
        return items.filter { legendFilter.matches($0) }
    }

    /// What the legend at the bottom of the window counts: everything on
    /// screen except the legend's own narrowing.
    ///
    /// The legend has to stand outside the filter it drives, or pressing a
    /// symbol would leave one entry and no way back. It does *not* stand
    /// outside the others: counted over the unnarrowed list, it reported
    /// four failing checks beside a list the label filter had cut to two
    /// rows, neither of them failing -- a number that led somewhere the
    /// list could not go.
    public func legendBase(in list: SavedList) -> [PullRequestItem] {
        let items = selectedPullRequests(in: list)
            .filter { TextFilter.keeps($0.title, matching: titleFilter) }
        guard let labelFilter else { return items }
        return items.filter { Self.carries(labelFilter, in: $0.labels) }
    }

    public func issueLegendBase(in list: SavedList) -> [IssueItem] {
        let items = selectedIssues(in: list)
            .filter { TextFilter.keeps($0.title, matching: titleFilter) }
        guard let labelFilter else { return items }
        return items.filter { Self.carries(labelFilter, in: $0.labels) }
    }

    /// By name, not by id: two repositories give the same label different
    /// ids, and a list spanning both should narrow to all of it.
    static func carries(_ wanted: IssueLabel, in labels: [IssueLabel]) -> Bool {
        labels.contains { $0.name == wanted.name }
    }

    /// What a row needs to make its labels pressable.
    ///
    /// Here rather than built at each of the two call sites, so the rule
    /// about pressing the live one again is written once: both lists are
    /// narrowed the same way and there is one place to change it.
    var labelFiltering: LabelFiltering {
        LabelFiltering(active: labelFilter) { [weak self] label in
            guard let self else { return }
            labelFilter = labelFilter?.name == label.name ? nil : label
        }
    }

    /// The repository entries under a list in the sidebar, busiest first.
    public func repositories(in list: SavedList) -> [SidebarRepository] {
        let repositories: [String]
        switch list.content {
        case .pullRequests: repositories = pullRequests(in: list).map(\.repository)
        case .issues: repositories = issues(in: list).map(\.repository)
        }
        return RepositoryGrouping.group(repositories, by: { $0 })
            .map { SidebarRepository(repository: $0.repository, count: $0.items.count) }
    }

    /// One pull request by id, wherever it was fetched into. The file list
    /// is asked for by repository and number, which only the item carries.
    public func pullRequest(withID id: String) -> PullRequestItem? {
        allPullRequests.first { $0.id == id }
    }

    /// Everything every list holds, for the places that are about the data
    /// rather than about one list: the repository suggestions in settings
    /// and in the workload chart.
    public var allPullRequests: [PullRequestItem] {
        var seen = Set<String>()
        return (listPullRequests.values.flatMap { $0 } + visiting)
            .filter { seen.insert($0.id).inserted }
    }

    public var allIssues: [IssueItem] {
        var seen = Set<String>()
        return listIssues.values.flatMap { $0 }.filter { seen.insert($0.id).inserted }
    }

    /// What the window's title bar says: the repository when one is chosen,
    /// the list or section otherwise.
    public var selectionTitle: String {
        if let repository = sidebarSelection.repository { return repository }
        if let list = selectedList { return list.title }
        if sidebarSelection.isMentions { return settings.mentionsTitle }
        return sidebarSelection.fixedTitle ?? ""
    }

    /// The line under it, so a repository selection still says what it is
    /// showing.
    public var selectionSubtitle: String {
        guard sidebarSelection.repository != nil else { return "" }
        if let list = selectedList { return list.title }
        if sidebarSelection.isMentions { return settings.mentionsTitle }
        return sidebarSelection.fixedSubtitle ?? ""
    }

    // MARK: - Counts per surface

    /// What one surface shows, with their counts, in sidebar order.
    public func counts(in surface: DisplaySurface) -> [SurfaceCount] {
        settings.entries
            .filter { settings.listVisibility.isShown($0.id, in: surface) }
            .map { entry in
                switch entry {
                case .list(let list):
                    SurfaceCount(
                        id: list.id, title: list.title,
                        symbolName: list.symbol, count: count(of: list)
                    )
                case .mentions:
                    SurfaceCount(
                        id: ListVisibility.mentionsKey, title: settings.mentionsTitle,
                        symbolName: settings.mentionsSymbol, count: visibleNotifications.count
                    )
                }
            }
    }

    /// Moves the sidebar off a list that is not shown in the window, or off
    /// one that has been deleted.
    ///
    /// Called when the lists or the switches change and at launch: the
    /// content column follows this selection, so a list that is not in the
    /// sidebar would still be on screen with no entry to leave it by.
    public func normaliseSelection() {
        switch sidebarSelection {
        case .list(let id, _):
            guard
                list(withID: id) == nil
                    || !settings.listVisibility.isShown(id, in: .window)
            else { return }
        case .mentions:
            guard !settings.listVisibility.isShown(ListVisibility.mentionsKey, in: .window) else {
                return
            }
        case .dashboard, .trends, .myTrends, .settings:
            return
        }

        if let first = lists.first(where: { settings.listVisibility.isShown($0.id, in: .window) }) {
            sidebarSelection = .list(id: first.id, repository: nil)
        } else if settings.listVisibility.isShown(ListVisibility.mentionsKey, in: .window) {
            sidebarSelection = .mentions(repository: nil)
        } else {
            // Nothing left to list; the window still has its other views.
            sidebarSelection = .dashboard
        }
    }

    /// Notifications after every filter -- what the list shows and what the
    /// menu bar counts.
    public var visibleNotifications: [NotificationItem] {
        NotificationFilter.apply(
            notifications,
            reasons: settings.notificationReasons,
            repositoryFilters: settings.repositoryFilters
        )
    }

    public var notificationRepositories: [SidebarRepository] {
        RepositoryGrouping.group(visibleNotifications, by: \.repository)
            .map { SidebarRepository(repository: $0.repository, count: $0.items.count) }
    }

    // MARK: - The list on screen

    /// Drafts in the list on screen, whether or not they are shown.
    ///
    /// The toggle sits in that list's own toolbar, so it has to count that
    /// list's drafts: offering to show another list's eight drafts names a
    /// number nothing on screen can account for.
    public var selectedDraftCount: Int {
        guard let list = selectedList, list.content == .pullRequests else { return 0 }
        return narrow(
            listPullRequests[list.id] ?? [],
            to: sidebarSelection.repository,
            by: \.repository
        )
        .count { $0.isDraft }
    }

    /// The types on offer in the filter of the list on screen, counted
    /// before that filter is applied -- a type switched off has to stay in
    /// the menu, or there is no way to switch it back on.
    public var selectedTypeTallies: [IssueTypeTally] {
        guard let list = selectedList, list.content == .issues else { return [] }
        return IssueFilter.tallies(of: listIssues[list.id] ?? [])
    }

    /// How many rows the type filter is leaving out, for the toolbar to say
    /// so rather than leaving an unexplained gap between the counts.
    public var hiddenIssueCount: Int {
        guard let list = selectedList, list.content == .issues else { return 0 }
        return (listIssues[list.id] ?? []).count - issues(in: list).count
    }

    /// The rows the detail pane can move between: the list on screen, in the
    /// order it is showing them.
    ///
    /// Grouped lists are flattened in the order their sections appear. The
    /// list's own arrow keys walk what is drawn, and a menu item that walked
    /// a different order would send the pane somewhere else on screen.
    public var inspectableItems: [PullRequestItem] {
        guard let list = selectedList, list.content == .pullRequests else { return [] }
        let items = shownPullRequests(in: list)
        guard list.grouping == .byRepository else { return items }
        return RepositoryGrouping.group(items, by: \.repository).flatMap(\.items)
    }

    public var inspectableIssues: [IssueItem] {
        guard let list = selectedList, list.content == .issues else { return [] }
        let items = shownIssues(in: list)
        switch list.grouping {
        case .flat: return items
        case .byRepository:
            return RepositoryGrouping.group(items, by: \.repository).flatMap(\.items)
        case .byType:
            return RepositoryGrouping.group(items, by: \.typeName).flatMap(\.items)
        case .byProject:
            return RepositoryGrouping.group(items, by: \.projectName).flatMap(\.items)
        }
    }

    public var selectedNotifications: [NotificationItem] {
        narrow(visibleNotifications, to: sidebarSelection.repository, by: \.repository)
    }

    private func narrow<Item>(
        _ items: [Item],
        to repository: String?,
        by key: (Item) -> String
    ) -> [Item] {
        guard let repository else { return items }
        return items.filter { key($0) == repository }
    }

    /// The notification the detail pane is describing, if it is still
    /// unread -- marking it read, here or on GitHub, drops it.
    public var inspectedNotification: NotificationItem? {
        guard let id = inspectedNotificationID else { return nil }
        return notifications.first { $0.id == id }
    }

    /// Whether the detail pane has anything to show for the list on screen.
    ///
    /// Tied to the sidebar rather than to whichever id happens to be set:
    /// the pane describes a row in the list being looked at, and a pull
    /// request opened earlier is not that.
    public var hasInspectorContent: Bool {
        switch sidebarSelection {
        case .list(let id, _):
            switch list(withID: id)?.content {
            case .pullRequests: inspectedPullRequest != nil
            case .issues: inspectedIssue != nil
            case nil: false
            }
        case .mentions: inspectedNotification != nil
        case .dashboard: inspectedWorkload != nil
        case .trends, .myTrends, .settings: false
        }
    }

    /// The notifications the detail pane can move between, in the order the
    /// list is showing them.
    public var inspectableNotifications: [NotificationItem] {
        guard case .mentions = sidebarSelection else { return [] }
        switch settings.notificationGrouping {
        case .flat:
            return selectedNotifications
        case .byRepository:
            return RepositoryGrouping.group(selectedNotifications, by: \.repository).flatMap(\.items)
        case .byType:
            return RepositoryGrouping.group(selectedNotifications, by: \.subjectTypeLabel).flatMap(\.items)
        // Notifications sit on no board; the picker never offers it here.
        case .byProject:
            return selectedNotifications
        }
    }

    /// The pull request the detail pane is describing, if it is still in the
    /// list -- a refresh can drop it.
    public var inspectedPullRequest: PullRequestItem? {
        guard let id = inspectedPullRequestID else { return nil }
        return allPullRequests.first { $0.id == id }
    }

    /// The issue the detail pane is describing, if it is still assigned --
    /// a refresh drops the ones that were closed or handed on.
    public var inspectedIssue: IssueItem? {
        guard let id = inspectedIssueID else { return nil }
        return allIssues.first { $0.id == id }
    }

    /// The pull requests behind the bar that was clicked in the workload
    /// chart, if that bar is still in the chart.
    ///
    /// Resolved against the data on screen rather than remembered: a reload
    /// can drop a person entirely, and a pane describing somebody the chart
    /// no longer shows would be describing nothing.
    public var inspectedWorkload: WorkloadDetail? {
        guard
            case .dashboard = sidebarSelection,
            let selection = workloadSelection,
            selection.grouping == settings.dashboardGrouping,
            case .loaded(let data) = dashboard
        else { return nil }

        switch selection.grouping {
        case .author:
            return data.authors.first { $0.id == selection.id }.map(WorkloadDetail.init)
        case .reviewer:
            return data.reviewers.first { $0.id == selection.id }.map(WorkloadDetail.init)
        // Rankings rather than charts of open work: there is no bar to
        // click and so nothing for the pane to describe.
        case .reviewsGiven, .reviewSpeed:
            return nil
        }
    }

    /// The bars the detail pane can move between, top to bottom.
    public var inspectableWorkload: [WorkloadSelection] {
        guard case .dashboard = sidebarSelection, case .loaded(let data) = dashboard else {
            return []
        }
        let grouping = settings.dashboardGrouping
        switch grouping {
        case .author:
            return data.authors.map { WorkloadSelection(grouping: grouping, id: $0.id) }
        case .reviewer:
            return data.reviewers.map { WorkloadSelection(grouping: grouping, id: $0.id) }
        case .reviewsGiven, .reviewSpeed:
            return []
        }
    }

    public var health: StatusBarHealth {
        guard hasToken else { return .unconfigured }
        guard case .failed = loadState else { return .ok }
        // Counts from the last answer GitHub did give are worth more than a
        // warning triangle in place of them. With nothing behind them there
        // is nothing to show, and zeros would read as an empty queue.
        return hasLoadedOnce ? .stale : .failing
    }

    public var statusMessage: String {
        switch loadState {
        case .idle: "Not refreshed yet"
        case .loading: "Refreshing…"
        case .loaded(let date): "Updated \(RelativeTime.string(for: date))"
        case .failed(let message): message
        case .paused(let until):
            if let until {
                "Paused \u{2014} GitHub's budget resets at \(RelativeTime.clock(until))"
            } else {
                "Paused \u{2014} GitHub's hourly budget is spent"
            }
        }
    }

    /// Placeholder content for stage 1, so the menu bar rendering and the two
    /// UIs can be exercised before the API clients exist.
    public func loadSampleData() {
        isSample = true
        hasToken = true
        viewer = Viewer(login: SampleData.viewer, avatarURL: SampleData.avatar(5), scopes: TokenScopes(granted: ["repo", "notifications", "read:org", "project"]))
        // A plausible charge, so the sentence in settings has something to
        // say without a token.
        lastRefreshCost = 13

        listPullRequests[SavedList.Seed.reviews] = SampleData.reviewsRequested()
        listPullRequests[SavedList.Seed.authored] = SampleData.myPullRequests()
        listIssues[SavedList.Seed.issues] = SampleData.issues()

        pullRequestDetails["pr-482"] = .loaded(SampleData.detail())
        mergeRequirements["pr-482"] = .loaded(SampleData.mergeRequirements())
        // Both ends of the family: the epic with children under it, and
        // the far commoner case of an issue that is somebody's sub-task.
        issueDetails["i-615"] = .loaded(SampleData.epicDetail())
        issueDetails["i-611"] = .loaded(SampleData.childDetail())
        fullReviews["pr-482"] = SampleData.fullReview()
        // Through the same ordering the service applies, so the sample
        // shows the order a real review would and not the order these
        // happen to be written in.
        changedFiles["pr-482"] = .loaded(
            ChangedFilesQuery.ordered(SampleData.changedFiles())
        )
        linkedSummaries = SampleData.linkedSummaries()
        viewedFiles["pr-482"] = SampleData.viewedFiles()
        // What a review asks GitHub for beside its diff.
        reviewFacts["pr-482"] = SampleData.reviewFacts()
        checkAnnotations["pr-482"] = SampleData.checkAnnotations()
        changesSince = SampleData.changesSinceReview()
        lineOrigins = SampleData.lineOrigins()
        // So the rows that fetch the code around a hunk can be worked
        // without a token.
        fileContents[SampleData.migrationsBlob] = SampleData.migrationsFile()
        fileContents[SampleData.handlerBlob] = SampleData.handlerFile()
        reviewThreads["pr-482"] = SampleData.reviewThreads()
        settings.dashboardRepository = "octo/platform"
        reviewerStats = .loaded(SampleData.reviewerStats())
        dashboard = .loaded(SampleData.workload())
        reviewDrafts["pr-482"] = SampleData.reviewDraft()
        // The sample has no account, so nothing would fetch the pictures
        // in a body and both of them would come out as links -- which is
        // only half of what there is to look at. One is drawn here and a
        // plain session is refused the other, which is the pair.
        BodyImageCache.shared.fetch = { url in
            if let drawn = SampleAvatars.picture(at: url) { return drawn }
            return try await URLSession.shared.data(from: url).0
        }
        AvatarCache.shared.keepSampleAvatars()
        // The picker reads this, and the sample has no service to read it
        // from -- without it the one control in the pane that writes
        // anything could not be looked at before it shipped.
        // `GHM_NO_LABELS=1` leaves it unanswered, which is how the
        // picker looks while a real catalogue is on its way -- and that
        // is the state it was broken in.
        if ProcessInfo.processInfo.environment["GHM_NO_LABELS"] == nil {
            repositoryLabels[LabelRequest(repository: "octo/server", query: "")] =
                .loaded(SampleData.labelCatalogue())
        }
        // The same for the names an `@` offers: without a service there
        // is nobody to complete to, and the list under the comment box
        // could not be looked at before it shipped.
        repositoryMentions[MentionRequest(repository: "octo/server", query: "")] =
            .loaded(SampleData.mentionCatalogue())
        // Seeded as though somebody had already opened the section: the
        // sample has no service to read them from, and a list that can
        // only ever say "loading" is not one anybody can look at.
        pullRequestCommits["pr-482"] = .loaded(SampleData.commits())
        if isBigSample {
            changedFiles["pr-482"] = .loaded(ChangedFilesQuery.ordered(SampleData.largeDiff()))
        }

        notifications = [
            NotificationItem(
                id: "n1", title: "Can you take a look at the migration order?",
                repository: "octo/server",
                avatarURL: SampleData.avatar(6),
                reason: .mention,
                updatedAt: .now.addingTimeInterval(-1800),
                subjectType: "Issue",
                latestCommentAPIURL: URL(string: "https://api.github.com/repos/octo/server/issues/comments/1"),
                subjectAPIURL: URL(string: "https://api.github.com/repos/octo/server/issues/42")
            ),
            NotificationItem(
                id: "n2", title: "Release 8.2 checklist",
                repository: "octo/toolkit",
                avatarURL: SampleData.avatar(7),
                reason: .teamMention,
                updatedAt: .now.addingTimeInterval(-7200),
                subjectType: "Issue", latestCommentAPIURL: nil,
                subjectAPIURL: URL(string: "https://api.github.com/repos/octo/toolkit/pulls/1204")
            ),
        ]
        // One detail pane filled in, so the section that reports whether a
        // pull request still merges is exercised without a token.
        pullRequestDetails["1"] = .loaded(
            PullRequestDetail(
                headBranch: "fix/session-handler-race",
                baseBranch: "main",
                additions: 154, deletions: 64, changedFiles: 6, totalComments: 4,
                body: """
                ## What this fixes

                Two requests arriving together both wrote a session row, and
                the unique index added in 8.3 turned the second one into a
                fatal error.

                | Case | Before | After |
                | --- | --- | --- |
                | New session | insert | insert |
                | Known session | insert, fails | update |

                - [x] Covered by `SessionHandlerTest`
                - [ ] Needs the migration to have run
                - Ticked and plain in one list, which is what GitHub does

                Related to #4712, and blocked by #9999 until that is decided.
                """,
                mergeStatus: .conflicting,
                checks: [
                    CheckRun(name: "phpunit", status: .success),
                    CheckRun(name: "phpstan", status: .success),
                ],
                reviewers: [
                    ReviewerStatus(name: "arun", avatarURL: nil, state: .pending, isTeam: false),
                ]
            )
        )
        // One small patch, shown without asking, and one large enough to
        // stay folded -- both sides of the rule the pane follows.
        changedFiles["1"] = .loaded(ChangedFilesQuery.ordered([
            ChangedFile(
                path: "core/module_system/src/Session/SessionHandler.php",
                additions: 6, deletions: 2, change: .modified,
                patch: """
                @@ -118,8 +118,12 @@ class SessionHandler implements SessionHandlerInterface
                     public function write(string $id, string $data): bool
                     {
                -        $this->connection->insert(self::TABLE, ['id' => $id]);
                -        return true;
                +        // The unique index fails on rows written before 8.3.
                +        if ($this->connection->has(self::TABLE, $id)) {
                +            return $this->connection->update(self::TABLE, ['data' => $data]);
                +        }
                +
                +        return $this->connection->insert(self::TABLE, ['id' => $id, 'data' => $data]);
                     }
                """
            ),
            ChangedFile(
                path: "core/module_system/config/migrations.yml",
                additions: 2, deletions: 0, change: .modified,
                patch: "@@ -4,2 +4,4 @@\n order:\n   - Migration20260901120000\n+  - Migration20260901123000\n+  # runs after the column exists\n"
            ),
            ChangedFile(
                path: "core/module_system/src/Filter/SessionFilter.php",
                additions: 3, deletions: 1, change: .modified,
                patch: "@@ -12,3 +12,5 @@\n class SessionFilter\n-    public $id;\n+    public string $id = '';\n+    public string $data = '';\n"
            ),
            ChangedFile(
                path: "core/module_system/src/Filter/UserFilter.php",
                additions: 1, deletions: 1, change: .modified,
                patch: "@@ -8,1 +8,1 @@\n-#[ModuleId('_system_module_id_')]\n+#[ModuleId(_system_module_id_)]\n"
            ),
            ChangedFile(
                path: "README.md",
                additions: 2, deletions: 0, change: .modified,
                patch: "@@ -1,2 +1,4 @@\n # Core\n+\n+Requires PHP 8.4.\n"
            ),
            ChangedFile(
                path: "core/module_system/tests/SessionHandlerTest.php",
                additions: 140, deletions: 60, change: .modified,
                patch: "@@ -1,200 +1,280 @@\n" + Array(repeating: "+        $this->assertTrue(true);", count: 40).joined(separator: "\n")
            ),
        ]))
        pullRequestDetails["3"] = .loaded(
            PullRequestDetail(
                headBranch: "chore/php-8.4",
                baseBranch: "main",
                additions: 812, deletions: 806, changedFiles: 21, totalComments: 0,
                mergeStatus: .mergeable,
                checks: [CheckRun(name: "composer-audit", status: .pending)],
                reviewers: []
            )
        )
        // Two links looked up and one number that turned out to be
        // nothing, so both sides of the panel are exercised: what a
        // summary looks like, and that a wrong guess draws nothing.
        linkedSummaries["octo/server#318"] = .loaded(
            LinkedSummary(
                reference: ItemReference(repository: "octo/server", number: 318),
                kind: .issue,
                state: .open,
                title: "Session table migration order is ambiguous",
                author: "mira",
                url: URL(string: "https://github.com")!,
                createdAt: .now.addingTimeInterval(-86400 * 9),
                updatedAt: .now.addingTimeInterval(-5400),
                body: """
                The two migrations can run in either order, and one of them
                assumes the other has already added the column.

                We need to decide whether the order is declared or derived.
                """,
                comments: 7,
                labels: [
                    IssueLabel(name: "bug", color: "d73a4a"),
                    IssueLabel(name: "needs decision", color: "fbca04"),
                ]
            )
        )
        linkedSummaries["octo/server#4712"] = .loaded(
            LinkedSummary(
                reference: ItemReference(repository: "octo/server", number: 4712),
                kind: .pullRequest,
                state: .merged,
                title: "Introduce the migration registry",
                author: "arun",
                url: URL(string: "https://github.com")!,
                createdAt: .now.addingTimeInterval(-86400 * 40),
                updatedAt: .now.addingTimeInterval(-86400 * 20),
                body: "Groundwork this one builds on.",
                comments: 2,
                checks: .success,
                reviewDecision: .approved,
                changedFiles: 14, additions: 220, deletions: 31
            )
        )
        linkedSummaries["octo/server#9999"] = .missing

        // The conversation behind the mention, so the pane that leads with
        // the remark naming you has one to lead with.
        notificationThreads["n1"] = .loaded(
            IssueDetail(
                body: """
                <!--
                Please describe what this changes and why. Anything between
                these markers is a note to the author and nobody else.
                -->

                ## Background

                The session table grew a unique index last release, and the
                migrations that fill it were written before that.
                """,
                comments: [
                    IssueComment(
                        id: "nc1", author: "noor",
                        avatarURL: SampleData.avatar(4),
                        createdAt: .now.addingTimeInterval(-9000),
                        body: "Does the order matter here? Both touch the same table."
                    ),
                    IssueComment(
                        id: "nc2", author: "mira",
                        avatarURL: SampleData.avatar(1),
                        createdAt: .now.addingTimeInterval(-1800),
                        body: """
                        @avery I think the migration for the session table has to
                        run **before** the index is added, otherwise the unique
                        constraint fails on existing rows. How should the rows
                        already there be moved over?
                        """
                    ),
                    IssueComment(
                        id: "nc3", author: "dara",
                        avatarURL: SampleData.avatar(3),
                        createdAt: .now.addingTimeInterval(-900),
                        body: "Agreed. I will hold the release until that is settled."
                    ),
                ],
                totalComments: 7
            )
        )

        // A few minutes of asking, including the run of gateway errors the
        // Requests tab exists for: one call failing while the others are
        // answered is exactly the shape that is hard to see otherwise.
        requests = RequestLog()
        let asked: [(Double, String, String?, RequestRecord.Outcome, Double, Int?, String?)] = [
            (-8, "/graphql", "graphql search", .answered(status: 200), 0.412, 4_982, nil),
            (-7, "/notifications", nil, .answered(status: 304), 0.088, 4_981, nil),
            (-6, "/graphql", "graphql repository", .answered(status: 502), 2.140, nil,
             "Our services aren't available right now. We're working to restore all services as soon as possible."),
            (-5, "/graphql", "graphql repository", .answered(status: 503), 1.880, nil,
             "No server is available to handle this request."),
            (-4, "/graphql", "graphql repository", .answered(status: 200), 0.624, 4_979, nil),
            (-3, "/repos/octo/server/pulls/482/files", nil, .failed("The request timed out."), 30.0, nil, nil),
            (-2, "/repos/octo/server/pulls/482/files", nil, .answered(status: 200), 0.733, 4_977, nil),
            (-1, "/graphql", "graphql viewer", .answered(status: 200), 0.206, 4_976, nil),
        ]
        for (minutes, path, operation, outcome, duration, remaining, body) in asked {
            requests.add(RequestRecord(
                startedAt: .now.addingTimeInterval(minutes * 60),
                method: path == "/graphql" ? "POST" : "GET",
                path: path, operation: operation, outcome: outcome,
                duration: duration, bytes: 4_210, remaining: remaining, body: body
            ))
        }

        // Show one preview open, so the expanded layout is exercised too.
        // Written as the real ones are -- a bot's table, a details wrapper,
        // a code fence -- so the Markdown rendering is exercised as well.
        previews["n1"] = .loaded(
            CommentPreview(
                author: CommentAuthor(
                    login: "mira",
                    avatarURL: SampleData.avatar(1)
                ),
                body: """
            @avery I think the migration for the session table has to run **before**
            the index is added, otherwise the unique constraint fails on existing rows.

            | Step | Migration | Note |
            |---|---|---|
            | 1 | `Migration20260901120000` | adds the column |
            | 2 | `Migration20260901123000` | backfills it |

            ---

            ### What I ran

            ```php
            // the order the runner picked
            $runner->run(['Migration20260901120000', 'Migration20260901123000']);
            ```

            - the dry run is clean
            - the index still fails on row 4711

            > Could you check the ordering?
            """
            )
        )
        budgets = RateBudgets(
            graphQL: RateBudget(remaining: 4712, limit: 5000, resetAt: .now.addingTimeInterval(1500)),
            rest: RateBudget(remaining: 4871, limit: 5000, resetAt: .now.addingTimeInterval(2100))
        )
        myTrends = .loaded(Self.sampleTrends)
        expandedNotificationID = "n1"
        inspectedNotificationID = "n1"
        loadState = .loaded(.now)
    }

    /// A short history, so the personal charts can be looked at without a
    /// token -- including the one about how long reviews wait on you, which
    /// otherwise only exists once a real year has been fetched.
    private static var sampleTrends: MyTrendData {
        let calendar = Calendar(identifier: .gregorian)
        var buckets: [MyTrendBucket] = []
        let medians: [TimeInterval] = [2.5, 6, 3, 19, 4.5, 2, 8, 1.5].map { $0 * 3600 }

        for (index, median) in medians.enumerated() {
            let start = calendar.date(byAdding: .weekOfYear, value: -(medians.count - index), to: .now)!
            buckets.append(MyTrendBucket(
                start: start,
                end: calendar.date(byAdding: .weekOfYear, value: 1, to: start)!,
                opened: 3 + index % 4,
                hours: [9: 1, 11: 2, 15: 1],
                commentsFromPeople: TrendPoint(median: 3, fastest: 0, slowest: 9, samples: 4),
                commentsFromEveryone: TrendPoint(median: 5, fastest: 1, slowest: 14, samples: 4),
                commentersFromPeople: ["mira": 6, "arun": 3],
                commentersFromEveryone: ["mira": 6, "arun": 3, "renovate": 9],
                merge: TrendPoint(
                    median: median * 6, fastest: median * 2, slowest: median * 18, samples: 5
                ),
                response: TrendPoint(
                    median: median, fastest: median / 6, slowest: median * 9, samples: 7
                )
            ))
        }

        return MyTrendData(login: "avery", resolution: .weekly, buckets: buckets)
    }
}

// MARK: - Links

/// Something that can point at an issue or a pull request.
///
/// A protocol rather than one method per type: the two were written out
/// twice with identical bodies, and the rule about which links to show is
/// one rule.
public protocol LinkableItem: Identifiable, Sendable where ID == String {
    var repository: String { get }
    var number: Int { get }
    /// What was known without asking: GitHub's own links, and the number at
    /// the head of a title.
    var links: [ItemLink] { get }
    /// How many GitHub counted, of which `links` holds at most a few.
    var linkedTotal: Int { get }
}

extension PullRequestItem: LinkableItem {}
extension IssueItem: LinkableItem {}

extension LinkableItem {
    /// This item, as something others can point at.
    public var reference: ItemReference {
        ItemReference(repository: repository, number: number)
    }
}

/// Numbers read out of a description, kept so they are read once.
///
/// A class the state holds rather than a stored property of it: `links(of:)`
/// is called while a view draws, and anything the observation machinery can
/// see being written there would invalidate the view that just read it.
@MainActor
final class BodyLinkCache {
    private var entries: [String: (body: String, links: [ItemLink])] = [:]
    /// How many descriptions have actually been read. The point of this
    /// class is that it stays low, so it is worth being able to check.
    private(set) var reads = 0

    func links(id: String, body: String, repository: String) -> [ItemLink] {
        if let held = entries[id], held.body == body { return held.links }
        reads += 1
        let read = ItemReferences.inBody(body, repository: repository)
        entries[id] = (body, read)
        return read
    }

    /// Drops what no longer has a row, alongside the details it was read
    /// from.
    func keep(_ ids: Set<String>) {
        entries = entries.filter { ids.contains($0.key) }
    }

    func clear() { entries.removeAll() }
}

extension AppState {
    /// Everything a pull request points at, as far as is known here.
    ///
    /// The row's own links always; the numbers in the description as well,
    /// once the description has been loaded. The panel that shows these is
    /// only ever opened somewhere the description is on its way, so the
    /// list fills in rather than staying short.
    public func links(of item: PullRequestItem) -> [ItemLink] {
        links(of: item, body: loadedBody(pullRequestDetails[item.id]))
    }

    public func links(of item: IssueItem) -> [ItemLink] {
        links(of: item, body: loadedBody(issueDetails[item.id]))
    }

    private func links(of item: some LinkableItem, body: String?) -> [ItemLink] {
        var groups = [item.links]
        if let body {
            groups.append(
                bodyLinks.links(id: item.id, body: body, repository: item.repository)
            )
        }
        return ItemLink.merge(groups).filter { link in
            // A description that names its own number is talking about
            // itself, and a panel offering to show you what you are already
            // looking at is a panel nobody wants.
            guard link.reference != item.reference else { return false }
            // A number that turned out to be nothing was a guess, and a
            // wrong guess is not worth a chip, a card or the height of one.
            // Dropped here so every caller gets the same list.
            return linkedSummaries[link.reference.id] != .missing
        }
    }

    private func loadedBody(_ state: DetailState?) -> String? {
        guard case .loaded(let detail) = state else { return nil }
        return detail.body
    }

    private func loadedBody(_ state: IssueDetailState?) -> String? {
        guard case .loaded(let detail) = state else { return nil }
        return detail.body
    }

    /// How many links GitHub counted that are not in the list.
    public func unshownLinks(of item: some LinkableItem) -> Int {
        max(0, item.linkedTotal - item.links.count { $0.kind == .closes })
    }
}

extension AppState {
    /// Whether one of the lists on screen holds this item.
    public func canReveal(_ reference: ItemReference) -> Bool {
        located(reference) != nil
    }

    /// Selects the list holding it and opens its detail pane.
    @discardableResult
    public func reveal(_ reference: ItemReference) -> Bool {
        guard let found = located(reference) else { return false }
        // Open reviews are left alone. They used to be shut here, because a
        // diff lay over the window and would have covered the row this
        // selects -- a window of its own covers nothing, and shutting
        // somebody's half-read review to select a row elsewhere would be a
        // rude answer to a small request.
        //
        // Off any repository narrowing: the item may well be in a
        // repository the sidebar is not currently filtered to, and landing
        // on a list that does not show it would look like nothing happened.
        sidebarSelection = .list(id: found.listID, repository: nil)
        switch found.kind {
        case .pullRequests:
            markedPullRequestIDs = [found.itemID]
            inspectedPullRequestID = found.itemID
            inspectedIssueID = nil
        case .issues:
            inspectedIssueID = found.itemID
            markedPullRequestIDs = []
            inspectedPullRequestID = nil
        }
        return true
    }

    private func located(
        _ reference: ItemReference
    ) -> (listID: String, itemID: String, kind: ListContent)? {
        for list in settings.savedLists {
            switch list.content {
            case .pullRequests:
                if let match = listPullRequests[list.id]?.first(where: { $0.reference == reference }) {
                    return (list.id, match.id, .pullRequests)
                }
            case .issues:
                if let match = listIssues[list.id]?.first(where: { $0.reference == reference }) {
                    return (list.id, match.id, .issues)
                }
            }
        }
        return nil
    }
}


extension AppState {
    /// Where one file stands for this person. Unviewed until GitHub says
    /// otherwise, which is also the honest answer while the states are
    /// still being fetched.
    public func viewedState(of path: String, in pullRequestID: String) -> FileViewedState {
        viewedFiles[pullRequestID]?[path] ?? .unviewed
    }

    /// How many of a pull request's files have been ticked off, for the
    /// line in the diff's header. Counted over the files actually on
    /// screen, so it cannot claim more than it shows.
    public func viewedCount(of files: [ChangedFile], in pullRequestID: String) -> Int {
        files.count { viewedState(of: $0.path, in: pullRequestID) == .viewed }
    }
}

/// Where a merge stands, built like `ApprovalState` and for the same
/// reason: every step rebuilds the pane, and a question that lived inside
/// it would be thrown away by the very change meant to raise it.
public enum MergeState: Equatable, Sendable {
    case idle
    /// Reading the pull request again, before anything is written.
    case checking(pullRequestID: String)
    /// The check passed and the question is on screen, with the ways this
    /// repository allows it to be done.
    case confirming(pullRequestID: String, methods: [MergeQuery.Method], commit: String)
    case sending(pullRequestID: String)
    /// Refused before it was sent, or rejected by GitHub. Either way
    /// nothing was merged.
    case failed(pullRequestID: String, message: String)

    public var pullRequestID: String? {
        switch self {
        case .idle: nil
        case .checking(let id), .sending(let id): id
        case .confirming(let id, _, _): id
        case .failed(let id, _): id
        }
    }

    /// Whether something is in flight, which is when the button must not
    /// be pressed a second time.
    public var isBusy: Bool {
        switch self {
        case .checking, .sending: true
        case .idle, .confirming, .failed: false
        }
    }

    public func isConfirming(_ id: String) -> Bool {
        if case .confirming(let mine, _, _) = self { return mine == id }
        return false
    }

    public func methods(for id: String) -> [MergeQuery.Method] {
        if case .confirming(let mine, let methods, _) = self, mine == id { return methods }
        return []
    }

    /// The commit the question was asked about.
    ///
    /// Read by the question itself, while it is being drawn, and carried
    /// into the answer. Closing a dialog puts this state back to `idle`
    /// before the chosen button's work begins, so anything that work
    /// needs has to leave here first -- which is also the honest shape of
    /// it: what is merged is what the person was shown, not whatever the
    /// state says a moment later.
    public func commit(for id: String) -> String? {
        if case .confirming(let mine, _, let commit) = self, mine == id { return commit }
        return nil
    }

    public func message(for id: String) -> String? {
        if case .failed(let mine, let message) = self, mine == id { return message }
        return nil
    }
}
