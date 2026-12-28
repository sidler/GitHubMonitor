import Foundation
import Observation

/// User-visible configuration, persisted in UserDefaults. The token itself is
/// never stored here -- it lives in the Keychain.
@MainActor
@Observable
public final class Settings {
    /// GitHub asks clients to poll no faster than its `X-Poll-Interval`
    /// header, typically 60s. We treat the user's interval as "no more often
    /// than this" and never go below the floor.
    public static let minimumRefreshInterval: TimeInterval = 60

    public var statusBarStyle: StatusBarStyle {
        didSet { store.set(statusBarStyle.rawValue, forKey: Key.statusBarStyle) }
    }

    /// Seconds between automatic refreshes, never below the floor.
    ///
    /// Clamped in this setter rather than in a `didSet` on the stored
    /// property. Assigning to a property from inside its own observer
    /// re-enters the setter that `@Observable` generates for it, which calls
    /// the observer again: changing the interval in settings crashed on the
    /// overflowing stack.
    public var refreshInterval: TimeInterval {
        get { storedRefreshInterval }
        set { storedRefreshInterval = max(Self.minimumRefreshInterval, newValue) }
    }

    private var storedRefreshInterval: TimeInterval {
        didSet { store.set(storedRefreshInterval, forKey: Key.refreshInterval) }
    }

    /// Only count pull requests, issues and mentions in these "owner" or
    /// "owner/repo" scopes. Empty means no restriction.
    public var repositoryFilters: [String] {
        didSet { store.set(repositoryFilters, forKey: Key.repositoryFilters) }
    }


    /// How many days a review may wait before its row is marked, and how
    /// many before it is marked louder.
    ///
    /// One pair for the whole app rather than one per list: this is a
    /// person's own tolerance, and four places to adjust it would be three
    /// too many.
    /// Clamped like the other numbers read from preferences, which
    /// anything can write. At zero every review that has started waiting
    /// is overdue at once, and the Settings pickers offer no row matching
    /// an out-of-range value, so nothing in the app could put it right.
    public var agingDays: Int {
        didSet {
            let clamped = Self.clampedDays(agingDays)
            if clamped != agingDays {
                agingDays = clamped
                return
            }
            store.set(agingDays, forKey: Key.agingDays)
        }
    }

    public var overdueDays: Int {
        didSet {
            let clamped = Self.clampedDays(overdueDays)
            if clamped != overdueDays {
                overdueDays = clamped
                return
            }
            store.set(overdueDays, forKey: Key.overdueDays)
        }
    }

    /// A day at the least, and a quarter at the most: below one the mark
    /// is on before any time has passed, and above ninety nothing is ever
    /// marked at all.
    public static let fewestWaitingDays = 1
    public static let mostWaitingDays = 90

    public static func clampedDays(_ days: Int) -> Int {
        min(max(days, fewestWaitingDays), mostWaitingDays)
    }

    /// How large the diff's own text is, in points.
    ///
    /// The patch only. The file names above it and the tree beside it are
    /// chrome, and a reader who wants the code bigger does not want the
    /// furniture bigger with it.
    ///
    /// Clamped on the way in rather than trusted: this is read from
    /// preferences, which anything can write, and a size of zero would
    /// leave a diff that cannot be read at all.
    public var diffFontSize: Double {
        didSet {
            let clamped = Self.clampedFontSize(diffFontSize)
            if clamped != diffFontSize {
                diffFontSize = clamped
                return
            }
            store.set(diffFontSize, forKey: Key.diffFontSize)
        }
    }

    /// What the diff looked like before it could be changed, so leaving the
    /// setting alone leaves the app as it was.
    public static let defaultDiffFontSize: Double = 10
    public static let smallestDiffFontSize: Double = 8
    public static let largestDiffFontSize: Double = 20

    public static func clampedFontSize(_ size: Double) -> Double {
        min(max(size.rounded(), smallestDiffFontSize), largestDiffFontSize)
    }

    /// Whether the diff is read in one column or two.
    public var diffLayout: DiffLayout {
        didSet { store.set(diffLayout.rawValue, forKey: Key.diffLayout) }
    }

    /// The colours code is painted in.
    public var syntaxScheme: SyntaxScheme {
        didSet {
            store.set(syntaxScheme.rawValue, forKey: Key.syntaxScheme)
            SyntaxSchemeChoice.shared.scheme = syntaxScheme
        }
    }

    /// Whether the diff is read as one scroll or a file at a time.
    public var diffPaging: DiffPaging {
        didSet { store.set(diffPaging.rawValue, forKey: Key.diffPaging) }
    }

    /// How wide the file list beside the diff is, in points.
    ///
    /// Remembered, because it is a judgement about the paths in one
    /// person's repositories -- deeply nested Java wants more of it than a
    /// flat Go project -- and nobody wants to make that judgement twice.
    public var diffSidebarWidth: Double {
        didSet {
            let clamped = Self.clampedSidebarWidth(diffSidebarWidth)
            if clamped != diffSidebarWidth {
                diffSidebarWidth = clamped
                return
            }
            store.set(diffSidebarWidth, forKey: Key.diffSidebarWidth)
        }
    }

    public static let defaultDiffSidebarWidth: Double = 260
    public static let narrowestDiffSidebar: Double = 160
    public static let widestDiffSidebar: Double = 560

    /// How wide the strip of facts beside a review is, in points.
    ///
    /// Remembered for the same reason the file list's width is: how much
    /// of a window belongs to prose and how much to code is a judgement
    /// about one person's screen, and nobody wants to make it twice.
    public var diffInspectorWidth: Double {
        didSet {
            let clamped = Self.clampedInspectorWidth(diffInspectorWidth)
            if clamped != diffInspectorWidth {
                diffInspectorWidth = clamped
                return
            }
            store.set(diffInspectorWidth, forKey: Key.diffInspectorWidth)
        }
    }

    public static let defaultDiffInspectorWidth: Double = 266
    /// Narrow enough to be a column of facts, not so narrow that a
    /// heading breaks inside a word.
    public static let narrowestDiffInspector: Double = 200
    public static let widestDiffInspector: Double = 620

    /// Clamped on the way in as well as out: this is read from
    /// preferences, which anything can write, and a list of no width is a
    /// diff with no way back to its files.
    /// How wide the panel of linked issues and pull requests is, and how
    /// tall it was left.
    ///
    /// One size for all three places it opens from -- a list row, a detail
    /// pane and the diff -- because it is one panel answering one question,
    /// and a size set in front of a diff is a size meant for the panel.
    ///
    /// The height is optional and starts absent: until it is dragged, the
    /// panel is as tall as the cards it holds, which is right for a panel
    /// holding one. Once dragged it is whatever it was left at, because at
    /// that point the reader has said how much of the card they want to
    /// see at once.
    public var linkedPanelWidth: Double {
        didSet {
            let clamped = Self.clampedPanelWidth(linkedPanelWidth)
            if clamped != linkedPanelWidth {
                linkedPanelWidth = clamped
                return
            }
            store.set(linkedPanelWidth, forKey: Key.linkedPanelWidth)
        }
    }

    public var linkedPanelHeight: Double? {
        didSet {
            guard let height = linkedPanelHeight else {
                store.removeObject(forKey: Key.linkedPanelHeight)
                return
            }
            let clamped = Self.clampedPanelHeight(height)
            if clamped != height {
                linkedPanelHeight = clamped
                return
            }
            store.set(clamped, forKey: Key.linkedPanelHeight)
        }
    }

    public static let defaultLinkedPanelWidth: Double = 420
    public static let narrowestLinkedPanel: Double = 320
    public static let widestLinkedPanel: Double = 900
    public static let shortestLinkedPanel: Double = 160
    public static let tallestLinkedPanel: Double = 900

    public static func clampedPanelWidth(_ width: Double) -> Double {
        min(max(width.rounded(), narrowestLinkedPanel), widestLinkedPanel)
    }

    public static func clampedPanelHeight(_ height: Double) -> Double {
        min(max(height.rounded(), shortestLinkedPanel), tallestLinkedPanel)
    }

    public static func clampedSidebarWidth(_ width: Double) -> Double {
        min(max(width.rounded(), narrowestDiffSidebar), widestDiffSidebar)
    }

    public static func clampedInspectorWidth(_ width: Double) -> Double {
        min(max(width.rounded(), narrowestDiffInspector), widestDiffInspector)
    }

    /// Where a dragged edge puts a panel's width, before clamping.
    ///
    /// The sign is the whole of it, and it is easy to get backwards: a
    /// panel on the left grows as the pointer moves right, because the
    /// edge being dragged is its trailing one. A panel on the right grows
    /// as the pointer moves *left*, because the edge being dragged is its
    /// leading one.
    public static func draggedWidth(
        from start: Double, by translation: Double, onTrailingEdge: Bool
    ) -> Double {
        start + (onTrailingEdge ? -translation : translation)
    }

    /// Whether the diff carries the line numbers of both files.
    ///
    /// On by default: a number is how a diff is talked about with anybody
    /// else, and reading one without them means counting. Off for those who
    /// want the narrowest possible column, which on a laptop beside a
    /// browser is a real want.
    public var showsDiffLineNumbers: Bool {
        didSet { store.set(showsDiffLineNumbers, forKey: Key.showsDiffLineNumbers) }
    }

    /// Whether a diff says beside each line who wrote it.
    public var showsBlame: Bool {
        didSet { store.set(showsBlame, forKey: Key.showsBlame) }
    }

    /// Whether a diff leaves out lines whose only change is their
    /// indentation. Off to begin with: it hides something.
    public var hidesWhitespaceChanges: Bool {
        didSet { store.set(hidesWhitespaceChanges, forKey: Key.hidesWhitespaceChanges) }
    }

    /// The editor a line of a diff is opened in.
    public var editor: ExternalEditor {
        didSet { store.set(editor.rawValue, forKey: Key.editor) }
    }

    /// The folder this person keeps their own checkouts in, for the editor
    /// to look in first. Empty for the app's own copy of the pull request.
    public var checkoutsRoot: String {
        didSet { store.set(checkoutsRoot, forKey: Key.checkoutsRoot) }
    }

    /// Whether a review window shows what the pane shows -- the
    /// description, the conversation, the checks, the reviewers.
    ///
    /// Off to begin with. It is worth two hundred and sixty-six points of
    /// code, and the question it answers is asked a few times in a review
    /// rather than continuously; the diff is what the window is for.
    public var showsDiffInspector: Bool {
        didSet { store.set(showsDiffInspector, forKey: Key.showsDiffInspector) }
    }

    /// One press of Larger or Smaller.
    ///
    /// Clamping rather than refusing: a step at the end of the range should
    /// leave the size where it is, not leave the menu item dead. The item
    /// stays enabled, which is also how the system's own text-size items
    /// behave.
    public func changeDiffFontSize(by step: Double) {
        diffFontSize = Self.clampedFontSize(diffFontSize + step)
    }

    public func resetDiffFontSize() {
        diffFontSize = Self.defaultDiffFontSize
    }

    /// Whether a section that covers a single repository drops its
    /// repository row.
    ///
    /// The row would say what "All" above it has already said, and the
    /// sidebar pays a line per section for it -- which is what makes it
    /// worth a setting for the people whose lists live in one repository.
    public var hidesSingleRepository: Bool {
        didSet { store.set(hidesSingleRepository, forKey: Key.hidesSingleRepository) }
    }

    /// The lists in the sidebar, in the order they appear there.
    ///
    /// Seeded on first launch with what the app used to hard-code, under
    /// fixed ids, so the settings written before lists were editable --
    /// which of them the menu bar counts, how each was sorted and grouped --
    /// carry over to them.
    public var savedLists: [SavedList] {
        didSet { store.set(Self.encode(savedLists), forKey: Key.savedLists) }
    }

    /// Which of the lists appear in the menu bar, the popover and
    /// the window. Everything is shown until it is switched off.
    public var listVisibility: ListVisibility {
        didSet { store.set(listVisibility.storedKeys, forKey: Key.hiddenLists) }
    }

    /// The lists, and the mentions, that speak up when something happens
    /// in them. None until somebody asks: an app that starts sending
    /// notifications by itself is one that gets switched off whole.
    public var notifiedLists: Set<String> {
        didSet { store.set(notifiedLists.sorted(), forKey: Key.notifiedLists) }
    }

    /// Notification reasons that count towards the mention badge.
    public var notificationReasons: Set<NotificationReason> {
        didSet {
            store.set(notificationReasons.map(\.rawValue), forKey: Key.notificationReasons)
        }
    }

    /// Repository the dashboard charts. Empty until one is chosen.
    public var dashboardRepository: String {
        didSet { store.set(dashboardRepository, forKey: Key.dashboardRepository) }
    }

    /// Whether the dashboard charts authors or reviewers.
    public var dashboardGrouping: DashboardGrouping {
        didSet { store.set(dashboardGrouping.rawValue, forKey: Key.dashboardGrouping) }
    }

    /// Whether the trend charts are drawn per week or per month.
    /// How far back the reviewer figures reach.
    public var reviewerStatsPeriod: ReviewerStatsPeriod {
        didSet { store.set(reviewerStatsPeriod.rawValue, forKey: Key.reviewerStatsPeriod) }
    }

    public var trendResolution: TrendResolution {
        didSet { store.set(trendResolution.rawValue, forKey: Key.trendResolution) }
    }

    /// Whether pull requests opened by bots count towards the trends.
    /// Off by default: renovate and its kind are handled differently from
    /// people's pull requests and would dominate both counts and durations.
    public var trendsIncludeBots: Bool {
        didSet { store.set(trendsIncludeBots, forKey: Key.trendsIncludeBots) }
    }

    /// Whether the commenter ranking covers your own pull requests or the
    /// whole dashboard repository.
    public var commenterScope: CommenterScope {
        didSet { store.set(commenterScope.rawValue, forKey: Key.commenterScope) }
    }

    public var launchAtLogin: Bool {
        didSet { store.set(launchAtLogin, forKey: Key.launchAtLogin) }
    }

    /// The newest version whose changelog has been read here.
    ///
    /// Stored rather than inferred from the bundle's own version: what
    /// matters is what this reader has seen, and an update installed while
    /// the app was not running still has to announce itself afterwards.
    public var seenChangelogVersion: String? {
        didSet { store.set(seenChangelogVersion, forKey: Key.seenChangelogVersion) }
    }

    /// The version to point at, or nothing.
    public var unseenChangelogVersion: String? {
        Changelog.unseen(shipped: Changelog.shipped, seen: seenChangelogVersion)
    }

    /// Whether to ask GitHub once a day for a newer release of this app.
    public var checksForUpdates: Bool {
        didSet { store.set(checksForUpdates, forKey: Key.checksForUpdates) }
    }

    /// When GitHub last answered that, and what it said. Both kept, so that
    /// starting the app again neither asks again nor forgets the answer.
    public var lastUpdateCheck: Date? {
        didSet { store.set(lastUpdateCheck, forKey: Key.lastUpdateCheck) }
    }

    public var latestVersion: String? {
        didSet { store.set(latestVersion, forKey: Key.latestVersion) }
    }

    /// The version not to be pointed at any more. The one after it is.
    public var skippedVersion: String? {
        didSet { store.set(skippedVersion, forKey: Key.skippedVersion) }
    }

    /// The version to update to, or nothing.
    public func availableUpdate(running: String? = AppVersion.running) -> String? {
        guard
            checksForUpdates, let latestVersion, let running,
            latestVersion != skippedVersion,
            AppVersion.isNewer(latestVersion, than: running)
        else { return nil }
        return latestVersion
    }

    /// What the mentions are called and which icon they wear.
    ///
    /// They are not a saved list -- they come from the notifications API
    /// rather than a search -- but they sit among the lists everywhere they
    /// appear, and there is no reason for the one entry nobody can label to
    /// be the one the app named itself.
    public var mentionsTitle: String {
        didSet { store.set(mentionsTitle, forKey: Key.mentionsTitle) }
    }

    public var mentionsSymbol: String {
        didSet { store.set(mentionsSymbol, forKey: Key.mentionsSymbol) }
    }

    /// Where the mentions sit among the lists.
    ///
    /// Stored as a position rather than as an entry in the list array: they
    /// are not a list, and giving them a fake one would mean every piece of
    /// code that reads a list having to ask whether this one is real. Out of
    /// range means last, which is where they start.
    public var mentionsPosition: Int {
        didSet { store.set(mentionsPosition, forKey: Key.mentionsPosition) }
    }

    /// The mentions' grouping. Not part of a list: they are not a search,
    /// and they group by the kind of thing a notification is about.
    public var notificationGrouping: ListGrouping {
        didSet { store.set(notificationGrouping.rawValue, forKey: Key.notificationGrouping) }
    }

    /// What a full review is told to look for, beyond the shape of its
    /// answer. Empty means the default, so clearing the box is a way back
    /// rather than a way to send a diff with no instructions.
    public var fullReviewBrief: String {
        didSet { store.set(fullReviewBrief, forKey: Key.fullReviewBrief) }
    }

    /// The pull requests put off, by id. See `PutOff`.
    public var putOff: [String: PutOff] {
        didSet { store.set(try? JSONEncoder().encode(putOff), forKey: Key.putOff) }
    }

    /// What a full review is told besides, by "owner/name".
    public var repositoryBriefs: [String: String] {
        didSet { store.set(repositoryBriefs, forKey: Key.repositoryBriefs) }
    }

    /// How the reviewer writes, learned from their own reviews and added
    /// to a full review's prompt after the brief. Empty means none: the
    /// brief alone is used. See `VoiceProfile`.
    public var fullReviewVoice: String {
        didSet { store.set(fullReviewVoice, forKey: Key.fullReviewVoice) }
    }

    /// When the voice was last learned, and from how many reviews -- said
    /// beside it, so a profile from a year ago is not mistaken for one
    /// from last week.
    public var fullReviewVoiceLearned: Date? {
        didSet { store.set(fullReviewVoiceLearned, forKey: Key.fullReviewVoiceLearned) }
    }

    public var fullReviewVoiceReviews: Int {
        didSet { store.set(fullReviewVoiceReviews, forKey: Key.fullReviewVoiceReviews) }
    }

    /// The folder the app keeps its own clones in, for a full review to
    /// check pull requests out of. Empty means the default under
    /// Application Support -- see `RepositoryClones.root(from:)`.
    public var fullReviewRoot: String {
        didSet { store.set(fullReviewRoot, forKey: Key.fullReviewRoot) }
    }

    private let store: UserDefaults

    public init(store: UserDefaults = .standard) {
        self.store = store
        fullReviewBrief = store.string(forKey: Key.fullReviewBrief) ?? FullReview.defaultBrief
        putOff = store.data(forKey: Key.putOff)
            .flatMap { try? JSONDecoder().decode([String: PutOff].self, from: $0) } ?? [:]
        repositoryBriefs = store.dictionary(forKey: Key.repositoryBriefs) as? [String: String] ?? [:]
        fullReviewRoot = store.string(forKey: Key.fullReviewRoot) ?? ""
        fullReviewVoice = store.string(forKey: Key.fullReviewVoice) ?? ""
        fullReviewVoiceLearned = store.object(forKey: Key.fullReviewVoiceLearned) as? Date
        fullReviewVoiceReviews = store.integer(forKey: Key.fullReviewVoiceReviews)
        // What the first pass kept, gone with it: the brief it asked with,
        // and the folder it read whatever branch was checked out in.
        store.removeObject(forKey: Key.firstPassBrief)
        store.removeObject(forKey: Key.firstPassCheckouts)
        statusBarStyle =
            (store.string(forKey: Key.statusBarStyle).flatMap(StatusBarStyle.init(rawValue:))) ?? .separate
        let saved = store.double(forKey: Key.refreshInterval)
        storedRefreshInterval = saved > 0 ? max(Self.minimumRefreshInterval, saved) : 300
        repositoryFilters = store.stringArray(forKey: Key.repositoryFilters) ?? []
        // bool(forKey:) rather than object(forKey:): there is nothing to
        // tell apart here -- unset and off both mean the rows stay.
        hidesSingleRepository = store.bool(forKey: Key.hidesSingleRepository)
        agingDays = Self.clampedDays(store.object(forKey: Key.agingDays) as? Int ?? 3)
        overdueDays = Self.clampedDays(store.object(forKey: Key.overdueDays) as? Int ?? 7)
        // Unified unless asked otherwise: it is the narrower of the two and
        // what the app has always shown.
        diffLayout = DiffLayout(rawValue: store.string(forKey: Key.diffLayout) ?? "") ?? .unified
        diffPaging = DiffPaging(rawValue: store.string(forKey: Key.diffPaging) ?? "") ?? .scroll
        let scheme = SyntaxScheme(rawValue: store.string(forKey: Key.syntaxScheme) ?? "") ?? .standard
        syntaxScheme = scheme
        SyntaxSchemeChoice.shared.scheme = scheme
        linkedPanelWidth = Self.clampedPanelWidth(
            store.object(forKey: Key.linkedPanelWidth) as? Double
                ?? Self.defaultLinkedPanelWidth
        )
        linkedPanelHeight = (store.object(forKey: Key.linkedPanelHeight) as? Double)
            .map(Self.clampedPanelHeight)
        diffSidebarWidth = Self.clampedSidebarWidth(
            store.object(forKey: Key.diffSidebarWidth) as? Double
                ?? Self.defaultDiffSidebarWidth
        )
        diffInspectorWidth = Self.clampedInspectorWidth(
            store.object(forKey: Key.diffInspectorWidth) as? Double
                ?? Self.defaultDiffInspectorWidth
        )
        // Absent means on rather than off: a fresh install should show
        // them, and `as? Bool` on a missing key is nil, not false.
        showsDiffLineNumbers = store.object(forKey: Key.showsDiffLineNumbers) as? Bool ?? true
        showsBlame = store.object(forKey: Key.showsBlame) as? Bool ?? false
        hidesWhitespaceChanges = store.object(forKey: Key.hidesWhitespaceChanges) as? Bool ?? false
        editor = store.string(forKey: Key.editor).flatMap(ExternalEditor.init(rawValue:)) ?? .system
        checkoutsRoot = store.string(forKey: Key.checkoutsRoot) ?? ""
        showsDiffInspector = store.object(forKey: Key.showsDiffInspector) as? Bool ?? false
        diffFontSize = Self.clampedFontSize(
            store.object(forKey: Key.diffFontSize) as? Double ?? Self.defaultDiffFontSize
        )
        if let raw = store.stringArray(forKey: Key.notificationReasons) {
            notificationReasons = Set(raw.map(NotificationReason.init(apiValue:)))
        } else {
            notificationReasons = [.mention, .teamMention]
        }
        notifiedLists = Set(store.stringArray(forKey: Key.notifiedLists) ?? [])
        listVisibility = ListVisibility(
            storedKeys: store.stringArray(forKey: Key.hiddenLists) ?? []
        )
        let storedGrouping =
            (store.string(forKey: Key.listGrouping).flatMap(ListGrouping.init(rawValue:))) ?? .flat
        savedLists = Self.withoutTeamPlaceholder(
            Self.decode(store.data(forKey: Key.savedLists))
        ) ?? SavedList.seeds(
            grouping: storedGrouping,
            issueSettings: (
                (store.string(forKey: Key.issueGrouping).flatMap(ListGrouping.init(rawValue:))) ?? .flat,
                (store.string(forKey: Key.issueSort).flatMap(ListSort.init(rawValue:))) ?? .updated,
                Set(store.stringArray(forKey: Key.hiddenIssueTypes) ?? [])
            )
        )
        dashboardRepository = store.string(forKey: Key.dashboardRepository) ?? ""
        dashboardGrouping =
            (store.string(forKey: Key.dashboardGrouping).flatMap(DashboardGrouping.init(rawValue:))) ?? .author
        reviewerStatsPeriod =
            (store.string(forKey: Key.reviewerStatsPeriod)
                .flatMap(ReviewerStatsPeriod.init(rawValue:))) ?? .quarter
        launchAtLogin = store.object(forKey: Key.launchAtLogin) as? Bool ?? false
        notificationGrouping =
            (store.string(forKey: Key.notificationGrouping).flatMap(ListGrouping.init(rawValue:))) ?? .flat
        mentionsPosition = store.object(forKey: Key.mentionsPosition) as? Int ?? .max
        mentionsTitle = store.string(forKey: Key.mentionsTitle) ?? "Mentions"
        mentionsSymbol = store.string(forKey: Key.mentionsSymbol)
            ?? StatusBarTitleBuilder.mentionSymbol
        trendResolution =
            (store.string(forKey: Key.trendResolution).flatMap(TrendResolution.init(rawValue:))) ?? .weekly
        trendsIncludeBots = store.object(forKey: Key.trendsIncludeBots) as? Bool ?? false
        commenterScope =
            (store.string(forKey: Key.commenterScope).flatMap(CommenterScope.init(rawValue:))) ?? .mine
        seenChangelogVersion = store.string(forKey: Key.seenChangelogVersion)
        checksForUpdates = store.object(forKey: Key.checksForUpdates) as? Bool ?? true
        lastUpdateCheck = store.object(forKey: Key.lastUpdateCheck) as? Date
        latestVersion = store.string(forKey: Key.latestVersion)
        skippedVersion = store.string(forKey: Key.skippedVersion)

        // Drafts used to be one switch for the whole app and are a property
        // of a list now. Hand the old value to the lists that can hold
        // drafts, once, and drop the key so this cannot run twice.
        if let wasIncluded = store.object(forKey: Key.includeDrafts) as? Bool {
            if wasIncluded {
                savedLists = savedLists.map { list in
                    guard list.content == .pullRequests else { return list }
                    var carried = list
                    carried.includeDrafts = true
                    return carried
                }
                store.set(Self.encode(savedLists), forKey: Key.savedLists)
            }
            store.removeObject(forKey: Key.includeDrafts)
        }
    }

    // MARK: - Lists

    /// Everything the sidebar shows, in the order it shows it.
    public var entries: [SidebarEntry] {
        var entries = savedLists.map(SidebarEntry.list)
        entries.insert(.mentions, at: min(max(0, mentionsPosition), entries.count))
        return entries
    }

    /// Reorders them, whichever of them was dragged.
    ///
    /// The lists keep their array and the mentions keep their index: moving
    /// either writes both back, so there is one order and it cannot come
    /// apart.
    public func moveEntries(fromOffsets offsets: IndexSet, toOffset destination: Int) {
        var moved = entries
        moved.move(fromOffsets: offsets, toOffset: destination)
        savedLists = moved.compactMap(\.list)
        mentionsPosition = moved.firstIndex(where: \.isMentions) ?? savedLists.count
    }

    /// Replaces one list, by id. The array is rewritten wholesale so the
    /// stored value stays a single document.
    public func update(_ list: SavedList) {
        guard let index = savedLists.firstIndex(where: { $0.id == list.id }) else { return }
        savedLists[index] = list
    }

    public func list(withID id: String) -> SavedList? {
        savedLists.first { $0.id == id }
    }

    /// Drops the line that used to be expanded into one search per team.
    ///
    /// `review-requested:` covers the teams one is on -- GitHub resolves the
    /// membership itself -- so the second line was asking twice. It is
    /// removed rather than left in place because nothing expands `@myteams`
    /// any more, and a line with a placeholder still in it is a search that
    /// can only fail.
    nonisolated static func withoutTeamPlaceholder(_ lists: [SavedList]?) -> [SavedList]? {
        guard let lists else { return nil }
        return lists.map { list in
            let kept = list.queryLines.filter { !$0.contains("@myteams") }
            guard kept.count != list.queryLines.count else { return list }
            var updated = list
            updated.query = kept.joined(separator: "\n")
            return updated
        }
    }

    nonisolated static func encode(_ lists: [SavedList]) -> Data {
        (try? JSONEncoder().encode(lists)) ?? Data()
    }

    nonisolated static func decode(_ data: Data?) -> [SavedList]? {
        guard let data, !data.isEmpty else { return nil }
        return try? JSONDecoder().decode([SavedList].self, from: data)
    }

    private enum Key {
        static let firstPassBrief = "firstPassBrief"
        static let firstPassCheckouts = "firstPassCheckouts"
        static let fullReviewBrief = "fullReviewBrief"
        static let notifiedLists = "notifiedLists"
        static let repositoryBriefs = "repositoryBriefs"
        static let putOff = "putOff"
        static let fullReviewRoot = "fullReviewRoot"
        static let fullReviewVoice = "fullReviewVoice"
        static let fullReviewVoiceLearned = "fullReviewVoiceLearned"
        static let fullReviewVoiceReviews = "fullReviewVoiceReviews"
        static let statusBarStyle = "statusBarStyle"
        static let refreshInterval = "refreshInterval"
        static let repositoryFilters = "repositoryFilters"
        // Read once, to hand the old app-wide drafts switch to the lists;
        // removed from the store as soon as it has been.
        static let includeDrafts = "includeDrafts"
        static let hidesSingleRepository = "hidesSingleRepository"
        static let agingDays = "agingDays"
        static let overdueDays = "overdueDays"
        static let diffFontSize = "diffFontSize"
        static let showsDiffLineNumbers = "showsDiffLineNumbers"
        static let showsBlame = "showsBlame"
        static let hidesWhitespaceChanges = "hidesWhitespaceChanges"
        static let editor = "editor"
        static let checkoutsRoot = "checkoutsRoot"
        static let showsDiffInspector = "showsDiffInspector"
        static let diffLayout = "diffLayout"
        static let syntaxScheme = "syntaxScheme"
        static let diffPaging = "diffPaging"
        static let diffSidebarWidth = "diffSidebarWidth"
        static let diffInspectorWidth = "diffInspectorWidth"
        static let linkedPanelWidth = "linkedPanelWidth"
        static let linkedPanelHeight = "linkedPanelHeight"
        static let notificationReasons = "notificationReasons"
        static let hiddenLists = "hiddenLists"
        static let savedLists = "savedLists"
        static let dashboardRepository = "dashboardRepository"
        static let dashboardGrouping = "dashboardGrouping"
        static let reviewerStatsPeriod = "reviewerStatsPeriod"
        static let launchAtLogin = "launchAtLogin"
        // Read once, to seed the lists on the first launch after they
        // became editable; never written again.
        static let listGrouping = "listGrouping"
        static let notificationGrouping = "notificationGrouping"
        static let mentionsPosition = "mentionsPosition"
        static let mentionsTitle = "mentionsTitle"
        static let mentionsSymbol = "mentionsSymbol"
        static let pullRequestSort = "pullRequestSort"
        static let issueGrouping = "issueGrouping"
        static let issueSort = "issueSort"
        static let hiddenIssueTypes = "hiddenIssueTypes"
        static let trendResolution = "trendResolution"
        static let trendsIncludeBots = "trendsIncludeBots"
        static let commenterScope = "commenterScope"
        static let seenChangelogVersion = "seenChangelogVersion"
        static let checksForUpdates = "checksForUpdates"
        static let lastUpdateCheck = "lastUpdateCheck"
        static let latestVersion = "latestVersion"
        static let skippedVersion = "skippedVersion"
    }
}
