import AppKit
import Observation
import SwiftUI

/// The optional full view: complete lists, previews and settings.
///
/// Built from an `NSSplitViewController` rather than a SwiftUI
/// `NavigationSplitView`. Only a real sidebar split view item, together with
/// the toolbar's sidebar tracking separator, makes AppKit line the toolbar's
/// own divider up with the split below it; hosting a SwiftUI split view in a
/// plain window leaves the two three points apart, which shows as a step in
/// the vertical line.
///
/// While this window is open the app switches to a regular activation policy,
/// so it appears in the Dock and the app switcher and its menu bar is shown.
/// Closing the window drops back to an accessory.
@MainActor
public final class MainWindowController: NSObject, NSWindowDelegate, NSToolbarDelegate {
    private let state: AppState
    private let controller: RefreshController
    private var window: NSWindow?
    private var splitViewController: NSSplitViewController?
    /// The least the list column may be squeezed to. Named because the
    /// detail pane's ceiling is worked out from it.
    private static let listMinimumWidth: CGFloat = 420

    /// Whether a recalculation of the detail pane's ceiling is already
    /// waiting for the drag to end. Every step of a drag asks for one.

    private var inspectorItem: NSSplitViewItem?
    /// Keeps the detail pane's ceiling from being set from a width that
    /// is still moving. See `InspectorCapSettler`.
    /// The pending ceiling pass, cancelled by the next resize.
    private var capWork: DispatchWorkItem?
    private var contentController: NSViewController?
    /// The windows diffs are read in, one per pull request.
    private(set) lazy var reviewWindows: ReviewWindows = {
        let windows = ReviewWindows()
        windows.onClose = { [weak self] id in self?.state.closeDiff(id) }
        windows.onDidClose = { [weak self] in self?.dropToAccessoryIfNothingIsLeft() }
        windows.keepUnfinished = { [weak self] id in self?.keepUnfinishedRemarks(in: id) }
        return windows
    }()
    /// Kept so the collapse of the sidebar can be read back: the title is
    /// drawn in the content column now, and has to step around the traffic
    /// lights that land on top of it when the sidebar goes away.
    private var sidebarItem: NSSplitViewItem?
    /// The selection the window last reacted to, so a change can be told
    /// from the other state the tracking closure watches.
    private var lastSelection: SidebarSelection?
    /// Watches the room left below the title bar, which is what a tab bar
    /// takes from.
    private var layoutObservation: NSKeyValueObservation?

    /// Width constraints on the toolbar's hosted views, kept so each one can
    /// be updated rather than stacking a new constraint on every switch.
    private var toolbarWidths: [NSToolbarItem.Identifier: NSLayoutConstraint] = [:]

    public init(state: AppState, controller: RefreshController) {
        self.state = state
        self.controller = controller
        super.init()
    }

    /// The split view, for the test that records what the panes do when
    /// the detail pane is first opened. Reached rather than modelled:
    /// the jitter is AppKit's layout answering AppKit's notifications,
    /// and a model of that was wrong three times running.
    var splitViewForTesting: NSSplitView? { splitViewController?.splitView }

    /// Puts the detail pane up as a click would, without waiting on the
    /// observation that normally carries the news. The recording is
    /// about what the panes do once it is added, not about how the news
    /// travels.
    func openInspectorForTesting() { syncInspector() }

    var windowForTesting: NSWindow? { window }

    public func show(selecting tab: MainWindowTab? = nil) {
        switch tab {
        case .list(let name):
            // By id first, then by title: the development hook and the menu
            // both name lists the way a person would.
            let match = state.lists.first { $0.id == name }
                ?? state.lists.first { $0.title.caseInsensitiveCompare(name) == .orderedSame }
            if let match {
                state.sidebarSelection = .list(id: match.id, repository: nil)
            }
        case .mentions: state.sidebarSelection = .mentions(repository: nil)
        case .dashboard: state.sidebarSelection = .dashboard
        case .trends: state.sidebarSelection = .trends
        case .myTrends: state.sidebarSelection = .myTrends
        case .settings: state.sidebarSelection = .settings
        case nil: break
        }
        state.normaliseSelection()

        if window == nil {
            makeWindow()
        } else {
            observeScrolling()
        }

        // Becoming a regular app is what puts the window in the app switcher
        // and shows the menu bar; it has to happen before activating.
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
        focusList()

        // Development aid: report the window number so screenshots can be
        // taken with `screencapture -l` instead of guessing at crop rects.
        if ProcessInfo.processInfo.environment["GHM_TRACE_FRAME"] != nil, let window {
            let screenHeight = window.screen?.frame.height ?? 0
            let frame = window.frame
            FileHandle.standardError.write(
                "WINDOW \(window.windowNumber) centre \(Int(frame.midX)) \(Int(screenHeight - frame.midY))\n"
                    .data(using: .utf8)!
            )
        }
    }

    /// Goes to what a notification was about.
    ///
    /// What it was about may have left the lists by the time it is clicked
    /// -- merged, answered, read elsewhere. The window then opens on what
    /// there is rather than nothing happening at all.
    func open(_ target: NewsTarget) {
        switch target {
        case .review(let id):
            guard state.pullRequest(withID: id) != nil else { return show() }
            openReview(of: id)
        case .pullRequest(let id):
            if let item = state.pullRequest(withID: id) {
                select(listHolding: { self.state.listPullRequests[$0.id]?.contains(item) == true })
                controller.inspect(item)
            }
            show()
        case .issue(let id):
            if let item = state.allIssues.first(where: { $0.id == id }) {
                select(listHolding: { self.state.listIssues[$0.id]?.contains(item) == true })
                controller.inspect(item)
            }
            show()
        case .mention(let id):
            show(selecting: .mentions)
            if let item = state.visibleNotifications.first(where: { $0.id == id }) {
                controller.inspect(item)
            }
        case .window:
            show()
        }
    }

    /// Opens a review by itself, without the list window in front of it.
    ///
    /// The list window is still built where there is none yet: it is what
    /// watches the state and puts the reviews up. It is not shown.
    func openReview(of id: String) {
        if window == nil { makeWindow() }
        if state.openedDiff(for: id) != nil {
            reviewWindows.raise(id)
        } else {
            controller.openReviews(for: [id])
        }
    }

    // MARK: - By address

    /// Asks which pull request to open: a link, `owner/repository#12`, or
    /// the number alone where a repository is on screen.
    ///
    /// The field starts empty. Reading the clipboard to fill it would have
    /// macOS ask for permission in front of the question.
    func askForPullRequest(typed: String = "", failure: String? = nil) {
        let repository = repositoryOnScreen
        let alert = NSAlert()
        alert.messageText = "Open Pull Request"
        alert.informativeText = failure ?? (repository.map {
            "Paste its link, or type owner/repository#12 or a number in \($0)."
        } ?? "Paste its link, or type owner/repository#12.")
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 340, height: 24))
        field.placeholderString = "https://github.com/owner/repository/pull/12"
        field.stringValue = typed
        field.setAccessibilityLabel("Pull request")
        alert.accessoryView = field
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "Open")
        alert.addButton(withTitle: "Cancel")

        NSApp.activate()
        guard alert.runModal() == .alertFirstButtonReturn else { return }
        let written = field.stringValue
        guard let address = PullRequestAddress.read(written, in: repository) else {
            return askForPullRequest(
                typed: written,
                failure: "That is not a pull request. Paste its link, or type owner/repository#12."
            )
        }
        open(address) { [weak self] why in
            self?.askForPullRequest(typed: written, failure: why)
        }
    }

    /// Opens what a link from outside is about.
    func open(link: URL) {
        guard let address = PullRequestAddress.read(opened: link) else { return show() }
        open(address) { why in
            let alert = NSAlert()
            alert.messageText = "The pull request could not be opened."
            alert.informativeText = why
            NSApp.activate()
            alert.runModal()
        }
    }

    func open(_ address: PullRequestAddress, failed: @escaping (String) -> Void) {
        // What puts a review on screen is watched from here.
        if window == nil { makeWindow() }
        Task { [weak self, controller] in
            do {
                // Raised for the one that was open already. A new one comes
                // to the front by itself.
                let id = try await controller.openReview(at: address)
                self?.reviewWindows.raise(id)
            } catch {
                failed(error.localizedDescription)
            }
        }
    }

    /// The repository a bare number is most likely meant in.
    private var repositoryOnScreen: String? {
        if let id = reviewWindows.pullRequestID(of: NSApp.keyWindow),
            let item = state.pullRequest(withID: id)
        {
            return item.repository
        }
        return state.sidebarSelection.repository ?? state.inspectedPullRequest?.repository
            ?? state.inspectedIssue?.repository
    }

    /// Selects a list in the sidebar that has what is about to be shown.
    private func select(listHolding holds: (SavedList) -> Bool) {
        if let current = state.selectedList, holds(current) { return }
        let shown = state.lists.first {
            state.settings.listVisibility.isShown($0.id, in: .window) && holds($0)
        }
        if let shown { state.sidebarSelection = .list(id: shown.id, repository: nil) }
    }

    // MARK: - Construction

    private func makeWindow() {
        let split = NSSplitViewController()

        let sidebar = NSSplitViewItem(
            sidebarWithViewController: NSHostingController(rootView: SidebarColumn(state: state))
        )
        sidebar.minimumThickness = 200
        sidebar.maximumThickness = 320
        // Which column gives way when the window changes size, said out
        // loud. The lowest holding priority is the first to be taken from
        // and the first to be given to; left at the default all three are
        // equal, and then it is the layout engine's business which one
        // yields. The sidebar holds hardest: it is the one column the
        // window was asked to keep a width for, and with a ceiling of 320
        // it cannot usefully absorb anything anyway.
        //
        // This is about resizing only. Where a *drag* stops is a separate
        // matter, and `ColumnsController` is where that is settled.
        sidebar.holdingPriority = .defaultLow + 10
        split.addSplitViewItem(sidebar)
        sidebarItem = sidebar

        let contentController = NSHostingController(
            rootView: ContentColumn(state: state, controller: controller)
        )
        // What this column publishes to Auto Layout is how small it can
        // be, not how wide it would like to be. The default is the
        // latter, and the detail pane's ceiling is worked out from the
        // former: with the wrong one in hand the ceiling allowed a drag
        // forty points further than the column could actually go, and
        // AppKit took those forty from the sidebar.
        contentController.sizingOptions = [.minSize]
        let content = NSSplitViewItem(viewController: contentController)
        content.minimumThickness = Self.listMinimumWidth
        // The middle is the room. It takes what a wider window brings and
        // gives up what the panes beside it ask for, down to its own
        // minimum and no further -- which is where a drag stops.
        content.holdingPriority = .defaultLow
        split.addSplitViewItem(content)
        self.contentController = contentController

        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 1060, height: 680),
            styleMask: [.titled, .closable, .miniaturizable, .resizable, .fullSizeContentView],
            backing: .buffered,
            defer: false
        )
        window.contentViewController = split
        window.delegate = self
        window.isReleasedWhenClosed = false
        // Compact: the regular height leaves a band of empty space above the
        // content for a title that needs a fraction of it.
        window.toolbarStyle = .unifiedCompact
        // Transparent, so each column's own background shows through the
        // title bar band — that is what makes the divider continuous, as in
        // Notes and Finder. The split view's safe area keeps scrolling
        // content from running under the toolbar.
        window.titlebarAppearsTransparent = true
        // The same identifier the review windows carry, so "Merge All
        // Windows" can gather the lot into one. It does not put them
        // together by itself: a review opens beside the other reviews, and
        // whether the list joins them is the reader's business.
        window.tabbingIdentifier = ReviewWindows.tabbingIdentifier

        let toolbar = NSToolbar(identifier: "main")
        toolbar.delegate = self
        toolbar.displayMode = .iconOnly
        window.toolbar = toolbar

        window.setContentSize(NSSize(width: 1060, height: 680))
        window.center()

        self.window = window
        splitViewController = split
        lastSelection = state.sidebarSelection

        updateTitle()
        syncToolbarControls()
        observeSelection()
        observeScrolling()
        observeSidebarCollapse()
        observeTabBar()
        // Something can already be open when the window is first built --
        // the popover selects as it loads -- and the tracking closure only
        // fires on the next change after that.
        syncInspector()
    }

    /// Puts the keyboard in the list of rows rather than in the sidebar.
    ///
    /// Without this a freshly opened window answers the arrow keys by moving
    /// the sidebar's own selection, so someone pressing down to walk the
    /// pull requests narrows them to a repository instead. The rows are what
    /// the window is for; the sidebar is reached with Tab.
    ///
    /// Only when the window opens. Taking focus back on every change would
    /// make the sidebar unusable from the keyboard.
    private func focusList() {
        // After a turn of the run loop: SwiftUI has not built the table
        // behind the list yet when the window is first ordered front.
        DispatchQueue.main.async { [weak self] in
            guard
                let self,
                let window = self.window,
                let root = self.contentController?.view,
                let table = Self.firstTable(in: root)
            else { return }
            window.makeFirstResponder(table)
        }
    }

    private static func firstTable(in view: NSView) -> NSTableView? {
        if let table = view as? NSTableView { return table }
        for subview in view.subviews {
            if let found = firstTable(in: subview) { return found }
        }
        return nil
    }

    // MARK: - The diff

    /// Puts the diff in its own window, or takes it away.
    ///
    /// Called again on every pass of the observation, so the open window is
    /// handed the current state rather than rebuilt: rebuilding would lose
    /// the scroll position, the open folders and whatever remark is
    /// half-written in it.
    private func syncReviewWindow() {
        // Gone from the state: taken down. Signing out empties the list at
        // once, so this is also what closes them all.
        let wanted = Set(state.openedDiffs.map(\.pullRequestID))
        for id in reviewWindows.shownIDs where !wanted.contains(id) {
            reviewWindows.dismiss(id)
        }
        if !reviewWindows.isShowing, !state.approval.isBusy {
            // Nothing of the last approval outlives the last window. A
            // question left unanswered -- the check came back after
            // somebody closed it -- would otherwise raise itself
            // unprompted the next time a diff was opened, one Return from
            // approving.
            state.approval = .idle
        }

        for opened in state.openedDiffs {
            let item = state.pullRequest(withID: opened.pullRequestID)
            reviewWindows.show(
                overlayContent(opened),
                for: opened.pullRequestID,
                title: item.map { "#\($0.number) \($0.title)" } ?? "Review",
                subtitle: item.map { "\($0.repository) · \($0.author)" } ?? "",
                // The mark on the tab is about anything unsent, the
                // same as the buttons: a window holding a summary
                // nobody has sent is as unfinished as one holding a
                // remark.
                unsent: state.reviewDrafts[opened.pullRequestID]
                    .map { $0.isEmpty ? 0 : max(1, $0.comments.count) } ?? 0,
                // Everything the scroll will ask for, worked out off the
                // main thread while the first file is being read.
                priming: DiffCache.shared.prime(
                    quietened(opened.files).compactMap { file in
                        file.patch.map { ($0, file.language) }
                    },
                    from: opened.files.firstIndex { $0.path == opened.path } ?? 0
                )
            )
        }
    }

    /// Back to an agent, but only once there is nothing on screen.
    ///
    /// Either window closing asks this. With two of them, the one that
    /// closes first is no longer the end of the app's visible life -- and
    /// dropping the policy while a window is still up takes the menu bar
    /// and the Dock icon away from it.
    private func dropToAccessoryIfNothingIsLeft() {
        guard !(window?.isVisible ?? false), !reviewWindows.isShowing else { return }
        NSApp.setActivationPolicy(.accessory)
    }

    /// What the overlay's own panel shows: the pull request being read and
    /// the issues it answers.
    ///
    /// Built from what is already held rather than fetched. The detail is
    /// loaded beside the diff, so by the time anybody asks, the description
    /// is usually there -- and where it is not, the panel says the heading
    /// facts and fills in.
    private func subject(for item: PullRequestItem) -> LinkedSubject {
        var detail: PullRequestDetail?
        if case .loaded(let loaded) = state.pullRequestDetails[item.id] { detail = loaded }
        return LinkedSubject(
            context: LinkedPanelContext(state: state, controller: controller),
            summary: .local(item, detail: detail),
            links: state.links(of: item),
            unshown: state.unshownLinks(of: item)
        )
    }

    /// The choice between the whole diff and what is new in it. Nil where
    /// there is no earlier review, or nothing has been pushed since.
    private func sinceReview(of item: PullRequestItem, in opened: OpenedDiff) -> SinceReview? {
        guard let review = item.viewerReview, !item.viewerDidAuthor,
            let span = ReviewSpan(since: review, in: item.repository, at: opened.commit)
        else { return nil }
        let isOn = state.readingSince.contains(item.id)
        return SinceReview(
            reviewedAt: review.submittedAt,
            changes: isOn ? state.changesSince[span] ?? .loading : nil,
            choose: { [controller] on in controller.readSince(on ? span : nil, in: opened) }
        )
    }

    private func quietened(_ files: [ChangedFile]) -> [ChangedFile] {
        state.settings.hidesWhitespaceChanges ? QuietFiles.shared.quietened(files) : files
    }

    private func surroundings(of item: PullRequestItem, in opened: OpenedDiff) -> DiffSurroundings {
        DiffSurroundings(
            state: state, controller: controller, item: item, opened: opened,
            openInEditor: { [state, controller] path, line, progress in
                do {
                    let found = try await controller.fileForEditor(path, of: item, progress: progress)
                    return EditorOpener.open(found.file, line: line, with: state.settings.editor) ?? found.note
                } catch {
                    return error.localizedDescription
                }
            }
        )
    }

    private func overlayContent(_ opened: OpenedDiff) -> DiffOverlay {
        let item = state.pullRequest(withID: opened.pullRequestID)
        let since = item.flatMap { sinceReview(of: $0, in: opened) }
        let around = item.map { surroundings(of: $0, in: opened) }
        let commits = around?.changes?.files
        return DiffOverlay(
            files: quietened(commits ?? since?.changes?.files ?? opened.files),
            pullRequest: opened.url,
            pullRequestID: opened.pullRequestID,
            startingPath: opened.path,
            startingSidebarWidth: state.settings.diffSidebarWidth,
            setSidebarWidth: { [state] width in state.settings.diffSidebarWidth = width },
            close: { [weak self] in
                self?.reviewWindows.confirmClosing(opened.pullRequestID) { [weak self] in
                    self?.state.closeDiff(opened.pullRequestID)
                }
            },
            review: item.map(reviewActions(for:)),
            subject: item.map(subject(for:)),
            fontSize: state.settings.diffFontSize,
            showsLineNumbers: state.settings.showsDiffLineNumbers,
            layout: state.settings.diffLayout,
            threads: state.reviewThreads[opened.pullRequestID] ?? [],
            setLayout: { [state] in state.settings.diffLayout = $0 },
            // Reading a commit is not reading the file: it is ticked where
            // all of it is on screen.
            viewed: commits != nil ? nil : ViewedFiles(
                app: state,
                pullRequestID: opened.pullRequestID,
                toggle: { [controller, state] path in
                    let now = state.viewedState(of: path, in: opened.pullRequestID)
                    // A file GitHub has dismissed is unticked as far as the
                    // tick goes, so pressing it ticks it -- which is what
                    // somebody who has just re-read it means.
                    controller.setViewed(
                        now != .viewed, path: path, in: opened.pullRequestID
                    )
                }
            ),
            paging: state.settings.diffPaging,
            setPaging: { [state] in state.settings.diffPaging = $0 },
            // What was said about the pull request rather than about a
            // line of it. Read from the detail that is already fetched
            // when a row is opened; nil until it arrives, which leaves
            // the entry off the tree rather than showing an empty one.
            conversation: {
                guard case .loaded(let detail) =
                    state.pullRequestDetails[opened.pullRequestID]
                else { return nil }
                return ConversationContent(
                    comments: detail.comments,
                    summaries: detail.summaries,
                    olderComments: detail.olderComments
                )
            }(),
            wholeReview: item.map { item in
                WholeReviewWriting(
                    setBody: { [controller] text in
                        controller.setReviewBody(text, on: item)
                    },
                    setNote: { [controller] text in
                        controller.setConversationNote(text, on: item)
                    },
                    changeNote: { [controller] id, text in
                        controller.changeNote(id, in: item.id, to: text)
                    },
                    removeNote: { [controller] id in
                        controller.removeNote(id, in: item.id)
                    },
                    removeRemark: { [controller] id in
                        controller.removeRemark(id, in: item.id)
                    },
                    makeNote: { [controller] id in
                        controller.makeNote(of: id, in: item.id)
                    },
                    discard: { [controller] in controller.discardDraft(for: item.id) }
                )
            },
            draft: state.reviewDrafts[opened.pullRequestID],
            fullReview: item.map { item in
                FullReviewControl(
                    run: { [state] in state.fullReviews[item.id] },
                    head: item.headCommit,
                    start: { [controller] files in
                        controller.startFullReview(of: item, files: files)
                    },
                    cancel: { [controller] in controller.cancelFullReview(of: item.id) }
                )
            },
            // Only where there is a pull request to write about. A diff
            // opened for something that has since left the lists can be
            // read; it cannot be reviewed.
            writing: item.map { item in
                DraftWriting(
                    add: { [controller] path, line, startLine, side, body in
                        controller.addRemark(
                            to: item, path: path, line: line, startLine: startLine,
                            side: side, body: body
                        )
                    },
                    reply: { [controller] thread, body in
                        controller.addReply(to: thread, of: item, body: body)
                    },
                    change: { [controller] id, body in
                        controller.changeRemark(id, in: item.id, to: body)
                    },
                    remove: { [controller] id in
                        controller.removeRemark(id, in: item.id)
                    },
                    setResolved: { [controller] thread, resolved in
                        controller.setResolved(resolved, thread: thread, in: item.id)
                    },
                    mentioning: Mentioning(
                        ask: { [controller] query in
                            controller.askForMentions(
                                in: item.repository, matching: query
                            )
                        },
                        candidates: { [controller] query in
                            controller.mentionCandidates(
                                in: item.repository, matching: query
                            )
                        }
                    )
                )
            },
            // Said when the pull request has been pushed to since this
            // was opened. The item carries the head GitHub last reported;
            // the diff carries the one it was taken at.
            movedOn: item?.headCommit != nil && opened.commit != nil
                && item?.headCommit != opened.commit,
            reload: { [weak self] in
                self?.reviewWindows.confirmClosing(opened.pullRequestID) { [weak self] in
                    guard let self else { return }
                    controller.reloadDetail(for: opened.pullRequestID)
                    state.closeDiff(opened.pullRequestID)
                    // Back on the new commit, with the unsent remarks
                    // brought along: whoever pressed this was reading.
                    controller.openReviews(for: [opened.pullRequestID])
                }
            },
            expanding: item.map { item in
                FileExpanding(
                    content: { [state] blob in state.fileContents[blob] },
                    isFetching: { [state] blob in
                        state.fileContentsInFlight.contains(blob)
                    },
                    fetch: { [controller] blob in
                        controller.loadFileContent(
                            blob: blob, inRepository: item.repository
                        )
                    }
                )
            },
            // The commit the diff was taken at, so the files around it are
            // the ones it was written against.
            checkout: item.flatMap { item in
                (opened.commit ?? item.headCommit).map { commit in
                    CheckoutAccess(
                        repository: item.repository, commit: commit, root: controller.cloneRoot,
                        load: { [controller] progress in
                            try await controller.loadCheckout(of: item, commit: commit, progress: progress)
                        }
                    )
                }
            },
            allFiles: opened.files,
            // One choice of what to read at a time.
            since: around?.range == nil ? since : nil,
            around: around,
            conversationWriting: item.map { item in
                ConversationWriting(
                    state: state, controller: controller, repository: item.repository
                )
            },
            inspector: item.map { inspector(for: $0, in: opened) },
            showsInspector: state.settings.showsDiffInspector,
            setShowsInspector: { [state] in state.settings.showsDiffInspector = $0 },
            startingInspectorWidth: state.settings.diffInspectorWidth,
            setInspectorWidth: { [state] width in
                state.settings.diffInspectorWidth = width
            },
            boxes: reviewWindows.boxes(for: opened.pullRequestID)
        )
    }

    /// Turns what is still in the boxes into unsent remarks.
    ///
    /// Asked for on the way out of a review, when the answer was to keep
    /// them. A box that is reworking a remark changes that remark; one
    /// answering a conversation becomes a reply; the rest become remarks
    /// on their own line -- in each case exactly what pressing the
    /// button in the box would have done.
    private func keepUnfinishedRemarks(in pullRequestID: String) {
        guard let item = state.pullRequest(withID: pullRequestID) else { return }
        let threads = state.reviewThreads[pullRequestID] ?? []
        for box in reviewWindows.boxes(for: pullRequestID).unfinished {
            let body = box.text.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !body.isEmpty else { continue }
            if let editing = box.editing {
                controller.changeRemark(editing, in: item.id, to: body)
            } else if let replyTo = box.place.replyTo,
                let thread = threads.first(where: { $0.id == replyTo }) {
                controller.addReply(to: thread, of: item, body: body)
            } else if let line = box.place.line {
                controller.addRemark(
                    to: item, path: box.place.path, line: line,
                    side: box.place.side, body: body
                )
            }
        }
    }

    /// The detail pane's facts, for the strip down the side of a review.
    ///
    /// The same view the main window uses rather than a second one built
    /// to look like it: two of them would be two places to change
    /// whenever a pull request gains a field, and the one nobody was
    /// looking at would be the one that fell behind.
    private func inspector(
        for item: PullRequestItem, in opened: OpenedDiff
    ) -> PullRequestDetailView {
        PullRequestDetailView(
            item: item,
            detail: state.pullRequestDetails[item.id],
            files: state.changedFiles[item.id],
            requirements: state.mergeRequirements[item.id],
            reload: { [controller] in controller.reloadDetail(for: item.id) },
            // Shuts the strip rather than the window. There is no close
            // button on it -- the header's own control is the way -- but
            // the view asks for one and this is the honest answer.
            close: { [state] in state.settings.showsDiffInspector = false },
            linked: LinkedPanelContext(state: state, controller: controller),
            labelling: PaneWriting(state: state, controller: controller),
            writing: PaneWriting(state: state, controller: controller),
            surround: .inspector
        )
    }

    /// What the overlay may do with this pull request, and how.
    private func reviewActions(for item: PullRequestItem) -> ReviewActions {
        ReviewActions(
            title: item.title,
            repository: item.repository,
            number: item.number,
            didAuthor: item.viewerDidAuthor,
            viewerState: item.viewerReview?.state,
            isAutoMergeArmed: item.isAutoMergeArmed,
            isBusy: state.approval.isBusy,
            isConfirming: state.approval.isConfirming(item.id),
            failure: state.approval.message(for: item.id),
            remarks: state.reviewDrafts[item.id]?.comments.count ?? 0,
            hasUnsent: !(state.reviewDrafts[item.id]?.isEmpty ?? true),
            hasReviewWords: state.reviewDrafts[item.id]?.hasReviewWords ?? false,
            ask: { [controller] event in await controller.askToApprove(item, event: event) },
            cancel: { [controller] in controller.cancelApproval() },
            approve: { [controller] in await controller.approve(item) }
        )
    }

    // MARK: - Sidebar

    /// Follows the sidebar being collapsed, which moves the traffic lights
    /// onto the content column -- and onto the title it draws there.
    ///
    /// The split view's own notification rather than KVO on the item: a
    /// collapse is a resize, and a selector keeps the main actor out of the
    /// sendability argument a closure would start.
    private func observeSidebarCollapse() {
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(splitViewDidResize(_:)),
            name: NSSplitView.didResizeSubviewsNotification,
            object: splitViewController?.splitView
        )
        syncSidebarCollapse()
        scheduleInspectorCap()
    }

    @objc private func splitViewDidResize(_ notification: Notification) {
        tracePanes()
        syncSidebarCollapse()
        scheduleInspectorCap()
    }

    /// Development aid: every layout of the columns, with the moment it
    /// happened, so what the panes do while a detail pane opens can be
    /// read back instead of guessed at. `--trace-panes`.
    private func tracePanes() {
        guard tracesPanes, let split = splitViewController else { return }
        let widths = split.splitView.arrangedSubviews
            .map { String(Int($0.frame.width.rounded())) }
            .joined(separator: ",")
        let since = Date().timeIntervalSince(Self.started)
        FileHandle.standardError.write(
            Data(String(format: "PANES %7.3f %@\n", since, widths).utf8)
        )
    }

    private let tracesPanes = ProcessInfo.processInfo.environment["GHM_TRACE_PANES"] != nil
        || ProcessInfo.processInfo.arguments.contains("--trace-panes")
    private nonisolated(unsafe) static let started = Date()

    /// Works the ceiling out once the window has stopped moving.
    ///
    /// Delayed, and the delay is the whole point. Raising the ceiling
    /// lets the detail pane take back width it was clamped out of, and
    /// it takes that width from the list column -- so a ceiling raised
    /// on every frame of a resize is a list column that steps backwards
    /// on every frame. Recorded: the column bounced between 438 and 446
    /// points through the whole of the window's growth to 1180, which is
    /// the flicker you see the first time a detail pane is opened.
    ///
    /// Each resize cancels the last request, so a run of them costs one
    /// pass at the end rather than one apiece. It also keeps this out of
    /// AppKit's own drag tracking, which is what the delay was first
    /// for: a constraint changed there left the list column drawn in the
    /// wrong place, white down one side and under the detail pane on the
    /// other.
    private func scheduleInspectorCap() {
        capWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated {
                self?.capWork = nil
                self?.capInspectorWidth()
            }
        }
        capWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + Self.capDelay, execute: work)
    }

    /// Long enough to outlast a frame of AppKit's resize animation,
    /// short enough that letting go of a divider and seeing the ceiling
    /// move are the same moment.
    private static let capDelay: TimeInterval = 0.08

    /// How wide the detail pane may be drawn before it would start taking
    /// room from the sidebar.
    ///
    /// NSSplitView, asked to pull a divider past what the pane beside it
    /// can give, pushes the divider behind it rather than stopping. So
    /// pulling the detail pane wide went through the list column and on
    /// into the sidebar, which snapped back to its own minimum and cut off
    /// the names it had been widened to show. The sidebar is not part of
    /// the conversation between those two columns and should not be moved
    /// by it.
    ///
    /// A ceiling worked out from what is on screen, rather than a limit on
    /// the drag itself: the delegate methods that constrain a divider are
    /// refused by NSSplitViewController, which lays out with constraints
    /// of its own -- it says so and throws at launch rather than quietly
    /// ignoring them. Holding priorities are no use either; AppKit's own
    /// header says they must stay below the priority a divider is dragged
    /// at, which is to say below the thing they would have to outrank.
    ///
    /// Always reached through `scheduleInspectorCap`, which keeps it out
    /// of the middle of a drag.
    private func capInspectorWidth() {
        guard let inspectorItem, let split = splitViewController else { return }
        // Nil where the sidebar is there but has not been drawn yet, so
        // the ceiling waits for a real number rather than standing a
        // minimum in for one.
        let sidebarWidth: CGFloat? = {
            guard let sidebarItem else { return 0 }
            guard !sidebarItem.isCollapsed else { return 0 }
            let drawn = sidebarItem.viewController.view.frame.width
            return drawn > 0 ? drawn : nil
        }()
        let dividers = split.splitView.dividerThickness * CGFloat(max(0, split.splitViewItems.count - 1))
        // How small the list column can really be, which is not the same
        // as the number set on it: its own contents -- the counts along
        // the bottom, the title and the controls above -- stop being able
        // to give at some width of their own, and AppKit takes the
        // difference from the sidebar if the ceiling does not know about
        // it. The column publishes that width because its hosting
        // controller is set to report its minimum size.
        let listFloor = max(Self.listMinimumWidth, contentController?.view.fittingSize.width ?? 0)
        guard
            let ceiling = InspectorCap.ceiling(
                splitWidth: split.splitView.bounds.width,
                sidebarWidth: sidebarWidth,
                listFloor: listFloor,
                dividers: dividers,
                minimum: inspectorItem.minimumThickness
            )
        else {
            // Nothing drawn yet. Asked for again rather than left: a
            // ceiling nobody ever set is a detail pane that can be
            // dragged through the sidebar.
            scheduleInspectorCap()
            return
        }
        // Only on a change. Setting this lays the split view out again,
        // which is what called this in the first place.
        if inspectorItem.maximumThickness != ceiling {
            inspectorItem.maximumThickness = ceiling
        }
    }

    private func syncSidebarCollapse() {
        let collapsed = sidebarItem?.isCollapsed ?? false
        if state.isSidebarCollapsed != collapsed {
            state.isSidebarCollapsed = collapsed
        }
    }

    // MARK: - Scrolling

    /// Watches the content column's scroll view so the title bar band knows
    /// when rows are passing behind it.
    ///
    /// SwiftUI's `onScrollGeometryChange` does not fire for a `List`, which
    /// on macOS is an NSTableView inside an NSScrollView rather than a
    /// SwiftUI scroll view. Observing the clip view directly works for every
    /// list, and survives switching between them because the notification is
    /// matched by ancestry rather than by a stored object.
    /// Watches the content for scrolling, from scratch.
    ///
    /// Called when the window is built and again whenever it is shown,
    /// because closing it takes the observer away while keeping the window
    /// itself -- so `show()` found a window already there, skipped
    /// building one, and the reopened window never watched anything again.
    /// The band behind the title then stayed as it was, and rows scrolled
    /// straight through it.
    private func observeScrolling() {
        NotificationCenter.default.removeObserver(
            self, name: NSView.boundsDidChangeNotification, object: nil
        )
        // A selector rather than a closure: Swift 6 will not let a
        // Notification cross into the main actor from a sendable closure,
        // and bounds changes are posted on the main thread anyway.
        NotificationCenter.default.addObserver(
            self,
            selector: #selector(contentDidScroll(_:)),
            name: NSView.boundsDidChangeNotification,
            object: nil
        )
    }

    @objc private func contentDidScroll(_ notification: Notification) {
        guard
            let clipView = notification.object as? NSClipView,
            let contentView = contentController?.view,
            clipView.isDescendant(of: contentView)
        else { return }

        let inset = clipView.enclosingScrollView?.contentInsets.top ?? 0
        let scrolled = clipView.bounds.origin.y + inset > 1
        if state.isContentScrolled != scrolled {
            state.isContentScrolled = scrolled
        }
    }

    // MARK: - Title

    /// The window title is the list's name, and the section it belongs to is
    /// the subtitle.
    ///
    /// Set on the window for the places that read it -- the Window menu,
    /// Mission Control, the app switcher -- but not drawn by AppKit: with a
    /// transparent title bar its label is a 500 point wide field that takes
    /// every click in the band and moves the window for none of them, which
    /// left the title bar draggable only over the sidebar. The content
    /// column draws the title itself instead, in a band that does not take
    /// clicks at all, so the whole strip drags the window again.
    ///
    /// A hosted toolbar item was the other way round, and was tried first:
    /// on macOS 26 a view in the toolbar comes with the glass background
    /// that belongs to controls, which made a plain title look like a
    /// button.
    private func updateTitle() {
        window?.title = state.selectionTitle
        window?.subtitle = state.selectionSubtitle
        window?.titleVisibility = .hidden
    }

    /// Resets what belongs to the list being left behind.
    private func selectionDidChange() {
        guard lastSelection != state.sidebarSelection else { return }
        lastSelection = state.sidebarSelection
        // A list that has just appeared sits at its top, so the band over the
        // title bar should be clear again. One that restores a scroll
        // position posts its own bounds change and turns it back on.
        state.isContentScrolled = false
        syncToolbarControls()
        // After SwiftUI has redrawn the toolbar's own views; their new sizes
        // do not exist yet at this point.
        DispatchQueue.main.async { [weak self] in self?.resizeToolbarItems() }
    }

    /// Adds or removes the controls item, following whether the view on
    /// screen has any controls to put there.
    ///
    /// Leaving an empty item in place is not free: every toolbar item gets
    /// its own glass background, so one hosting nothing shows as a sliver of
    /// glass beside the title.
    private func syncToolbarControls() {
        guard let toolbar = window?.toolbar else { return }
        let index = toolbar.items.firstIndex { $0.itemIdentifier == Self.controlsItem }

        // No longer asks whether a diff is open. It used to, because the
        // diff lay over this window and its own controls would have been
        // the second set on screen; a diff in a window of its own leaves
        // this window's toolbar to this window.
        if state.sidebarSelection.hasToolbarControls {
            guard index == nil else { return }
            // Before the inspector's separator, which is what holds the
            // controls over the list rather than over the detail pane.
            let separator = toolbar.items.firstIndex {
                $0.itemIdentifier == .inspectorTrackingSeparator
            }
            toolbar.insertItem(
                withItemIdentifier: Self.controlsItem,
                at: separator ?? toolbar.items.count
            )
        } else if let index {
            toolbar.removeItem(at: index)
            // The item is rebuilt from scratch when it comes back, so the
            // constraint measured for the old one must not outlive it.
            toolbarWidths[Self.controlsItem] = nil
        }
    }

    /// Re-sizes the toolbar item that hosts SwiftUI views.
    ///
    /// A view-based toolbar item keeps the width it was given when the
    /// toolbar last laid out, and a new list brings different controls with
    /// it. Without this, coming back from a list with no controls left them
    /// running off the window's edge until it was resized.
    private func resizeToolbarItems() {
        var total: CGFloat = 0
        for item in window?.toolbar?.items ?? [] {
            guard item.itemIdentifier == Self.controlsItem, let view = item.view
            else { continue }

            view.invalidateIntrinsicContentSize()
            view.layoutSubtreeIfNeeded()
            // The intrinsic size rather than the fitting one: the fitting
            // size solves the constraint set below and would therefore only
            // ever report the width this method last handed out.
            let intrinsic = view.intrinsicContentSize.width
            let width = intrinsic == NSView.noIntrinsicMetric ? view.fittingSize.width : intrinsic

            if let constraint = toolbarWidths[item.itemIdentifier] {
                constraint.constant = width
            } else {
                let constraint = view.widthAnchor.constraint(equalToConstant: width)
                constraint.isActive = true
                toolbarWidths[item.itemIdentifier] = constraint
            }
            total += width + Self.toolbarItemGap
        }
        // Only when it has moved. This runs on every pass of the
        // observation now, and writing the same number back would ask
        // everything reading it to draw itself again for nothing.
        if state.toolbarControlsWidth != total { state.toolbarControlsWidth = total }
    }

    /// What the system leaves between two toolbar items, measured from the
    /// gap between the grouping switch and the menus beside it.
    private static let toolbarItemGap: CGFloat = 12

    /// `@Observable` has no publisher, so the tracking closure re-arms itself.
    private func observeSelection() {
        withObservationTracking {
            _ = state.sidebarSelection
            _ = state.inspectedPullRequestID
            _ = state.inspectedIssueID
            _ = state.inspectedNotificationID
            _ = state.openedDiffs
            // The overlay is opened from a row that already has the files,
            // but a reload can replace them underneath it.
            _ = state.changedFiles
            _ = state.approval
            _ = state.merging
            // A remark written into the diff has to appear in it, and the
            // overlay is rebuilt rather than mutated.
            _ = state.reviewDrafts
            _ = state.pullRequestDetails
            _ = state.mergeRequirements
            _ = state.issueDetails
            _ = state.notificationThreads
            // The workload chart's pane follows a bar rather than a row, and
            // a reload of the chart can take that bar away.
            _ = state.workloadSelection
            _ = state.dashboard
            // A thread marked read disappears, and the pane describing it
            // has to go with it. So does an issue that is no longer assigned.
            _ = state.notifications
            _ = state.listPullRequests
            _ = state.listIssues
            // A list can be renamed, reordered or deleted while the window
            // is open, and the title bar follows it.
            _ = state.settings.savedLists
            // Changed from the View menu while a diff is on screen, which is
            // the only sensible moment to change it: the overlay is rebuilt
            // rather than left at the size it was opened with.
            _ = state.settings.diffFontSize
            _ = state.settings.showsDiffLineNumbers
            _ = state.settings.diffLayout
            // Reading one file at a time or all of them, which has to be
            // in this list for the same reason the layout is: the
            // control that changes it sits in the diff, and the diff is
            // rebuilt rather than told.
            _ = state.settings.diffPaging
            // Whether the strip of facts is beside the diff, for the same
            // reason again: the control that opens it is in the diff's own
            // header.
            _ = state.settings.showsDiffInspector
            // The diff is open before the comments arrive, so it has to be
            // rebuilt when they do. The same goes for a file fetched to
            // fill the gaps between its hunks.
            _ = state.reviewThreads
            _ = state.readingSince
            _ = state.changesSince
            _ = state.readingCommits
            _ = state.commitChanges
            _ = state.settings.hidesWhitespaceChanges
            _ = state.fileContents
            _ = state.fileContentsInFlight
            // Puts a chip among the toolbar's controls, which changes how
            // much room they need.
            _ = state.legendFilter
            _ = state.labelFilter
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                self.selectionDidChange()
                // The controls can change without the list changing: a
                // legend symbol pressed puts a chip among them, and a
                // refresh can bring the drafts switch with it. A
                // view-based toolbar item keeps whatever width it was
                // last given, so one measured before any of that cut the
                // new control off mid-word -- and the old one with it.
                DispatchQueue.main.async { [weak self] in self?.resizeToolbarItems() }
                self.updateTitle()
                self.syncInspector()
                self.syncReviewWindow()
                self.syncToolbarControls()
                self.observeSelection()
            }
        }
    }

    // MARK: - Inspector

    /// Adds or removes the detail pane as a third column, following the
    /// selection.
    private func syncInspector() {
        guard let split = splitViewController else { return }

        // The lists are bound straight to their selection, so the arrow keys
        // can move it without anything having asked for the payload yet.
        switch state.sidebarSelection {
        case .list:
            switch state.selectedList?.content {
            case .pullRequests:
                if let id = state.inspectedPullRequestID {
                    controller.loadDetailIfNeeded(for: id)
                }
            case .issues:
                if let id = state.inspectedIssueID {
                    controller.loadIssueDetailIfNeeded(for: id)
                }
            case nil:
                break
            }
        case .mentions:
            if let item = state.inspectedNotification {
                controller.loadPreviewIfNeeded(for: item)
                controller.loadThreadIfNeeded(for: item)
            }
        case .dashboard, .trends, .myTrends, .settings:
            break
        }

        guard state.hasInspectorContent else {
            if let inspectorItem {
                split.removeSplitViewItem(inspectorItem)
                self.inspectorItem = nil
                syncInspectorSeparator()
            }
            return
        }

        // Already open: InspectorColumn follows the selection on its own.
        // Swapping the view controller here instead would tear down a hosting
        // view that AppKit still holds tooltip tracking for, and the tooltip
        // manager reads freed memory on the next pointer move.
        guard inspectorItem == nil else { return }

        let hosting = NSHostingController(
            rootView: InspectorColumn(state: state, controller: controller)
        )
        // The pane publishes no size of its own to Auto Layout.
        //
        // A hosting controller publishes its minimum, intrinsic and
        // maximum by default, and AppKit grows the window to satisfy the
        // minimum. The pane holds whatever an issue happens to carry, so
        // that made the window's height an issue's business: a pentest
        // epic with twenty-two linked pull requests in its header took
        // the window from 680 points to 2067 and off the bottom of the
        // screen. Whatever does not fit is what the pane's scroll view is
        // for.
        hosting.sizingOptions = []
        let newItem = NSSplitViewItem(inspectorWithViewController: hosting)
        // A floor but no ceiling. The pane holds a description, a
        // conversation and a list of files, all of which read better
        // wider, and on a large screen there is room to spare -- the cap
        // of four hundred points was a guess about how much anybody would
        // want, which is not a thing to guess about. The drag stops on its
        // own when the content column reaches its own minimum.
        //
        // Both ends have to be said out loud. An inspector item arrives
        // with its thickness fixed and, in AppKit's own words, is "not
        // resizable by default": leaving the maximum alone does not mean
        // no maximum, it means the 270 it came with. Dropping the line
        // that said 400 therefore made the pane narrower-minded, not
        // wider -- a maximum below the minimum is a pane nailed to one
        // width. Unspecified is what no ceiling is actually called.
        //
        // The floor is where the pane opens, since nothing else now says
        // how wide it should start: four hundred, the width it has always
        // had. It is also as narrow as it goes, which is the one thing
        // this trade costs.
        newItem.minimumThickness = 400
        // No ceiling of its own -- `capInspectorWidth` puts one there and
        // keeps moving it, since how wide this may be is a question about
        // the window rather than about the pane. It has to be said out
        // loud all the same: an inspector item arrives with its thickness
        // fixed and, in AppKit's own words, is "not resizable by
        // default", so leaving the maximum alone does not mean no maximum,
        // it means the 270 it came with.
        newItem.maximumThickness = NSSplitViewItem.unspecifiedDimension
        // Between the sidebar and the middle: a wider window should not
        // quietly undo the width a drag set here, but if something has to
        // give it is still not the sidebar.
        newItem.holdingPriority = .defaultLow + 5
        // The pane is put up and taken away by the app -- the item is
        // added when a row is inspected and removed when none is -- so it
        // should not also shut under the pointer. That would be a second
        // state the rest of the code knows nothing about. The drag stops
        // where the content column needs the room instead.
        newItem.canCollapse = false
        // Room first, pane second. The other way round -- which is how
        // this was written -- left the three columns squeezed into a
        // window too narrow for them for as long as it took to widen,
        // and AppKit takes that shortfall out of the sidebar whatever
        // its holding priority says. Recorded: the sidebar gave up
        // eight points, grew a scroll bar, and took them back when the
        // window arrived. That is the flicker, and it is only ever the
        // first time, because afterwards the window is already wide
        // enough and nothing has to be widened.
        ensureRoomForInspector()
        split.addSplitViewItem(newItem)
        inspectorItem = newItem
        syncInspectorSeparator()
        capInspectorWidth()
    }

    /// Keeps the toolbar's inspector separator with the pane it tracks.
    ///
    /// It is what holds the list's controls over the list: with the pane
    /// open they end at its divider rather than floating at the window's
    /// edge above a pane they have nothing to do with. Without a pane it
    /// has no divider to find and would sit at an arbitrary position, so it
    /// is added and removed along with the pane itself.
    private func syncInspectorSeparator() {
        guard let toolbar = window?.toolbar else { return }
        let index = toolbar.items.firstIndex { $0.itemIdentifier == .inspectorTrackingSeparator }

        if inspectorItem != nil {
            guard index == nil else { return }
            toolbar.insertItem(withItemIdentifier: .inspectorTrackingSeparator, at: toolbar.items.count)
        } else if let index {
            toolbar.removeItem(at: index)
        }
    }

    /// Widens the window when the detail pane opens into one too narrow to
    /// hold three columns, rather than squeezing the list to shreds.
    private func ensureRoomForInspector() {
        guard let window, window.frame.width < Self.widthWithInspector else { return }
        var frame = window.frame
        let available = window.screen?.visibleFrame ?? frame
        frame.size.width = Self.widthWithInspector
        if frame.maxX > available.maxX {
            frame.origin.x = max(available.minX, available.maxX - frame.width)
        }
        // Not animated. The pane is added the moment this returns, and
        // an animation returns before the window has arrived -- so the
        // pane would still be built into a window that is only part of
        // the way there. One step, then the pane.
        window.setFrame(frame, display: true)
    }

    private static let widthWithInspector: CGFloat = 1180

    // MARK: - Toolbar

    private static let controlsItem = NSToolbarItem.Identifier("controls")

    public func toolbarAllowedItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        toolbarDefaultItemIdentifiers(toolbar) + [.inspectorTrackingSeparator]
    }

    public func toolbarDefaultItemIdentifiers(_ toolbar: NSToolbar) -> [NSToolbarItem.Identifier] {
        // The tracking separator pins the toolbar's divider to the
        // sidebar's, which is the reason this window is built on a split
        // view controller. The inspector's own separator is not here: it
        // comes and goes with the detail pane, since with no pane to track
        // it still takes a position in the toolbar and pushes the controls
        // away from the edge.
        [
            .toggleSidebar,
            .sidebarTrackingSeparator,
            .flexibleSpace,
            Self.controlsItem,
        ]
    }

    public func toolbar(
        _ toolbar: NSToolbar,
        itemForItemIdentifier identifier: NSToolbarItem.Identifier,
        willBeInsertedIntoToolbar flag: Bool
    ) -> NSToolbarItem? {
        let item = NSToolbarItem(itemIdentifier: identifier)

        switch identifier {
        case Self.controlsItem:
            let hosting = NSHostingView(rootView: ToolbarControls(state: state, controller: controller))
            hosting.sizingOptions = [.intrinsicContentSize]
            item.view = hosting
            item.visibilityPriority = .high
        default:
            return nil
        }

        return item
    }

    // MARK: - Window lifecycle

    public func windowDidBecomeMain(_ notification: Notification) {
        syncTabBar()
    }

    /// A tab bar coming or going is not a resize.
    ///
    /// `windowDidResize` was the obvious hook and the wrong one: the
    /// window's frame does not change when the bar appears, only the room
    /// left below the title bar does. `contentLayoutRect` is exactly that
    /// room, and it is observable.
    private func observeTabBar() {
        guard let window else { return }
        layoutObservation = window.observe(
            \.contentLayoutRect, options: [.initial, .new]
        ) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.syncTabBar() }
        }
    }

    private func syncTabBar() {
        let visible = window?.tabGroup?.isTabBarVisible ?? false
        if state.isTabBarVisible != visible { state.isTabBarVisible = visible }
    }

    public func windowWillClose(_ notification: Notification) {
        NotificationCenter.default.removeObserver(self, name: NSView.boundsDidChangeNotification, object: nil)

        // Back to an agent once nothing is left on screen. Deferred because
        // the window is still closing at this point, and switching policy
        // mid-close leaves the Dock icon behind.
        DispatchQueue.main.async { [weak self] in
            self?.dropToAccessoryIfNothingIsLeft()
        }
    }
}
