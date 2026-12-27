import AppKit
import SwiftUI

/// The application's main menu.
///
/// A menu bar agent normally has no menu at all. This app builds one because
/// its window is meant to behave like an ordinary application window: the
/// standard shortcuts (Cmd+, Cmd+W, Cmd+Q) belong to menu items, and the Edit
/// menu is what makes copy and paste work in the token field.
@MainActor
enum AppMenu {
    static func build(
        appName: String,
        openSettings: @escaping () -> Void,
        showChangelog: @escaping () -> Void,
        unseenChangelog: @escaping () -> String?,
        refresh: @escaping () -> Void,
        moveDetail: @escaping (Int) -> Void,
        closeDetail: @escaping () -> Void,
        changeDiffFontSize: @escaping (Double) -> Void,
        resetDiffFontSize: @escaping () -> Void,
        showsDiffLineNumbers: @escaping () -> Bool,
        toggleDiffLineNumbers: @escaping () -> Void,
        showsDiffInspector: @escaping () -> Bool,
        toggleDiffInspector: @escaping () -> Void,
        diffLayout: @escaping () -> DiffLayout,
        setDiffLayout: @escaping (DiffLayout) -> Void,
        diffPaging: @escaping () -> DiffPaging,
        setDiffPaging: @escaping (DiffPaging) -> Void,
        stepDiffFile: @escaping (Int) -> Void,
        canStepDiffFile: @escaping () -> Bool,
        jumpInDiff: @escaping (DiffJump) -> Void,
        canJumpInDiff: @escaping () -> Bool,
        openPullRequest: @escaping () -> Void,
        reviewSelection: @escaping () -> Void,
        selectedForReview: @escaping () -> Int
    ) -> NSMenu {
        let main = NSMenu()

        main.addItem(applicationMenu(
            appName: appName,
            openSettings: openSettings,
            showChangelog: showChangelog,
            unseenChangelog: unseenChangelog
        ))
        main.addItem(
            fileMenu(
                openPullRequest: openPullRequest,
                reviewSelection: reviewSelection, selectedForReview: selectedForReview
            )
        )
        main.addItem(editMenu())
        main.addItem(viewMenu(
            refresh: refresh,
            moveDetail: moveDetail,
            closeDetail: closeDetail,
            changeDiffFontSize: changeDiffFontSize,
            resetDiffFontSize: resetDiffFontSize,
            showsDiffLineNumbers: showsDiffLineNumbers,
            toggleDiffLineNumbers: toggleDiffLineNumbers,
            showsDiffInspector: showsDiffInspector,
            toggleDiffInspector: toggleDiffInspector,
            diffLayout: diffLayout,
            setDiffLayout: setDiffLayout,
            diffPaging: diffPaging,
            setDiffPaging: setDiffPaging,
            stepDiffFile: stepDiffFile,
            canStepDiffFile: canStepDiffFile,
            jumpInDiff: jumpInDiff,
            canJumpInDiff: canJumpInDiff
        ))
        main.addItem(windowMenu())

        return main
    }

    // MARK: - Menus

    private static func applicationMenu(
        appName: String,
        openSettings: @escaping () -> Void,
        showChangelog: @escaping () -> Void,
        unseenChangelog: @escaping () -> String?
    ) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: appName)

        menu.addItem(ActionItem(title: "About \(appName)", keyEquivalent: "") {
            NSApp.orderFrontStandardAboutPanel(options: AboutPanel.options())
        })
        // After an update the item says which version it would show and
        // carries the system's badge, so the one place the changelog lives
        // is also the place that says there is something new in it.
        let whatsNew = ActionItem(title: "What's New\u{2026}", keyEquivalent: "", action: showChangelog)
        whatsNew.name = {
            unseenChangelog().map { "What's New in \($0)\u{2026}" } ?? "What's New\u{2026}"
        }
        whatsNew.mark = { unseenChangelog() == nil ? nil : "New" }
        menu.addItem(whatsNew)
        menu.addItem(.separator())

        // The native home for Cmd+, replacing the event monitor.
        let settings = ActionItem(title: "Settings…", keyEquivalent: ",", action: openSettings)
        menu.addItem(settings)
        menu.addItem(.separator())

        let services = NSMenu(title: "Services")
        let servicesItem = NSMenuItem(title: "Services", action: nil, keyEquivalent: "")
        servicesItem.submenu = services
        menu.addItem(servicesItem)
        NSApp.servicesMenu = services
        menu.addItem(.separator())

        menu.addItem(
            withTitle: "Hide \(appName)",
            action: #selector(NSApplication.hide(_:)),
            keyEquivalent: "h"
        )
        let hideOthers = NSMenuItem(
            title: "Hide Others",
            action: #selector(NSApplication.hideOtherApplications(_:)),
            keyEquivalent: "h"
        )
        hideOthers.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(hideOthers)
        menu.addItem(
            withTitle: "Show All",
            action: #selector(NSApplication.unhideAllApplications(_:)),
            keyEquivalent: ""
        )
        menu.addItem(.separator())

        // Command-Q puts the window away; it does not end the app. This
        // one lives in the menu bar, where its whole job is to keep
        // watching after you have finished looking -- and the keystroke
        // every Mac user presses to clear a window off the screen should
        // not also stop it doing that. Quitting is still here, a modifier
        // further, and in the menu bar's own popover.
        menu.addItem(
            withTitle: "Close Window",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "q"
        )

        let quit = menu.addItem(
            withTitle: "Quit \(appName)",
            action: #selector(NSApplication.terminate(_:)),
            keyEquivalent: "q"
        )
        quit.keyEquivalentModifierMask = [.command, .option]

        item.submenu = menu
        return item
    }

    private static func fileMenu(
        openPullRequest: @escaping () -> Void,
        reviewSelection: @escaping () -> Void,
        selectedForReview: @escaping () -> Int
    ) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "File")

        menu.addItem(ActionItem(
            title: "Open Pull Request\u{2026}", keyEquivalent: "o", action: openPullRequest
        ))

        // One tab per selected row. Named for how many there are, because
        // a command that opens twelve windows should say twelve before it
        // is pressed and not afterwards.
        let review = ActionItem(
            title: "Review Selected", keyEquivalent: "r", action: reviewSelection
        )
        review.keyEquivalentModifierMask = [.command, .shift]
        review.name = {
            switch selectedForReview() {
            case 0, 1: "Review Selected Pull Request"
            case let many: "Review \(many) Selected Pull Requests"
            }
        }
        review.canRun = { selectedForReview() > 0 }
        menu.addItem(review)
        menu.addItem(.separator())

        menu.addItem(
            withTitle: "Close",
            action: #selector(NSWindow.performClose(_:)),
            keyEquivalent: "w"
        )
        item.submenu = menu
        return item
    }

    /// Without this menu, Cmd+C and Cmd+V do nothing in text fields.
    private static func editMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Edit")

        menu.addItem(withTitle: "Undo", action: Selector(("undo:")), keyEquivalent: "z")
        let redo = NSMenuItem(title: "Redo", action: Selector(("redo:")), keyEquivalent: "z")
        redo.keyEquivalentModifierMask = [.command, .shift]
        menu.addItem(redo)
        menu.addItem(.separator())

        menu.addItem(withTitle: "Cut", action: #selector(NSText.cut(_:)), keyEquivalent: "x")
        menu.addItem(withTitle: "Copy", action: #selector(NSText.copy(_:)), keyEquivalent: "c")
        menu.addItem(withTitle: "Paste", action: #selector(NSText.paste(_:)), keyEquivalent: "v")
        menu.addItem(
            withTitle: "Select All",
            action: #selector(NSText.selectAll(_:)),
            keyEquivalent: "a"
        )

        item.submenu = menu
        return item
    }

    private static func key(for jump: DiffJump) -> String {
        switch jump {
        case .nextConversation: String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case .previousConversation: String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case .nextUnviewed: String(UnicodeScalar(NSRightArrowFunctionKey)!)
        case .viewedAndNext: "v"
        case .nextChange: String(UnicodeScalar(NSDownArrowFunctionKey)!)
        case .previousChange: String(UnicodeScalar(NSUpArrowFunctionKey)!)
        case .back: "["
        case .forward: "]"
        case .quickOpen: "o"
        case .definition: "j"
        case .lastChange, .blame: "b"
        case .openInEditor: "e"
        }
    }

    private static func modifiers(for jump: DiffJump) -> NSEvent.ModifierFlags {
        switch jump {
        // Beside Option and the other two arrows, which are the files.
        case .nextChange, .previousChange: [.option]
        case .back, .forward: [.command]
        case .quickOpen: [.command, .shift]
        case .blame: [.command, .option]
        default: [.control, .command]
        }
    }

    private static func viewMenu(
        refresh: @escaping () -> Void,
        moveDetail: @escaping (Int) -> Void,
        closeDetail: @escaping () -> Void,
        changeDiffFontSize: @escaping (Double) -> Void,
        resetDiffFontSize: @escaping () -> Void,
        showsDiffLineNumbers: @escaping () -> Bool,
        toggleDiffLineNumbers: @escaping () -> Void,
        showsDiffInspector: @escaping () -> Bool,
        toggleDiffInspector: @escaping () -> Void,
        diffLayout: @escaping () -> DiffLayout,
        setDiffLayout: @escaping (DiffLayout) -> Void,
        diffPaging: @escaping () -> DiffPaging,
        setDiffPaging: @escaping (DiffPaging) -> Void,
        stepDiffFile: @escaping (Int) -> Void,
        canStepDiffFile: @escaping () -> Bool,
        jumpInDiff: @escaping (DiffJump) -> Void,
        canJumpInDiff: @escaping () -> Bool
    ) -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "View")
        menu.addItem(ActionItem(title: "Refresh", keyEquivalent: "r", action: refresh))
        menu.addItem(.separator())

        // The list moves the detail pane with the plain arrow keys while it
        // has focus. These do the same from anywhere in the window, and are
        // where someone looks to find out that it can be done at all.
        // Named for the list rather than for pull requests: the mentions
        // move the same way.
        let next = ActionItem(
            title: "Next in List",
            keyEquivalent: String(UnicodeScalar(NSDownArrowFunctionKey)!),
            action: { moveDetail(1) }
        )
        next.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(next)

        let previous = ActionItem(
            title: "Previous in List",
            keyEquivalent: String(UnicodeScalar(NSUpArrowFunctionKey)!),
            action: { moveDetail(-1) }
        )
        previous.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(previous)

        let close = ActionItem(title: "Close Details", keyEquivalent: "i", action: closeDetail)
        close.keyEquivalentModifierMask = [.command, .option]
        menu.addItem(close)
        menu.addItem(.separator())

        // The shortcuts every reader already has in their fingers, and the
        // only reason the size is worth changing from a menu at all: it is
        // decided while looking at the code, not in a settings window with
        // no code on screen. They stay enabled at the ends of the range so
        // the size in Settings is not the only place the limit is visible.
        menu.addItem(ActionItem(title: "Larger Diff Text", keyEquivalent: "+") {
            changeDiffFontSize(1)
        })
        menu.addItem(ActionItem(title: "Smaller Diff Text", keyEquivalent: "-") {
            changeDiffFontSize(-1)
        })
        menu.addItem(ActionItem(
            title: "Actual Size", keyEquivalent: "0", action: resetDiffFontSize
        ))

        // One ticked item per layout rather than a single "Side by Side"
        // switch: with two of them the menu says which one is in use, and
        // picking the one already ticked is a harmless no-op rather than a
        // way to end up in the other.
        for option in DiffLayout.allCases {
            let item = ActionItem(
                title: option.label, keyEquivalent: "", action: { setDiffLayout(option) }
            )
            item.isOn = { diffLayout() == option }
            menu.addItem(item)
        }

        // Here rather than on the buttons in the diff itself: a key
        // equivalent on a SwiftUI button inside a hosted view only fires
        // while that view holds the keyboard, and the overlay never
        // does -- which is why the arrows did nothing.
        let back = ActionItem(
            title: "Previous File", keyEquivalent: String(UnicodeScalar(NSLeftArrowFunctionKey)!)
        ) { stepDiffFile(-1) }
        back.keyEquivalentModifierMask = [.option]
        back.canRun = canStepDiffFile
        menu.addItem(back)

        let on = ActionItem(
            title: "Next File", keyEquivalent: String(UnicodeScalar(NSRightArrowFunctionKey)!)
        ) { stepDiffFile(1) }
        on.keyEquivalentModifierMask = [.option]
        on.canRun = canStepDiffFile
        menu.addItem(on)

        // By what is left to do rather than by what comes next. A control
        // key further than anything typed, so they work from inside a
        // half-written remark too.
        menu.addItem(.separator())
        for jump in DiffJump.allCases {
            let item = ActionItem(
                title: jump.label, keyEquivalent: key(for: jump), action: { jumpInDiff(jump) }
            )
            item.keyEquivalentModifierMask = modifiers(for: jump)
            item.canRun = jump.yieldsToTyping ? canStepDiffFile : canJumpInDiff
            menu.addItem(item)
        }

        menu.addItem(.separator())

        // The same shape for the same reason: two ticked items say which
        // way the diff is being read, where one switch would only say
        // what pressing it does.
        for option in DiffPaging.allCases {
            let item = ActionItem(
                title: option.label, keyEquivalent: "", action: { setDiffPaging(option) }
            )
            item.isOn = { diffPaging() == option }
            menu.addItem(item)
        }

        // Ticked rather than renamed to "Hide Line Numbers": a menu item
        // whose title flips says what pressing it does but never what the
        // diff is doing now, and this one is also set from Settings, where
        // it is a switch.
        let numbers = ActionItem(
            title: "Show Line Numbers", keyEquivalent: "", action: toggleDiffLineNumbers
        )
        numbers.isOn = showsDiffLineNumbers
        menu.addItem(numbers)

        // The strip of facts beside a review. In the menu as well as on
        // the button in the diff's own header, because that is where the
        // other switches about a diff already are -- and because a menu
        // item can be reached from the keyboard.
        let inspector = ActionItem(
            title: "Show Pull Request Details", keyEquivalent: "i",
            action: toggleDiffInspector
        )
        inspector.keyEquivalentModifierMask = [.command, .option]
        inspector.isOn = showsDiffInspector
        menu.addItem(inspector)
        menu.addItem(.separator())
        menu.addItem(
            withTitle: "Toggle Sidebar",
            action: #selector(NSSplitViewController.toggleSidebar(_:)),
            keyEquivalent: "s"
        )
        item.submenu = menu
        return item
    }

    private static func windowMenu() -> NSMenuItem {
        let item = NSMenuItem()
        let menu = NSMenu(title: "Window")
        menu.addItem(
            withTitle: "Minimize",
            action: #selector(NSWindow.performMiniaturize(_:)),
            keyEquivalent: "m"
        )
        menu.addItem(withTitle: "Zoom", action: #selector(NSWindow.performZoom(_:)), keyEquivalent: "")
        item.submenu = menu
        NSApp.windowsMenu = menu
        return item
    }
}

/// A menu item that runs a closure, since the standard items all need a
/// responder-chain selector.
@MainActor
private final class ActionItem: NSMenuItem, NSMenuItemValidation {
    private let handler: () -> Void

    /// Whether the item should carry a tick, asked each time the menu is
    /// about to be shown.
    ///
    /// Asked rather than stored: the same preference is set from Settings
    /// too, and a tick written once at launch would be wrong from the first
    /// time it was changed anywhere else.
    var isOn: (() -> Bool)?

    /// Whether it can be used at all, asked at the same moment.
    ///
    /// Worth having for its side effect as much as for the grey: a
    /// disabled item does not swallow its key equivalent, so \u{2325}\u{2190} stays
    /// the word-left it has always been while somebody is typing a
    /// review remark, and only steps through files when nothing is being
    /// written.
    var canRun: (() -> Bool)?

    /// What it should be called this time, where that depends on what is
    /// selected. "Review 3 Pull Requests" says how many will open before
    /// anything does, which is the one moment that is worth knowing.
    var name: (() -> String)?

    /// What the system's own badge on the right of the item should say,
    /// or nothing for no badge. Asked with the others, for the same
    /// reason: it goes as soon as the item has been used.
    var mark: (() -> String?)?

    init(title: String, keyEquivalent: String, action: @escaping () -> Void) {
        handler = action
        super.init(title: title, action: #selector(run), keyEquivalent: keyEquivalent)
        target = self
    }

    @available(*, unavailable)
    required init(coder: NSCoder) {
        fatalError("not supported")
    }

    /// AppKit asks the target this before drawing the item, which is the
    /// one moment the answer is certain to be current.
    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if let isOn { item.state = isOn() ? .on : .off }
        if let name { item.title = name() }
        if let mark { item.badge = mark().map { NSMenuItemBadge(string: $0) } }
        return canRun?() ?? true
    }

    @objc private func run() {
        handler()
    }
}

/// What the About panel says.
///
/// Filled in rather than left to the bundle: the standard panel shows the
/// name, the icon and the version on its own, and then an empty box where
/// anyone opening it is looking for what the thing is and what they may do
/// with it.
enum AboutPanel {
    static let repository = "https://github.com/sidler/GitHubMonitor"
    static let page = "https://sidler.github.io/GitHubMonitor/"

    static func options() -> [NSApplication.AboutPanelOptionKey: Any] {
        [
            .credits: credits(),
            .applicationName: "GitHub Monitor",
        ]
    }

    /// The panel renders an attributed string, so the text is built rather
    /// than loaded from a Credits file the Makefile would have to copy.
    static func credits() -> NSAttributedString {
        let body = NSMutableAttributedString()

        body.append(line(
            "A menu bar app for the GitHub work waiting on you: the reviews, "
                + "the issues and the mentions, with the diffs and the "
                + "approving close enough that most of it needs no browser.",
            size: 11
        ))
        body.append(line("", size: 5))
        // The licence and the copyright come from the bundle, which the
        // panel prints under this of its own accord -- saying either here
        // as well put the same sentence on screen twice.
        // Two places, because they answer different questions: the page is
        // for somebody deciding whether to keep the app, the repository for
        // somebody who already has.
        body.append(line("What it does", size: 11))
        body.append(link(page))
        body.append(line("", size: 5))
        body.append(line("Source at", size: 11))
        body.append(link(repository))

        return body
    }

    private static func line(
        _ text: String, size: CGFloat, colour: NSColor = .labelColor
    ) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return NSAttributedString(
            string: text + "\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: size),
                .foregroundColor: colour,
                .paragraphStyle: paragraph,
            ]
        )
    }

    private static func link(_ url: String) -> NSAttributedString {
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        return NSAttributedString(
            string: url + "\n",
            attributes: [
                .font: NSFont.systemFont(ofSize: 11),
                .link: URL(string: url) as Any,
                .paragraphStyle: paragraph,
            ]
        )
    }
}

/// The window that shows the changelog.
///
/// One window, kept between openings rather than rebuilt: reopening should
/// bring back what was there, scroll position and all, the way the About
/// panel does.
@MainActor
enum ChangelogWindow {
    private static var window: NSWindow?

    /// Opening it is what counts as having read it: the dot on the menu
    /// item and the row in the panel go at the same moment, whichever of
    /// them was pressed.
    static func show(settings: Settings) {
        settings.seenChangelogVersion = Changelog.shipped

        if let window {
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }

        let text = Changelog.text()
        let created = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 560, height: 520),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        created.title = Changelog.newestVersion(in: text)
            .map { "What's New in \($0)" } ?? "What's New"
        created.contentViewController = NSHostingController(
            rootView: ChangelogView(text: text)
        )
        // Set after the controller, because assigning one resizes the window
        // to what SwiftUI asks for -- and a scroll view asks for almost no
        // width, which is how this opened two pixels wide.
        created.setContentSize(NSSize(width: 560, height: 520))
        // Closing it should put it away, not destroy it under the reference
        // held here.
        created.isReleasedWhenClosed = false
        created.center()
        created.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        window = created
    }
}
