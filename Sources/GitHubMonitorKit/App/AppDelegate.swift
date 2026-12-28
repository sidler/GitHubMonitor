import AppKit

@MainActor
public final class AppDelegate: NSObject, NSApplicationDelegate {
    private var statusItemController: StatusItemController?
    private var mainWindowController: MainWindowController?
    private var refreshController: RefreshController?
    private var updateChecker: UpdateChecker?
    /// Held here because the notification centre does not hold it.
    private var notificationResponder: NotificationResponder?
    /// Links that arrived before the account was read.
    private var linksWaiting: [URL] = []
    private var started = false
    private let state = AppState(settings: Settings())

    public override init() {
        super.init()
    }

    /// Development switches, accepted both as environment variables and as
    /// launch arguments. `open` forwards arguments but not the environment,
    /// and launching through `open` matters because a process started as a
    /// child of a shell is attributed to that shell by tools like Little
    /// Snitch.
    private func devOption(_ name: String) -> String? {
        if let value = ProcessInfo.processInfo.environment[name] { return value }
        let flag = "--\(name.lowercased().replacingOccurrences(of: "ghm_", with: ""))"
        let arguments = ProcessInfo.processInfo.arguments
        guard let index = arguments.firstIndex(of: flag) else { return nil }
        // A bare flag means "on"; a following value overrides it.
        let next = arguments.index(after: index)
        guard next < arguments.endIndex, !arguments[next].hasPrefix("--") else { return "1" }
        return arguments[next]
    }

    /// How long the pointer has to rest before a tooltip appears, in
    /// milliseconds.
    ///
    /// The system waits far longer, which is right for a word processor and
    /// wrong for a row of status symbols: every one of them has a tooltip
    /// that is the only place its meaning is written down, and waiting out
    /// the system delay for each is how somebody stops asking.
    ///
    /// Registered rather than written: this is a default AppKit reads on
    /// the way past, and the app has no business leaving it in the user's
    /// own preferences.
    static let toolTipDelay = 300

    public func applicationDidFinishLaunching(_ notification: Notification) {
        UserDefaults.standard.register(defaults: ["NSInitialToolTipDelay": Self.toolTipDelay])

        // A fresh install has nothing to announce: the changelog is new to
        // the machine, not newer than anything read on it. Record what it
        // shipped with so that the next update is the first thing marked.
        if state.settings.seenChangelogVersion == nil {
            state.settings.seenChangelogVersion = Changelog.shipped
        }

        let refresh = RefreshController(state: state)
        refreshController = refresh

        let windowController = MainWindowController(state: state, controller: refresh)
        mainWindowController = windowController
        statusItemController = StatusItemController(
            state: state,
            controller: refresh,
            openMainWindow: { windowController.show() }
        )

        let responder = NotificationResponder { [weak windowController] target in
            windowController?.open(target)
        }
        notificationResponder = responder
        Notifier.deliver(to: responder)

        // A real menu, so the standard shortcuts are where macOS expects
        // them and text fields get working copy and paste.
        NSApp.mainMenu = AppMenu.build(
            appName: "GitHub Monitor",
            openSettings: { windowController.show(selecting: .settings) },
            showChangelog: { [state] in ChangelogWindow.show(settings: state.settings) },
            unseenChangelog: { [state] in state.settings.unseenChangelogVersion },
            refresh: { Task { await refresh.refreshShown() } },
            moveDetail: { refresh.moveInspection(by: $0) },
            closeDetail: { refresh.closeInspector() },
            changeDiffFontSize: { [state] step in state.settings.changeDiffFontSize(by: step) },
            resetDiffFontSize: { [state] in state.settings.resetDiffFontSize() },
            showsDiffLineNumbers: { [state] in state.settings.showsDiffLineNumbers },
            toggleDiffLineNumbers: { [state] in
                state.settings.showsDiffLineNumbers.toggle()
            },
            showsDiffInspector: { [state] in state.settings.showsDiffInspector },
            toggleDiffInspector: { [state] in
                state.settings.showsDiffInspector.toggle()
            },
            diffLayout: { [state] in state.settings.diffLayout },
            setDiffLayout: { [state] layout in state.settings.diffLayout = layout },
            diffPaging: { [state] in state.settings.diffPaging },
            setDiffPaging: { [state] paging in state.settings.diffPaging = paging },
            stepDiffFile: { [windowController] step in
                // Addressed to one review, not broadcast. With several
                // windows open an unaddressed notification reached every
                // one of them, so a single option-right paged all of them
                // at once -- including the ones nobody was looking at.
                guard
                    let id = windowController.reviewWindows
                        .pullRequestID(of: NSApp.keyWindow)
                else { return }
                NotificationCenter.default.post(
                    name: .diffStepFile, object: nil,
                    userInfo: ["step": step, "pullRequest": id]
                )
            },
            canStepDiffFile: { [windowController] in
                // Only while the keyboard is in a review, and not while
                // somebody is typing: a disabled item hands its key
                // equivalent back, so option-left goes on being word-left
                // in the box where a review remark is written.
                guard
                    windowController.reviewWindows
                        .pullRequestID(of: NSApp.keyWindow) != nil
                else { return false }
                return !(NSApp.keyWindow?.firstResponder is NSTextView)
            },
            jumpInDiff: { [windowController] jump in
                guard
                    let id = windowController.reviewWindows
                        .pullRequestID(of: NSApp.keyWindow)
                else { return }
                NotificationCenter.default.post(
                    name: .diffJump, object: nil,
                    userInfo: ["jump": jump.rawValue, "pullRequest": id]
                )
            },
            canJumpInDiff: { [windowController] in
                windowController.reviewWindows.pullRequestID(of: NSApp.keyWindow) != nil
            },
            openPullRequest: { windowController.askForPullRequest() },
            reviewSelection: { [state] in
                refresh.openReviews(for: state.orderedMarkedPullRequestIDs)
            },
            selectedForReview: { [state] in state.orderedMarkedPullRequestIDs.count }
        )

        // Sample data is opt-in now that real requests work, so the UI can
        // still be exercised without a token.
        if devOption("GHM_SAMPLE") != nil {
            state.isBigSample = devOption("GHM_BIG") != nil
            state.loadSampleData()
            // Development aid: what the menu bar does when a refresh fails
            // on top of counts that already arrived. Applied after the
            // sample load, which marks itself loaded.
            if let message = devOption("GHM_FAIL") {
                state.loadState = .failed(
                    message == "1" ? "The request timed out." : message
                )
            }
        } else {
            let checker = UpdateChecker(
                settings: state.settings,
                client: GitHubClient(token: nil, watch: refresh.watching())
            )
            updateChecker = checker
            checker.start()

            Task {
                // Without a token there is nothing to show and nowhere to go,
                // so put the user in front of the token field straight away.
                let isSignedIn = await refresh.start()
                if !isSignedIn { windowController.show(selecting: .settings) }
                // Clicked while the app was not running: macOS hands over
                // the link before there is an account to open it with.
                started = true
                if isSignedIn { linksWaiting.forEach { windowController.open(link: $0) } }
                linksWaiting = []
            }
        }

        // Development aid: draws the app in one theme whatever the Mac is
        // set to, so both can be looked at without changing a system-wide
        // preference. Checking a colour against the ground it lands on is
        // the reason this exists.
        if let theme = devOption("GHM_THEME") {
            NSApp.appearance = NSAppearance(named: theme == "dark" ? .darkAqua : .aqua)
        }

        // Development aid: opens the detail pane for the first row of
        // whichever list is on screen, so the pane can be inspected without
        // a click.
        // `--inspect 482` opens that one; a bare `--inspect` opens the
        // first row of whichever list is on screen.
        if let wanted = devOption("GHM_INSPECT") {
            Task { [weak self] in
                for _ in 0..<240 {
                    guard let self else { return }
                    // Mentions are not a saved list -- they come from the
                    // notifications API -- but they are a list with rows
                    // that can be inspected, and a row that grows as its
                    // comment arrives is the one case worth being able to
                    // reach without a hand on the mouse.
                    if case .mentions = state.sidebarSelection {
                        let rows = state.selectedNotifications
                        if let first = rows.first(where: { $0.id == wanted }) ?? rows.first {
                            refresh.inspect(first)
                            return
                        }
                    } else if let list = state.selectedList {
                        switch list.content {
                        case .pullRequests:
                            let rows = state.pullRequests(in: list)
                            if let first = rows.first(where: { "\($0.number)" == wanted })
                                ?? rows.first {
                                refresh.inspect(first)
                                return
                            }
                        case .issues:
                            let rows = state.issues(in: list)
                            if let first = rows.first(where: { "\($0.number)" == wanted })
                                ?? rows.first {
                                refresh.inspect(first)
                                return
                            }
                        }
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }

        // Development aid: opens a diff without a hand on the mouse.
        //
        // It picks the pull request the sample actually carries a patch
        // for rather than whichever row happens to be first, and prefers
        // one somebody left a conversation on -- the threads are drawn in
        // the diff and nowhere else, so that is what this exists to look
        // at. In a real account the patch arrives only after a row is
        // inspected, so there this lands on whatever has been opened
        // already; the sample seeds it, which is the case this is for.
        if let wanted = devOption("GHM_DIFF") {
            Task { [weak self] in
                for _ in 0..<60 {
                    guard let self else { return }
                    let talked = Set(state.reviewThreads.filter { !$0.value.isEmpty }.keys)
                    let ready = state.changedFiles
                        .compactMap { id, files -> (String, [ChangedFile])? in
                            guard case .loaded(let loaded) = files, !loaded.isEmpty else { return nil }
                            return (id, loaded)
                        }
                        .sorted { talked.contains($0.0) && !talked.contains($1.0) }

                    if let (id, files) = ready.first,
                        let item = state.allPullRequests.first(where: { $0.id == id }) {
                        refresh.inspect(item)
                        refresh.loadReviewThreadsIfNeeded(for: id)
                        // A turn of the run loop before the overlay goes
                        // up. Inspecting rebuilds the detail pane, and
                        // the overlay set in the same breath was gone
                        // again by the time anything looked.
                        try? await Task.sleep(for: .milliseconds(600))
                        guard let item = state.allPullRequests.first(where: { $0.id == id })
                        else { return }
                        // `--diff SessionFilter` opens that file; a bare
                        // `--diff` opens whichever one carries the first
                        // conversation.
                        let here = state.reviewThreads[id]?.first?.path
                        let file = files.first { $0.path.contains(wanted) }
                            ?? files.first { $0.path == here }
                            ?? files[0]
                        refresh.open(OpenedDiff(
                            pullRequestID: id, path: file.path, files: files,
                            url: item.url, commit: item.headCommit
                        ))
                        // `--draft` goes on to open the box a remark is
                        // written in, once the window carrying it is up.
                        if devOption("GHM_DRAFT") != nil {
                            // Asked for more than once: the window takes a
                            // moment to build its patch view, and how long
                            // depends on the file. The box refuses to open
                            // twice, so the extra asks cost nothing.
                            for _ in 0..<12 {
                                try? await Task.sleep(for: .milliseconds(400))
                                NotificationCenter.default.post(
                                    name: .diffOpenDraft, object: nil
                                )
                            }
                        }
                        return
                    }
                    try? await Task.sleep(for: .milliseconds(500))
                }
            }
        }

        // Development aid: lets the window and popover be opened without a
        // mouse click, e.g. for screenshots during a build.
        if let tab = devOption("GHM_OPEN") {
            // The status item has no window to anchor a popover to until the
            // first pass through the run loop.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
                switch tab {
                case "popover":
                    self?.statusItemController?.showPopover(activating: true)
                default:
                    // "settings:general" opens a specific settings tab.
                    let parts = tab.split(separator: ":", maxSplits: 1).map(String.init)
                    if parts.count == 2, let settingsTab = SettingsTab(rawValue: parts[1]) {
                        self?.state.selectedSettingsTab = settingsTab
                    }
                    windowController.show(selecting: MainWindowTab(name: parts[0]))
                }
            }
        }
    }

    /// `githubmonitor://open?url=…`, from a browser, a script or a launcher.
    ///
    /// All a link can do is open a review to read, so it needs no asking.
    public func application(_ application: NSApplication, open urls: [URL]) {
        guard started, let windows = mainWindowController else {
            linksWaiting += urls
            return
        }
        urls.forEach { windows.open(link: $0) }
    }

    /// Quitting with words still in a box asks first, the same way
    /// closing a review does. The keyboard shortcut for quit sits two
    /// keys from the one for close, and neither should be able to throw
    /// away something nobody else is keeping.
    public func applicationShouldTerminate(
        _ sender: NSApplication
    ) -> NSApplication.TerminateReply {
        guard let windows = mainWindowController?.reviewWindows, windows.isShowing
        else { return .terminateNow }
        return windows.confirmQuitting { NSApp.terminate(nil) }
            ? .terminateNow : .terminateCancel
    }

    public func applicationWillTerminate(_ notification: Notification) {
        refreshController?.stop()
        updateChecker?.stop()
    }
}
