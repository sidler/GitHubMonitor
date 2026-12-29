import SwiftUI

/// The sidebar column.
///
/// Hosted in its own `NSSplitViewItem` so AppKit treats it as a real sidebar.
/// That is what lines the toolbar's own split up with the divider below it — a
/// SwiftUI `NavigationSplitView` inside a plain hosting view leaves the two a
/// few points apart.
struct SidebarColumn: View {
    @Bindable var state: AppState

    var body: some View {
        List(selection: $state.sidebarSelection) {
            // One section per entry, in the order they are kept in settings.
            // Nothing here knows what a list is about any more: the title,
            // the icon and the searches all come from the list -- and the
            // mentions are one of the entries rather than a fixed last one.
            ForEach(state.settings.entries) { entry in
                if shown(entry.id) {
                    switch entry {
                    case .list(let list):
                        Section(list.title) {
                            allRow(for: list)
                            .badge(state.count(of: list))
                            .tag(SidebarSelection.list(id: list.id, repository: nil))

                            ForEach(repositoryRows(state.repositories(in: list))) { repository in
                                repositoryRow(repository)
                                    .tag(SidebarSelection.list(
                                        id: list.id, repository: repository.repository
                                    ))
                            }
                        }
                    case .mentions:
                        Section(state.settings.mentionsTitle) {
                            Label("All", systemImage: state.settings.mentionsSymbol)
                                .badge(state.visibleNotifications.count)
                                .tag(SidebarSelection.mentions(repository: nil))

                            ForEach(repositoryRows(state.notificationRepositories)) { repository in
                                repositoryRow(repository)
                                    .tag(SidebarSelection.mentions(
                                        repository: repository.repository
                                    ))
                            }
                        }
                    }
                }
            }

            Section("Analysis") {
                Label("Workload", systemImage: "chart.bar")
                    .tag(SidebarSelection.dashboard)
                Label("Trends", systemImage: "chart.xyaxis.line")
                    .tag(SidebarSelection.trends)
                Label("My Trends", systemImage: "person.crop.circle.badge.clock")
                    .tag(SidebarSelection.myTrends)
            }
        }
        .listStyle(.sidebar)
        // Settings sits on the window's bottom edge rather than at the end
        // of the list, where a new section would keep pushing it around.
        // The same bar as the other columns use, so the three bottom edges
        // stay one line.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            BottomBar {
                Button {
                    state.sidebarSelection = .settings
                } label: {
                    Label("Settings", systemImage: "gearshape")
                        .labelStyle(.titleAndIcon)
                }
                .buttonStyle(.accessoryBar)
                // The button cannot carry the list's selection highlight, so
                // it says which view is open in its own colour.
                .foregroundStyle(isSettingsOpen ? Color.accentColor : Color(nsColor: .labelColor))
                .help("Lists, token, filters and everything else")
            }
        }
    }

    private var isSettingsOpen: Bool {
        state.sidebarSelection == .settings
    }

    private func shown(_ key: String) -> Bool {
        state.settings.listVisibility.isShown(key, in: .window)
    }

    /// The row that stands for a whole list, rather than one of its
    /// repositories.
    ///
    /// Coloured only when the list is complaining. It used to be pinned
    /// to `labelColor` the rest of the time, which is a concrete colour
    /// and therefore survives being selected -- so the one row somebody
    /// had clicked stayed near-black on the blue, with its symbol robbed
    /// of the accent the rows under it kept. The same trap the review
    /// and link colours carry warnings about, taken from the other end:
    /// there a hierarchical style was resolved to white where it should
    /// not have been, here a concrete one refused to be.
    ///
    /// Saying nothing is what lets the sidebar do what it does to every
    /// other row.
    @ViewBuilder
    private func allRow(for list: SavedList) -> some View {
        if state.listFailures[list.id] == nil {
            Label("All", systemImage: list.symbol)
        } else {
            // Marked here as well as on the list itself: this is where
            // somebody looks to find out which of their lists is the one
            // complaining.
            Label("All", systemImage: "exclamationmark.triangle")
                .foregroundStyle(Ink.orange)
        }
    }

    private func repositoryRows(_ repositories: [SidebarRepository]) -> [SidebarRepository] {
        SidebarRepository.rows(
            repositories, collapsingSingle: state.settings.hidesSingleRepository
        )
    }

    private func repositoryRow(_ entry: SidebarRepository) -> some View {
        Label {
            // The owner is the same for most rows; the repository name is
            // what distinguishes them, so it gets the room.
            Text(entry.repository.split(separator: "/").last.map(String.init) ?? entry.repository)
                .help(entry.repository)
        } icon: {
            Image(systemName: "book.closed")
        }
        .badge(entry.count)
    }
}

/// The content column: whichever list the sidebar points at, with the status
/// bar along its bottom edge so it stops at the sidebar, as Finder's does.
struct ContentColumn: View {
    @Bindable var state: AppState
    let controller: RefreshController

    var body: some View {
        // The band's height is read from the safe area rather than measured
        // by the window controller: a compact toolbar is as tall as whatever
        // the current list puts in it, so a height pushed in from outside
        // described the view before last until the window was resized.
        list
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            // Carry the content's own background up behind the toolbar.
            // Without it the title bar band is one uniform colour across
            // both columns and the divider only starts below it; Notes
            // and Finder run the content background to the top so the
            // divider is continuous.
            .background {
                Color(nsColor: .textBackgroundColor).ignoresSafeArea()
            }
            .overlay(alignment: .top) {
                // The reader sits inside the overlay, not around the
                // column. Around the column it put the whole thing --
                // list and band together -- tens of points to the right
                // of where the split view had placed it, further with
                // every drag, while reporting the correct size and no
                // inset of its own. An overlay is off the layout path,
                // so the list is measured by the split view and nothing
                // else, and the band still gets the one number it needs.
                GeometryReader { proxy in
                    titleBarBand(
                        height: proxy.safeAreaInsets.top,
                        width: proxy.size.width
                    )
                }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                BottomBar { statusBar }
            }
    }

    @ViewBuilder
    private var list: some View {
        switch state.sidebarSelection {
        case .list(let id, _):
            if let list = state.list(withID: id) {
                switch list.content {
                case .pullRequests: pullRequestList(list)
                case .issues: issueList(list)
                }
            } else {
                ContentUnavailableView(
                    "This list is gone",
                    systemImage: "questionmark.folder",
                    description: Text("It was deleted in settings.")
                )
            }
        case .mentions: mentionList
        case .dashboard: DashboardView(state: state, controller: controller)
        case .trends: TrendsView(state: state, controller: controller)
        case .myTrends: MyTrendsView(state: state, controller: controller)
        case .settings: SettingsView(state: state, controller: controller)
        }
    }

    /// The strip the rows scroll behind. Clear while the list sits at its top
    /// — nothing is passing behind it — and a thin material once it scrolls,
    /// so rows do not collide with the title.
    ///
    /// Drawn by hand although the system has `scrollEdgeEffectStyle`: that
    /// modifier does not reach a SwiftUI `List` on macOS, which is an
    /// NSTableView inside an NSScrollView — the same reason
    /// `onScrollGeometryChange` never fires for one. It was tried; the rows
    /// scrolled straight through the toolbar.
    private func titleBarBand(height: CGFloat, width: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            Rectangle()
                .fill(state.isContentScrolled ? AnyShapeStyle(.ultraThinMaterial) : AnyShapeStyle(.clear))
                .animation(.easeOut(duration: 0.15), value: state.isContentScrolled)

            // Not while a tab bar is up. The band is as tall as the whole
            // inset above the content, and a tab bar is part of that
            // inset -- so a title centred in it lands behind the bar
            // rather than above it. The tab already carries the same
            // words, which is why there is nothing to move it to: with
            // tabs, the tab is the title.
            if !state.isTabBarVisible {
                windowTitle
                    .frame(maxWidth: max(80, width - reservedForControls), alignment: .leading)
                    .padding(.leading, titleInset)
            }
        }
        .frame(height: height)
        .ignoresSafeArea(edges: .top)
        // The whole band, title included: a view that takes a click in the
        // title bar is a place the window cannot be dragged from, which is
        // what the native title itself was doing here.
        .allowsHitTesting(false)
    }

    /// The window's title, drawn where AppKit would have drawn it.
    private var windowTitle: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(state.selectionTitle)
                .font(.system(size: 13, weight: .semibold))
            if !state.selectionSubtitle.isEmpty {
                Text(state.selectionSubtitle)
                    .font(.system(size: 10))
                    .foregroundStyle(.secondary)
            }
        }
        .lineLimit(1)
        .truncationMode(.tail)
    }

    /// Where the title starts. Off the column's own edge normally; clear of
    /// the traffic lights and the sidebar button once the sidebar is
    /// collapsed and the column begins at the window's edge.
    private var titleInset: CGFloat {
        state.isSidebarCollapsed ? 140 : 16
    }

    /// Room kept free on the right for the toolbar's controls, which float
    /// over this band. A margin on top of their measured width, since the
    /// system sets them in from the window's edge.
    private var reservedForControls: CGFloat {
        state.toolbarControlsWidth + 40
    }

    // MARK: - Lists

    /// What GitHub said about a list it would not run.
    ///
    /// Above the rows rather than in place of them: a list that failed may
    /// still be showing what the last good refresh brought back, and
    /// replacing that with an error would throw away the only thing on
    /// screen worth reading.
    @ViewBuilder
    private func failureBanner(_ list: SavedList) -> some View {
        if let message = state.listFailures[list.id] {
            HStack(alignment: .firstTextBaseline, spacing: 7) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(Ink.orange)
                VStack(alignment: .leading, spacing: 2) {
                    Text("GitHub would not run this list's search")
                        .font(.callout.weight(.medium))
                    Text(message)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                }
                Spacer(minLength: 8)
                Button("Edit the list\u{2026}") {
                    state.selectedSettingsTab = .lists
                    state.sidebarSelection = .settings
                }
                .buttonStyle(.accessoryBar)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.12))
            Divider()
        }
    }

    /// The box over a list, for finding a title in it.
    ///
    /// Over the rows rather than in the toolbar: the toolbar is shared by
    /// every selection in the sidebar, and a search field standing there
    /// in front of the settings would be a field over nothing.
    /// Narrow and at the trailing edge, not a band across the window:
    /// full width it read as the first thing on the list rather than a
    /// way of narrowing one, which over fifty rows is the wrong order.
    private var filterBar: some View {
        HStack(spacing: 0) {
            Spacer(minLength: 0)
            FilterField(prompt: "Filter by title", text: $state.titleFilter)
                .frame(width: 220)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    /// Why a list has nothing in it, which is not always the same reason
    /// -- and the filter is the one reason somebody can undo on the spot.
    private func emptyReason(_ otherwise: String) -> String {
        TextFilter.query(state.titleFilter) == nil
            ? otherwise : "No title here matches what you typed."
    }

    private func pullRequestList(_ list: SavedList) -> some View {
        let items = state.shownPullRequests(in: list)
        return VStack(spacing: 0) {
        failureBanner(list)
        filterBar
        GroupedList(
            items: items,
            grouping: list.grouping,
            repository: \.repository,
            selection: $state.inspectedPullRequestID,
            marks: $state.markedPullRequestIDs,
            unshown: state.unshown(in: list)
        ) { item in
            PullRequestRow(
                item: item,
                sort: list.sort,
                aging: (state.settings.agingDays, state.settings.overdueDays),
                inspect: { controller.inspect(item) },
                review: { controller.openReviews(for: [item.id]) },
                linked: LinkedPanelContext(state: state, controller: controller),
                labelFiltering: state.labelFiltering
            )
            .padding(.vertical, rowPadding)
            .contextMenu { reviewMenu(for: item) }
        }
        // Escape puts the detail pane away, as it does everywhere else.
        .onExitCommand { controller.closeInspector() }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(
                    "Nothing in “\(list.title)”",
                    systemImage: list.symbol,
                    description: Text(emptyReason(
                        state.selectedDraftCount > 0 && !list.includeDrafts
                            ? "Only drafts match; switch them on above to see them."
                            : state.selectedPutOff(in: list).isEmpty
                                ? "No pull request matches this list's search."
                                : "Everything here has been put off."
                    ))
                )
            }
        }
        PutOffBar(state: state, controller: controller, list: list)
            .id(list.id)
        }
    }

    private func issueList(_ list: SavedList) -> some View {
        let items = state.shownIssues(in: list)
        return VStack(spacing: 0) {
        failureBanner(list)
        filterBar
        GroupedList(
            items: items,
            grouping: list.grouping,
            repository: \.repository,
            type: \.typeName,
            project: \.projectName,
            selection: $state.inspectedIssueID,
            unshown: state.unshown(in: list)
        ) { item in
            IssueRow(
                item: item,
                sort: list.sort,
                inspect: { controller.inspect(item) },
                linked: LinkedPanelContext(state: state, controller: controller),
                labelFiltering: state.labelFiltering
            )
            .padding(.vertical, rowPadding)
        }
        .onExitCommand { controller.closeInspector() }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(
                    "Nothing in “\(list.title)”",
                    systemImage: list.symbol,
                    description: Text(emptyReason(
                        state.hiddenIssueCount > 0
                            ? "Every issue here is of a type switched off above."
                            : "No issue matches this list's search."
                    ))
                )
            }
        }
        }
    }

    private var mentionList: some View {
        let items = state.selectedNotifications
        return GroupedList(
            items: items,
            grouping: state.settings.notificationGrouping,
            repository: \.repository,
            type: \.subjectTypeLabel,
            selection: $state.inspectedNotificationID
        ) { item in
            NotificationRow(
                item: item,
                preview: state.previews[item.id],
                isExpanded: state.inspectedNotificationID == item.id,
                // The message goes into the detail pane here; expanding the
                // row in place would push the rest of the list down.
                inlinePreview: false,
                viewer: state.viewer?.login,
                toggle: { controller.inspect(item) },
                markRead: { Task { await controller.markRead(item) } },
                markDone: { Task { await controller.markDone(item) } },
                unsubscribe: { Task { await controller.unsubscribe(item) } }
            )
            .padding(.vertical, rowPadding)
        }
        .onExitCommand { controller.closeInspector() }
        // A list cut short says so. The walk down the notification stream
        // is capped, and a cap reached without a word is a list that looks
        // complete and is not.
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let note = state.notificationsTruncation {
                HStack(alignment: .firstTextBaseline, spacing: 5) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(note)
                    Spacer(minLength: 0)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 14)
                .padding(.vertical, 6)
                .background(.bar)
            }
        }
        .overlay {
            if items.isEmpty {
                ContentUnavailableView(
                    "No unread mentions",
                    systemImage: state.settings.mentionsSymbol,
                    description: Text(
                        state.notifications.isEmpty
                            ? "Nobody has mentioned you recently."
                            : "Unread notifications exist, but none match the reasons selected in settings."
                    )
                )
            }
        }
    }


    /// What a right-click on a pull request row offers.
    ///
    /// Acting on the selection when the row is part of it, and on the row
    /// alone when it is not -- which is what every list on this system
    /// does. A right-click on an unselected row is a question about that
    /// row, not about whatever happened to be selected before.
    @ViewBuilder
    private func reviewMenu(for item: PullRequestItem) -> some View {
        let wanted = state.markedPullRequestIDs.contains(item.id)
            ? state.orderedMarkedPullRequestIDs
            : [item.id]

        Button(
            wanted.count > 1 ? "Review \(wanted.count) Pull Requests" : "Review"
        ) {
            controller.openReviews(for: wanted)
        }
        Menu(wanted.count > 1 ? "Put Off \(wanted.count) Pull Requests" : "Put Off") {
            ForEach(PutOff.Choice.allCases, id: \.self) { choice in
                Button(choice.label) { controller.putOff(wanted, choice) }
                    .disabled(choice.putOff(item) == nil)
            }
        }
        Divider()
        Button("Open on GitHub") { NSWorkspace.shared.open(item.url) }
    }

    // MARK: - Status bar

    private func budgetHelp(_ budget: RateBudget) -> String {
        let reset = budget.resetAt.map { ", restored at \(RelativeTime.clock($0))" } ?? ""
        return "\(budget.remaining) of GitHub's \(budget.limit) hourly points left\(reset)"
    }

    /// The symbols the rows on screen are using. Empty for the lists that
    /// have none, which is what keeps the bar quiet elsewhere.
    private var legendSymbols: [LegendSymbol] {
        guard let list = state.selectedList else { return [] }
        switch list.content {
        case .pullRequests: return PullRequestLegend.symbols(for: state.legendBase(in: list))
        case .issues: return IssueLegend.symbols(for: state.issueLegendBase(in: list))
        }
    }

    /// Finder-style status bar: the totals, the legend for the list on
    /// screen, and when it was last checked.
    /// What the button promises, which depends on what it can keep: a
    /// list standing on several searches opens as the first of them,
    /// because GitHub's search cannot express their union.
    private var openHelp: String {
        guard case .list = state.sidebarSelection, let list = state.selectedList else {
            return "Open notifications on GitHub"
        }
        let count = GitHubSearchLink.searchCount(
            for: list, repositoryFilters: state.settings.repositoryFilters
        )
        if count > 1 {
            return "Open the first of this list's \(count) searches on GitHub"
        }
        return state.sidebarSelection.repository.map {
            "Open this list on GitHub, narrowed to \($0)"
        } ?? "Open this list on GitHub"
    }

    /// What the review button promises, which is a count or an
    /// explanation of why it is grey.
    private func reviewHelp(_ count: Int) -> String {
        switch count {
        case 0: "Select a pull request to review it"
        case 1: "Open this pull request for review"
        case let many: "Open \(many) pull requests for review, one tab each"
        }
    }

    private var statusBar: some View {
        HStack(spacing: 12) {
            // The same switches as the sidebar: a count for a section that
            // is not there would be a number with nothing to look at.
            ForEach(state.counts(in: .window)) { entry in
                Label("\(entry.count)", systemImage: entry.symbolName)
                    .help(entry.title)
            }

            if !legendSymbols.isEmpty {
                if !state.counts(in: .window).isEmpty {
                    Divider().frame(height: 11)
                }
                LegendBar(
                    symbols: legendSymbols,
                    active: state.legendFilter,
                    choose: { state.legendFilter = $0 }
                )
            }

            Spacer(minLength: 8)

            // Only once it means something. At a normal refresh rate this
            // sits at a percent or two an hour and would be a number nobody
            // ever needs to read.
            if let pressing = state.budgets.pressing() {
                Label(
                    "\(pressing.remaining) left",
                    systemImage: "gauge.with.dots.needle.33percent"
                )
                .foregroundStyle(pressing.isExhausted ? Ink.red : Ink.orange)
                .help(budgetHelp(pressing))
                Divider().frame(height: 11)
            }

            if state.loadState == .loading {
                ProgressView().controlSize(.small)
            }
            Text(state.statusMessage)
                .foregroundStyle(state.health.isFailure ? Ink.red : Color(nsColor: .secondaryLabelColor))

            // On a list of pull requests this opens what is selected,
            // here rather than in a browser: the visible twin of
            // Shift-Command-R, for anybody who has not found the menu.
            // Elsewhere -- issues, mentions -- there is no review to
            // open, and the button goes back to being the way out to
            // GitHub.
            if state.selectedList?.content == .pullRequests {
                let wanted = state.orderedMarkedPullRequestIDs
                Button {
                    controller.openReviews(for: wanted)
                } label: {
                    Image(systemName: "rectangle.split.2x1")
                }
                .buttonStyle(.accessoryBar)
                .disabled(wanted.isEmpty)
                .help(reviewHelp(wanted.count))
            } else if let address = state.shownOnGitHub {
                // The same list, in the browser, for the things this app
                // deliberately does not do: editing the query by hand,
                // bulk actions, or showing somebody else what you are
                // looking at.
                Button {
                    NSWorkspace.shared.open(address)
                } label: {
                    Image(systemName: "arrow.up.forward.square")
                }
                .buttonStyle(.accessoryBar)
                .help(openHelp)
            }

            // Only after an update, and only until it has been read.
            if let version = state.settings.unseenChangelogVersion {
                Button {
                    ChangelogWindow.show(settings: state.settings)
                } label: {
                    Label("New in \(version)", systemImage: "sparkles")
                }
                .buttonStyle(.accessoryBar)
                .help("What changed in this version")
            }

            // The lists, whatever page this is: this button belongs to
            // the line beside it, which reports on the lists and nothing
            // else. What is on screen has its own reload where it is.
            Button {
                Task { await controller.refresh() }
            } label: {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(.accessoryBar)
            .disabled(state.loadState == .loading)
            .help("Refresh now")
        }
        .monospacedDigit()
    }
}

/// Controls belonging to the list on screen, hosted in a toolbar item.
struct ToolbarControls: View {
    @Bindable var state: AppState
    let controller: RefreshController

    var body: some View {
        HStack(spacing: 10) {
            switch state.sidebarSelection {
            case .list:
                if let list = state.selectedList {
                    GroupingPicker(
                        selection: binding(list, \.grouping),
                        options: list.content.groupings(
                            projects: state.viewer?.scopes.has(
                                LinkedItemQuery.projectScope) ?? false
                        )
                    )
                    SortPicker(selection: binding(list, \.sort), options: list.content.sorts)

                    switch list.content {
                    case .pullRequests:
                        if state.selectedDraftCount > 0 {
                            DraftToggleControl(
                                state: state,
                                list: list,
                                draftCount: state.selectedDraftCount
                            )
                        }
                    case .issues:
                        // Only where there is something to choose between:
                        // one type and nothing else is not a filter, it is a
                        // statement.
                        if state.selectedTypeTallies.count > 1 {
                            IssueTypeFilter(state: state, list: list)
                        }
                    }

                    LegendFilterChip(state: state)
                    LabelFilterChip(state: state)
                }
            case .mentions:
                GroupingPicker(
                    // The mentions are not a list, so their grouping lives
                    // in settings rather than on one.
                    selection: Binding(
                        get: { state.settings.notificationGrouping },
                        set: { state.settings.notificationGrouping = $0 }
                    ),
                    options: ListGrouping.forNotifications
                )
                if !state.selectedNotifications.isEmpty {
                    Button("Mark all read") {
                        Task { await controller.markAllVisibleRead() }
                    }
                    .help("Marks these threads read on GitHub too")
                }
            case .dashboard, .trends, .myTrends, .settings:
                EmptyView()
            }
        }
        .padding(.horizontal, 6)
        .fixedSize()
    }

    /// Writes a change to one field of the list back into settings, where
    /// the lists live as one stored document.
    private func binding<Value>(
        _ list: SavedList,
        _ keyPath: WritableKeyPath<SavedList, Value>
    ) -> Binding<Value> {
        Binding(
            get: { list[keyPath: keyPath] },
            set: { value in
                var updated = list
                updated[keyPath: keyPath] = value
                state.settings.update(updated)
            }
        )
    }
}

/// How much air a row gets above and below its content in the window.
///
/// More than the popover gives its own rows: that list has a fixed height,
/// where every point spent on padding comes off the number of rows on
/// screen. The window has the room, and with it the rows stop running
/// into one another.
private let rowPadding: CGFloat = 7

// MARK: - Building blocks

/// A list that is either flat or split into sections.
///
/// Sections rather than tabs: a review queue can span a dozen repositories,
/// and tabs would hide most of them behind a scroll control while also hiding
/// the total. Sections keep everything countable on one screen.
private struct GroupedList<Item: Identifiable, Row: View>: View {
    let items: [Item]
    let grouping: ListGrouping
    let repository: (Item) -> String
    /// Nil for lists where grouping by type is meaningless.
    var type: ((Item) -> String)?
    /// Nil for lists that sit on no board, which is every list but the
    /// issues.
    var project: ((Item) -> String)?
    /// Nil for lists that are read rather than navigated. Where it is bound,
    /// the list gets the arrow keys for free -- that is what moves the detail
    /// pane from the keyboard.
    var selection: Binding<Item.ID?>?
    /// Every selected row, where the list allows more than one. Bound, it
    /// is what the `List` itself is selecting on, and `selection` becomes
    /// the pane's anchor rather than the list's state -- kept in step by
    /// whoever owns them, not here.
    var marks: Binding<Set<Item.ID>>?
    /// How many the search found beyond what was fetched. A list says so at
    /// its end rather than pretending the rest is not there.
    var unshown: Int = 0
    @ViewBuilder var row: (Item) -> Row

    private var groupKey: ((Item) -> String)? {
        switch grouping {
        case .flat: nil
        case .byRepository: repository
        case .byType: type
        case .byProject: project
        }
    }

    var body: some View {
        if let selection {
            // A selection set from anywhere but a click -- the arrow keys,
            // the menu, "Show in list" in a linked panel -- moves the
            // detail pane without moving the list, and in a list of forty
            // rows the selected one is then off screen with nothing to
            // show for it. No anchor, so a row already in view stays where
            // it is and a click does not jerk the list.
            ScrollViewReader { proxy in
                Group {
                    // Where several rows may be selected the `List` is
                    // bound to the set, which is what gives Command-click
                    // and Shift-click for nothing. The arrows still work:
                    // they replace the set with one row, and the pane
                    // follows that.
                    if let marks {
                        List(selection: marks) { content }
                    } else {
                        List(selection: selection) { content }
                    }
                }
                .onChange(of: selection.wrappedValue) { _, id in
                    guard let id else { return }
                    proxy.scrollTo(id)
                }
            }
        } else {
            List { content }
        }
    }

    /// A row, left to the list to highlight.
    ///
    /// It used to be painted by hand: an opaque layer under every row to
    /// hide the accent fill, an inset rounded rectangle in AppKit's
    /// unemphasised grey on top of the selected one, and the text pinned
    /// to the label colours so a selected row did not turn it white. That
    /// is being tried the other way round -- the system's own emphasised
    /// selection, with whatever it does to what is inside a row.
    private func listRow(_ item: Item) -> some View {
        row(item)
            .tag(item.id)
            // The row cannot ask the list whether it is the selected
            // one, and it has to know: on the accent fill every colour
            // it carries deliberately is around 1.3 to one.
            .environment(\.rowIsSelected, isSelected(item))
    }

    /// Drawn selected if the list says so. With several rows selectable
    /// that is the set and not the pane's anchor -- otherwise four rows
    /// chosen with Command would have shown one highlight between them.
    private func isSelected(_ item: Item) -> Bool {
        if let marks { return marks.wrappedValue.contains(item.id) }
        return selection?.wrappedValue == item.id
    }

    @ViewBuilder
    private var content: some View {
        if let groupKey {
            ForEach(RepositoryGrouping.group(items, by: groupKey)) { group in
                Section {
                    ForEach(group.items) { item in
                        listRow(item)
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text(group.repository)
                        Text(verbatim: "\(group.items.count)")
                            .font(.caption.monospacedDigit())
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(.quaternary, in: Capsule())
                    }
                }
            }
        } else {
            ForEach(items) { item in
                listRow(item)
            }
        }

        if unshown > 0 {
            Text("\(unshown) more match this search than the app reads at once. Narrow it to see them.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .listRowBackground(Color(nsColor: .textBackgroundColor))
                .padding(.vertical, 6)
        }
    }
}

/// What the list is ordered by.
///
/// A menu rather than another segmented control: the toolbar already carries
/// one, and the chosen order reads better as a sentence than as a pressed
/// segment. Which orders are offered comes from the list: only issues carry
/// a type.
/// How the list on screen is split into sections.
///
/// A menu like the order and the drafts beside it, rather than the segmented
/// control it used to be. Three controls in a toolbar, each a different
/// shape, made a row that had to be read rather than glanced at -- and the
/// segments cost the width of every option at once, whether or not anybody
/// was choosing between them.
private struct GroupingPicker: View {
    @Binding var selection: ListGrouping
    let options: [ListGrouping]

    var body: some View {
        // Nothing to choose between is nothing to show.
        if options.count > 1 {
            Menu {
                Picker("Group by", selection: $selection) {
                    ForEach(options, id: \.self) { grouping in
                        Text(grouping.label).tag(grouping)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                Label(selection.label, systemImage: "rectangle.grid.1x2")
                    // The button says which grouping is in force; a bare
                    // icon would hide the setting until the menu opens.
                    .labelStyle(.titleAndIcon)
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Split the list into sections, or leave it flat")
        }
    }
}

/// What the list is narrowed to, beside the controls that narrow it.
///
/// The legend at the bottom is where this is pressed and where it is lit,
/// which is enough while you are pressing it. This is for the other
/// direction: coming back to a list that is shorter than you left it, the
/// question "why" is asked at the top of the window, where the grouping
/// and the sort are -- not in the status bar.
private struct LegendFilterChip: View {
    @Bindable var state: AppState

    var body: some View {
        if let symbol = state.legendFilter {
            Button {
                state.legendFilter = nil
            } label: {
                HStack(spacing: 4) {
                    if let symbolName = symbol.symbolName {
                        Image(systemName: symbolName)
                            .foregroundStyle(symbol.tint)
                    } else {
                        DraftBadge()
                    }
                    Text(symbol.label)
                    // The way out is on the chip itself. A filter whose
                    // only off switch is somewhere else is a filter people
                    // quit the app to escape.
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                }
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .help("Showing only these \u{2014} press to show the rest")
            .accessibilityLabel("Showing only \(symbol.label)")
            .accessibilityHint("Shows the rest of the list again")
        }
    }
}

/// What label the list is narrowed to, beside the controls that narrow it.
///
/// Beside the legend's chip and for the same reason: the label was pressed
/// somewhere down a list that is now shorter than it was, and the question
/// "why" is asked at the top of the window.
private struct LabelFilterChip: View {
    @Bindable var state: AppState

    var body: some View {
        if let label = state.labelFilter {
            Button {
                state.labelFilter = nil
            } label: {
                HStack(spacing: 4) {
                    // In its own colour, so it is recognisably the chip
                    // that was pressed rather than a second thing to read.
                    LabelChip(label: label)
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                }
            }
            .buttonStyle(.borderless)
            .fixedSize()
            .help("Showing only these \u{2014} press to show the rest")
            .accessibilityLabel("Showing only \(label.name)")
            .accessibilityHint("Shows the rest of the list again")
        }
    }
}

private struct SortPicker: View {
    @Binding var selection: ListSort
    let options: [ListSort]

    var body: some View {
        Menu {
            // An inline picker inside the menu, so the chosen order carries a
            // checkmark instead of having to be read off the button.
            Picker("Sort by", selection: $selection) {
                ForEach(options, id: \.self) { sort in
                    Label(sort.label, systemImage: sort.symbolName).tag(sort)
                }
            }
            .pickerStyle(.inline)
        } label: {
            Label(selection.label, systemImage: "arrow.up.arrow.down")
                // The button has to say which order is in force; a bare icon
                // would make the setting invisible until the menu is opened.
                .labelStyle(.titleAndIcon)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Order the list by when its rows were opened or last updated")
    }
}

/// Which issue types the list shows.
///
/// A menu of switches rather than a segmented control: an organisation can
/// define any number of types, and the list of them is not known until the
/// issues arrive.
private struct IssueTypeFilter: View {
    @Bindable var state: AppState
    let list: SavedList

    private var tallies: [IssueTypeTally] { state.selectedTypeTallies }

    var body: some View {
        Menu {
            ForEach(tallies) { tally in
                Toggle(isOn: binding(for: tally.name)) {
                    Text(verbatim: "\(tally.name) (\(tally.count))")
                }
            }

            Divider()
            Button("Show all types") { setHidden([]) }
                .disabled(list.hiddenTypes.isEmpty)
        } label: {
            Label(title, systemImage: "line.3.horizontal.decrease.circle")
                .labelStyle(.titleAndIcon)
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help("Which issue types this list shows")
    }

    /// Says what is being left out rather than what is kept: "All types" is
    /// the state worth telling apart from every other.
    private var title: String {
        let hidden = state.hiddenIssueCount
        return hidden == 0 ? "All types" : "\(hidden) hidden"
    }

    private func binding(for name: String) -> Binding<Bool> {
        Binding(
            get: { !list.hiddenTypes.contains(name) },
            set: { shown in
                var hidden = list.hiddenTypes
                if shown {
                    hidden.remove(name)
                } else {
                    hidden.insert(name)
                }
                setHidden(hidden)
            }
        )
    }

    private func setHidden(_ hidden: Set<String>) {
        var updated = list
        updated.hiddenTypes = hidden
        state.settings.update(updated)
    }
}

/// Draft visibility.
///
/// A menu, like the order beside it: the button said "Show 8 drafts" in
/// full, which is a sentence's worth of toolbar for a switch that is used
/// once a week. The count stays on the button, since that is the part worth
/// seeing without opening anything.
private struct DraftToggleControl: View {
    @Bindable var state: AppState
    let list: SavedList
    let draftCount: Int

    var body: some View {
        Menu {
            Picker("Drafts", selection: binding) {
                Label("Show drafts", systemImage: "eye").tag(true)
                Label("Hide drafts", systemImage: "eye.slash").tag(false)
            }
            .pickerStyle(.inline)
        } label: {
            Label(
                "\(draftCount)",
                systemImage: list.includeDrafts ? "eye" : "eye.slash"
            )
            .labelStyle(.titleAndIcon)
            .monospacedDigit()
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .help(
            draftCount == 1
                ? "1 draft in this list; drafts are counted in the menu bar only while shown"
                : "\(draftCount) drafts in this list; drafts are counted in the menu bar only while shown"
        )
    }

    /// Writes back to the list rather than to a setting: each list keeps its
    /// own answer, so a review queue can hide drafts while the list of one's
    /// own work shows them.
    private var binding: Binding<Bool> {
        Binding(
            get: { list.includeDrafts },
            set: { shown in
                var changed = list
                changed.includeDrafts = shown
                state.settings.update(changed)
            }
        )
    }
}

/// The detail column.
///
/// Follows the selection itself rather than being swapped out by the window
/// controller. Replacing a split view item's view controller tears down a
/// hosting view that AppKit still holds tooltip tracking for, and the tooltip
/// manager then reads freed memory the next time the pointer moves — a crash
/// in dynamicToolTipString, not in any of this code.
struct InspectorColumn: View {
    @Bindable var state: AppState
    let controller: RefreshController

    var body: some View {
        // Which detail belongs here follows the sidebar, not whichever id
        // happens to be set: a pull request opened before switching to the
        // mentions is not what this pane is describing any more.
        if case .mentions = state.sidebarSelection, let item = state.inspectedNotification {
            NotificationDetailView(
                item: item,
                preview: state.previews[item.id],
                thread: state.notificationThreads[item.id],
                viewer: state.viewer?.login,
                reload: { controller.reloadThread(for: item) },
                markRead: { Task { await controller.markRead(item) } },
                markDone: { Task { await controller.markDone(item) } },
                unsubscribe: { Task { await controller.unsubscribe(item) } },
                close: { controller.closeInspector() },
                writing: ConversationWriting(
                    state: state, controller: controller, repository: item.repository
                )
            )
        } else if state.selectedList?.content == .issues, let item = state.inspectedIssue {
            IssueDetailView(
                item: item,
                detail: state.issueDetails[item.id],
                reload: { controller.reloadIssueDetail(for: item.id) },
                close: { controller.closeInspector() },
                linked: LinkedPanelContext(state: state, controller: controller),
                labelling: PaneWriting(state: state, controller: controller)
            )
        } else if case .dashboard = state.sidebarSelection, let detail = state.inspectedWorkload {
            WorkloadDetailView(
                detail: detail,
                repository: state.settings.dashboardRepository,
                close: { controller.closeInspector() }
            )
        } else if state.selectedList?.content == .pullRequests, let item = state.inspectedPullRequest {
            PullRequestDetailView(
                item: item,
                detail: state.pullRequestDetails[item.id],
                files: state.changedFiles[item.id],
                requirements: state.mergeRequirements[item.id],
                reload: { controller.reloadDetail(for: item.id) },
                close: { controller.closeInspector() },
                openDiff: { file in
                    guard case .loaded(let files) = state.changedFiles[item.id] else { return }
                    // Asked for here rather than with the file list: the
                    // query carries every comment body, and this is the
                    // first moment anybody will read them.
                    controller.loadReviewThreadsIfNeeded(for: item.id)
                    controller.open(OpenedDiff(
                        pullRequestID: item.id, path: file.path, files: files,
                        url: item.url, commit: item.headCommit
                    ))
                },
                linked: LinkedPanelContext(state: state, controller: controller),
                labelling: PaneWriting(state: state, controller: controller),
                writing: PaneWriting(state: state, controller: controller)
            )
        } else {
            // Kept in the hierarchy while the pane is closing, so nothing is
            // deallocated mid-gesture.
            Color.clear
        }
    }
}
