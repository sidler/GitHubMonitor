import AppKit
import Combine
import SwiftUI

/// Every file a pull request touches, one after another, over the window.
///
/// Over the window rather than inside the detail pane: the pane is 280 to
/// 400 points wide, and a diff read three words at a time is not read. The
/// pane lists the files; this is where they are actually looked at.
///
/// Scrolled rather than paged. A review is read from top to bottom, and the
/// list on the left is a way to jump, not the only way to move: it follows
/// the scrolling as well as driving it.
struct DiffOverlay: View {
    let files: [ChangedFile]
    let pullRequest: URL
    /// Which pull request this is, so a menu command meant for the review
    /// the keyboard is in does not reach the other windows as well.
    var pullRequestID: String = ""
    /// The file to put at the top when the overlay opens. After that the
    /// overlay keeps its own place.
    let startingPath: String?
    /// How wide the file list starts, and where to write it once it has
    /// been moved. Nil leaves the divider fixed.
    var startingSidebarWidth: Double = Settings.defaultDiffSidebarWidth
    var setSidebarWidth: ((Double) -> Void)?
    let close: () -> Void
    /// The pull request being read, where one is known. Nil leaves the
    /// overlay a reader and nothing more.
    var review: ReviewActions?
    /// The pull request itself and what it answers, for the panel in the
    /// header. Nil where the overlay was opened without one.
    var subject: LinkedSubject?
    /// How large the patch text is. Read from the settings by whoever
    /// builds the overlay, so a change reaches an open diff.
    var fontSize: Double = Settings.defaultDiffFontSize
    /// Whether each line carries its number in both files.
    var showsLineNumbers: Bool = true
    /// One column or two.
    var layout: DiffLayout = .unified
    /// The conversations from the review, to draw under the lines they
    /// hang on. Empty where none arrived, or none were asked for.
    var threads: [ReviewThread] = []
    /// How to change it from the header. Nil leaves the control off, for
    /// an overlay built without anywhere to write the choice.
    var setLayout: ((DiffLayout) -> Void)?
    /// Which files have been ticked off, and how to tick one. Nil leaves
    /// the overlay a reader with no checkboxes.
    var viewed: ViewedFiles?
    /// Whether the diff is read as one scroll or a file at a time.
    var paging: DiffPaging = .scroll
    /// How to change that from the header. Nil leaves the control off,
    /// like `setLayout`.
    var setPaging: ((DiffPaging) -> Void)?
    /// What was said about the pull request rather than about a line of
    /// it, for the last entry in the tree. Nil leaves that entry off --
    /// a diff opened without a pull request behind it has no
    /// conversation to show.
    var conversation: ConversationContent?
    /// How to write the two texts on that page. Nil leaves it a reader.
    var wholeReview: WholeReviewWriting?
    /// The review being written for this pull request, if any.
    var draft: ReviewDraft?
    /// Where a full review of this pull request stands, and how to start
    /// or stop one. Nil leaves the button off, which is where there is no
    /// pull request to review.
    var fullReview: FullReviewControl?
    /// How to write into it. Nil leaves the diff a reader.
    var writing: DraftWriting?
    /// Whether the pull request has been pushed to since this diff was
    /// opened. What is on screen stays as it is; it says so instead.
    var movedOn = false
    /// Fetches the pull request again and shuts this. Nil leaves the
    /// notice without a way out.
    var reload: (() -> Void)?
    /// How to fetch the unchanged lines around a hunk. Nil leaves the
    /// patch as GitHub sent it, which is what it was.
    var expanding: FileExpanding?
    /// How to reach every file of the commit, not only the changed ones.
    /// Nil leaves the tree to the diff.
    var checkout: CheckoutAccess?
    /// Every file, where `files` has been narrowed to some of them.
    var allFiles: [ChangedFile]?
    /// The choice of narrowing it. Nil where there is nothing to choose.
    var since: SinceReview?
    /// What is known around the diff: its commits, its checks, its owners.
    /// Nil leaves it to the patches.
    var around: DiffSurroundings?
    /// What changing one's own sent comments needs. Nil leaves them to read.
    var conversationWriting: ConversationWriting?
    /// What the detail pane shows, for the strip down the right-hand
    /// side. Nil leaves the window a diff and nothing else.
    var inspector: PullRequestDetailView?
    /// Whether that strip is on screen, and how to change it. Remembered
    /// like the layout is, so it is answered once rather than per window.
    var showsInspector: Bool = false
    var setShowsInspector: ((Bool) -> Void)?
    /// How wide that strip starts, and where to write it once it has been
    /// dragged. Nil leaves the edge fixed.
    var startingInspectorWidth: Double = Settings.defaultDiffInspectorWidth
    var setInspectorWidth: ((Double) -> Void)?
    /// The remarks being written in this review.
    ///
    /// Held outside the view, by whoever owns the window. Inside it they
    /// would die with the window, and the one moment somebody must be
    /// asked about half-written remarks is the moment the window is
    /// being closed.
    @ObservedObject var boxes: DraftBoxes

    @StateObject private var open = OpenFolders()
    @StateObject private var whole = WholeFiles()
    @StateObject private var sidebar = SidebarWidth()
    @StateObject private var inspectorEdge = SidebarWidth()
    /// Which file is at the top of the column, kept here rather than in the
    /// app's state.
    ///
    /// Scrolling writes this on every frame. Through the app's state it
    /// went out to the window controller, which rebuilt the whole overlay
    /// and handed the scroll view its position again -- which SwiftUI took
    /// for an instruction and used to pull the file being read back to the
    /// top. The diff could be scrolled from file to file and barely at all
    /// within one, which with short files looked almost like scrolling.
    /// What was typed into the box over the file tree.
    @StateObject private var narrowing = TypedText()
    /// Whether the files already ticked are left out of the tree.
    @StateObject private var hidesViewed = ViewFlag()
    @StateObject private var place = DiffPlace()
    @StateObject private var asked = AskedEvent()
    @StateObject private var find = DiffFind()
    @StateObject private var browser = RepositoryBrowser()
    @StateObject private var stop = DiffStop()
    @StateObject private var trail = DiffTrail()
    @StateObject private var pointer = DiffPointer()
    @StateObject private var panel = DiffPanel()
    @StateObject private var quick = QuickOpenModel()
    @StateObject private var moves = MovedFinder()
    /// Files a tool wrote that somebody has opened all the same.
    @StateObject private var unfolded = WholeFiles()

    var body: some View {
        // The whole of whatever holds this, edge to edge. It used to be a
        // card floating on a dimmed ground, inset by thirty-six points so
        // that there was somewhere to click beside it -- which cost
        // seventy-two points of width and the same of height, about seven
        // per cent of the window, and made a diff look like a dialog to
        // dismiss rather than an hour's work. It lives in a window of its
        // own now, where the title bar is the way out and the ground
        // beside it belongs to whatever is actually behind.
        content
        .onAppear {
            // Once, so that opening on a file lands on it and scrolling
            // afterwards is nobody's business but the overlay's.
            if place.path == nil { place.go(to: startingPath) }
            sidebar.width = Settings.clampedSidebarWidth(startingSidebarWidth)
            inspectorEdge.width = Settings.clampedInspectorWidth(startingInspectorWidth)
            pointer.listen { name, from in look(up: name, from: from) }
        }
        .onDisappear { pointer.stopListening() }
        .task(id: files) { await moves.find(in: files) }
        .onReceive(NotificationCenter.default.publisher(for: .diffStepFile)) { note in
            // Only if it was addressed here. Several reviews may be open,
            // and they all listen on the same name.
            guard note.userInfo?["pullRequest"] as? String == pullRequestID else { return }
            let step = note.userInfo?["step"] as? Int ?? 1
            let next = step > 0
                ? DiffPager.file(after: place.path, in: listedFiles)
                : DiffPager.file(before: place.path, in: listedFiles)
            // Useful in both ways of reading: paging draws the next file,
            // scrolling jumps to it.
            if let next { go(to: next) }
        }
        .onReceive(NotificationCenter.default.publisher(for: .diffJump)) { note in
            guard note.userInfo?["pullRequest"] as? String == pullRequestID,
                let jump = (note.userInfo?["jump"] as? String).flatMap(DiffJump.init(rawValue:))
            else { return }
            follow(jump)
        }
        .onChange(of: isNarrowed) {
            // Narrowed or widened: the file being read stays, where it is
            // still there to be read.
            guard !listedFiles.contains(where: { $0.path == place.path }) else { return }
            place.go(to: files.first?.path)
        }
        .onChange(of: paging) {
            // Both ways, and the second one is not decoration: going
            // back to one file leaves the column with the offset it had
            // while every file was in it, which for one short file is
            // past the end of it -- a blank page with a pager over it
            // saying three of six.
            place.go(to: place.path ?? files.first?.path)
        }
        // Once the typing pauses rather than on every key: each search
        // scrolls, and a scroll per letter had the column chasing
        // destinations it was already leaving.
        // Again when the tree changes between the diff and every file:
        // what is searched changes with it.
        .task(id: "\(browsing)\u{1}\(find.isOpen)\u{1}\(find.text)") {
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            guard browsing, let checkout, find.query != nil else {
                find.search(searchFiles, fresh: true)
                return
            }
            let found = await browser.search(find.text, checkout)
            guard !Task.isCancelled else { return }
            find.show(found.hits, more: found.more, fresh: true)
        }
        // A remark added or a conversation answered moves the matches,
        // and the place is kept rather than sent back to the first.
        .onChange(of: threads) { if !browsing { find.search(searchFiles, fresh: false) } }
        .onChange(of: draft?.comments) { if !browsing { find.search(searchFiles, fresh: false) } }
        .task(id: browser.showsAll) {
            if browser.showsAll, let checkout { await browser.check(checkout, diff: allFiles ?? files) }
        }
    }

    /// Goes to the next thing still open, or says that there is none.
    private func follow(_ jump: DiffJump) {
        switch jump {
        case .nextConversation, .previousConversation:
            guard let next = DiffJumps.conversation(
                jump == .nextConversation ? 1 : -1, from: stop.last, at: place.path,
                in: DiffSearch.conversations(in: searchFiles), files: files
            ) else { return NSSound.beep() }
            trail.leave(here)
            stop.go(to: next)
        case .nextUnviewed, .viewedAndNext:
            guard let viewed else { return NSSound.beep() }
            let path = place.path
            if jump == .viewedAndNext, let path, files.contains(where: { $0.path == path }),
                viewed.state(path) != .viewed
            {
                viewed.toggle(path)
            }
            // What a tool wrote is not something left to read.
            guard let next = DiffJumps.unviewed(
                after: path, in: files.filter { $0.path == path || !isGenerated($0.path) },
                isViewed: { viewed.state($0) == .viewed }
            ) else { return NSSound.beep() }
            trail.leave(here)
            browser.viewing = nil
            go(to: next)
        case .nextChange, .previousChange:
            stepChange(jump == .nextChange ? 1 : -1)
        case .back:
            if !trail.back(from: here) { NSSound.beep() }
        case .forward:
            if !trail.forward(from: here) { NSSound.beep() }
        case .quickOpen:
            quick.open()
            if let checkout { Task { await browser.look(checkout, diff: allFiles ?? files) } }
        case .definition:
            guard let name = DiffFind.selection().flatMap(SymbolLookup.name(from:)) ?? pointer.name,
                let here
            else { return NSSound.beep() }
            look(up: name, from: here)
        case .lastChange:
            guard let here, here.line != nil else { return NSSound.beep() }
            askLastChange(of: here)
        case .blame:
            guard let around else { return NSSound.beep() }
            around.toggleBlame()
        case .openInEditor:
            // Just opened, with nothing pointed at yet: the first file.
            let first = files.first { !$0.isConversation && !isFolded($0) }.map {
                DiffLanding(path: $0.path, line: DiffJumps.firstChange(of: $0))
            }
            guard let landing = here ?? first else { return NSSound.beep() }
            edit(landing)
        }
    }

    // MARK: - Getting about

    /// Where the reader is, as closely as is known.
    private var here: DiffLanding? {
        if browsing, let path = browser.viewing {
            let line = pointer.landing.flatMap { $0.path == path && $0.isWholeFile ? $0.line : nil }
            return DiffLanding(path: path, line: line, isWholeFile: true)
        }
        if let landing = pointer.landing, !landing.isWholeFile,
            pointer.isCurrent || landing.path == place.path
        {
            return landing
        }
        return place.path.map { DiffLanding(path: $0) }
    }

    /// To the next run of changed lines. A step like scrolling is one, so
    /// it leaves nothing to go back to.
    private func stepChange(_ step: Int) {
        guard browser.viewing == nil,
            let next = DiffJumps.change(
                step, from: here, at: place.path, in: files.filter { !isFolded($0) || $0.path == here?.path }
            )
        else { return NSSound.beep() }
        trail.send(to: next)
    }

    /// Goes where the trail points: a place in the diff, or in a file of
    /// the commit where the diff does not have it.
    private func arrive(at landing: DiffLanding, with reader: ScrollViewProxy) {
        let isChanged = (allFiles ?? files).contains { $0.path == landing.path }
            || landing.path == ChangedFile.conversationPath
            || files.contains { $0.path == landing.path }
        guard isChanged, !landing.isWholeFile else {
            guard checkout != nil, browser.status == .ready else { return NSSound.beep() }
            browser.showsAll = true
            open(whole: landing.path, at: landing.line, with: reader)
            return
        }
        // Back from a file of the checkout: the diff has to be built again
        // before anything in it can be found.
        let returning = browser.viewing != nil
        browser.viewing = nil
        guard let line = landing.line, files.contains(where: { $0.path == landing.path }) else {
            arrive(at: landing.path)
            return
        }
        land(
            on: DiffHit(
                path: landing.path, place: .line(line), range: ChangedRange(location: 0, length: 0),
                anchor: line
            ),
            with: reader, arriving: returning
        )
    }

    private func isGenerated(_ path: String) -> Bool { around?.isGenerated(path) ?? false }

    /// Whether a file a tool wrote is folded away. One that somebody said
    /// something about is not: that is what there is to read in it.
    private func isTucked(_ file: ChangedFile) -> Bool {
        isGenerated(file.path) && !unfolded.holds(file.path) && !find.revealed.contains(file.path)
            && drafts(in: file.path).isEmpty && !threads.contains { $0.path == file.path }
    }

    private func isFolded(_ file: ChangedFile) -> Bool {
        isTucked(file)
            || viewed?.state(file.path).isFolded == true && !find.revealed.contains(file.path)
    }

    // MARK: - Asking about a line

    /// Looks a name up in every file of the commit, and goes to where it is
    /// declared if there is only one such place.
    private func look(up name: String, from: DiffLanding) {
        guard let checkout else { return NSSound.beep() }
        panel.content = .symbol(.init(name: name, from: from))
        Task {
            var symbol = DiffPanel.Symbol(name: name, from: from)
            do {
                let answer = try await browser.mentions(
                    of: name, from: from.path, checkout, diff: allFiles ?? files
                )
                symbol.status = answer.map { .found($0) } ?? .needsFiles
                // Asked for something else in the meantime.
                guard case .symbol(let asked) = panel.content, asked.name == name, asked.from == from
                else { return }
                panel.content = .symbol(symbol)
                if let only = answer?.definitions.first, answer?.definitions.count == 1,
                    !(only.path == from.path && from.line == DiffSpot(side: .new, number: only.line))
                {
                    visit(only)
                }
            } catch {
                symbol.status = .failed(error.localizedDescription)
                panel.content = .symbol(symbol)
            }
        }
    }

    /// Goes to a line of the commit: in the diff where the diff has it.
    private func visit(_ mention: SymbolLookup.Mention) {
        let spot = DiffSpot(side: .new, number: mention.line)
        // An older commit's lines are numbered otherwise.
        let isInDiff = around?.isPast != true
            && files.first { $0.path == mention.path }?.patch.map {
                DiffCache.shared.numbers(of: $0).contains { $0.new == mention.line }
            } ?? false
        trail.go(
            to: DiffLanding(path: mention.path, line: spot, isWholeFile: !isInDiff), from: here
        )
    }

    /// Who wrote a line before this pull request came along.
    private func askLastChange(of landing: DiffLanding) {
        guard let around, let line = landing.line else { return NSSound.beep() }
        var asked: DiffPanel.Origin?
        if landing.isWholeFile {
            // Not a line of the diff, so as it is now: what this pull
            // request did to it is part of the answer.
            asked = checkout.map {
                .init(
                    asked: landing, file: FileAtCommit(commit: $0.commit, path: landing.path),
                    line: line.number
                )
            }
        } else if let file = files.first(where: { $0.path == landing.path }) {
            let before = line.side == .old
                ? line.number
                : file.change == .added ? nil : file.patch.flatMap { DiffLineNumbers.old(forNew: line.number, in: $0) }
            if before == nil {
                asked = .init(asked: landing, file: nil, line: line.number)
            } else if let base = around.base, let before {
                asked = .init(
                    asked: landing,
                    file: FileAtCommit(commit: base, path: file.previousPath ?? file.path), line: before
                )
            }
        }
        guard let asked else {
            panel.content = .note("GitHub has not said yet which commit this pull request started from. Try again in a moment.")
            return
        }
        panel.content = .origin(asked)
        if let file = asked.file { around.loadOrigins(of: file) }
    }

    private func edit(_ landing: DiffLanding) {
        guard let around, landing.path != ChangedFile.conversationPath else { return NSSound.beep() }
        let patch = files.first { $0.path == landing.path }?.patch
        let line = switch landing.line {
        case nil: 1
        case let spot? where spot.side == .new: spot.number
        case let spot?: patch.flatMap { DiffLineNumbers.new(forOld: spot.number, in: $0) } ?? 1
        }
        guard !panel.isOpening else { return NSSound.beep() }
        Task { [panel] in
            panel.isOpening = true
            let said = await around.openInEditor(landing.path, line) { stage in
                await panel.wait("\(stage.words)\u{2026}")
            }
            panel.isOpening = false
            if let said {
                panel.content = .note(said)
            } else if panel.isWaiting {
                panel.content = nil
            }
        }
    }

    private var tools: DiffTools {
        DiffTools(
            pointer: pointer,
            annotations: around?.annotations?.byLine ?? [:],
            moved: moves.lines,
            visit: { landing in trail.go(to: landing, from: here) },
            askLastChange: around.map { _ in { askLastChange(of: $0) } },
            openInEditor: around.map { _ in { edit($0) } },
            blame: { blame(of: $0, isWholeFile: $1) }
        )
    }

    /// Who wrote the lines of a file, where the reader wants that shown.
    private func blame(of path: String, isWholeFile: Bool) -> FileBlame? {
        guard let around, around.showsBlame else { return nil }
        var new: FileAtCommit?, old: FileAtCommit?
        if isWholeFile {
            new = checkout.map { FileAtCommit(commit: $0.commit, path: path) }
        } else if let file = files.first(where: { $0.path == path }) {
            if file.change != .removed {
                new = around.head.map { FileAtCommit(commit: $0, path: path) }
            }
            if file.change != .added {
                old = around.base.map { FileAtCommit(commit: $0, path: file.previousPath ?? path) }
            }
        }
        return FileBlame(
            new: new, old: old,
            origins: { around.origins(of: $0) }, load: { around.loadOrigins(of: $0) },
            show: { file, line in
                panel.content = .origin(.init(
                    asked: DiffLanding(path: path, line: line, isWholeFile: isWholeFile),
                    file: file, line: line.number
                ))
            }
        )
    }

    /// Whether the tree is set to every file of the commit.
    private var wholeTree: Bool { checkout != nil && browser.showsAll }

    /// Whether every file is there to be listed, read and searched.
    private var browsing: Bool { wholeTree && browser.status == .ready }

    /// A file picked in the tree: its diff where it has one, the whole
    /// file where it does not.
    private func choose(_ path: String) {
        if here?.path != path { trail.leave(here) }
        if browsing, !browser.changed.contains(path) {
            browser.viewing = path
        } else {
            browser.viewing = nil
            arrive(at: path)
        }
    }

    /// What the search looks through: every file, with what was said
    /// about it and what you have written about it.
    private var searchFiles: [DiffSearchFile] {
        let threads = conversations
        return files.map { file in
            DiffSearchFile(
                path: file.path, patch: file.patch,
                threads: ReviewThreadPlacement.inFile(threads, path: file.path),
                drafts: drafts(in: file.path)
            )
        }
    }

    /// The keys of the search. Behind the content rather than in a menu,
    /// for the reason `FilterField` gives: the shortcut should reach the
    /// window in front, and several reviews may be open.
    private var findKeys: some View {
        Group {
            Button("Find") { find.open(seed: DiffFind.selection()) }
                .keyboardShortcut("f", modifiers: .command)
            Button("Find Next") { find.step(1) }
                .keyboardShortcut("g", modifiers: .command)
            Button("Find Previous") { find.step(-1) }
                .keyboardShortcut("g", modifiers: [.command, .shift])
        }
        .opacity(0)
        .accessibilityHidden(true)
    }

    /// Scrolls to a match: to its file first, then to its line.
    ///
    /// Two steps because one does not arrive. A row inside a file the
    /// column has not built yet cannot be found by name; once the file
    /// is there, a row of it can, however far down.
    private func show(_ hit: DiffHit, with reader: ScrollViewProxy) {
        if browsing, checkout != nil, let line = hit.anchor {
            // Every match of the checkout opens its file whole, changed
            // or not: a match outside the hunks has no row in the diff.
            if here?.path != hit.path { trail.leave(here) }
            open(whole: hit.path, at: line, with: reader)
            return
        }
        if here?.path != hit.path { trail.leave(here) }
        land(on: hit, with: reader)
    }

    /// Shows a file of the commit in place of the diff, at a line of it.
    private func open(whole path: String, at line: DiffSpot?, with reader: ScrollViewProxy) {
        guard let checkout else { return }
        let switching = browser.viewing != path
        browser.viewing = path
        guard let line else { return }
        pointer.arrived(at: DiffLanding(path: path, line: line, isWholeFile: true))
        find.scrolling?.cancel()
        find.scrolling = Task { @MainActor in
            await browser.read(path, checkout)
            if switching { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            reader.scrollTo(DiffSearch.target(path, line), anchor: .center)
        }
    }

    /// The same in the diff itself, which is where conversations are drawn.
    private func land(on hit: DiffHit, with reader: ScrollViewProxy, arriving: Bool = false) {
        let tucked = files.first { $0.path == hit.path }.map(isTucked) ?? false
        if tucked { unfolded.toggle(hit.path) }
        let folded = viewed?.state(hit.path).isFolded == true && !find.revealed.contains(hit.path)
        if folded { find.reveal(hit.path) }
        let unfolding = tucked || folded
        if let line = hit.anchor {
            pointer.arrived(at: DiffLanding(path: hit.path, line: line))
        }
        let elsewhere = arriving || hit.path != place.path
        // Not gliding, unlike a click in the tree: the second step has to
        // find the file where it will be, not where it is passing.
        if elsewhere { place.go(to: hit.path) }
        guard let target = target(of: hit) else { return }
        // A line in the middle; a comment just under the top, with the
        // line it is about above it and room below for the rest of it.
        let anchor: UnitPoint = if case .line = hit.place { .center } else { UnitPoint(x: 0, y: 0.2) }
        // One jump at a time: a step taken while the last is still on its
        // way replaces it rather than racing it.
        find.scrolling?.cancel()
        find.scrolling = Task { @MainActor in
            if elsewhere || unfolding { try? await Task.sleep(for: .milliseconds(250)) }
            guard !Task.isCancelled else { return }
            reader.scrollTo(target, anchor: anchor)
        }
    }

    /// The name of the row a match is drawn on, in the layout on screen.
    private func target(of hit: DiffHit) -> String? {
        guard let line = hit.anchor,
            let patch = files.first(where: { $0.path == hit.path })?.patch else { return nil }
        guard layout == .sideBySide, !DiffSideBySide.isOneSided(patch) else {
            return DiffSearch.target(hit.path, line)
        }
        return DiffSearch.row(showing: line, in: DiffCache.shared.rows(of: patch))
            .map { DiffSearch.target(hit.path, $0) }
    }

    /// The bar of controls, and under it the tree and the patch.
    ///
    /// No rounded corners and nothing clipped: the window's own frame is
    /// the shape now, and a view that rounds its own corners inside a
    /// square window leaves four grey notches.
    private var content: some View {
        VStack(spacing: 0) {
            header
            Divider()
            if movedOn { movedOnNotice }
            if let since { SinceReviewNotice(since: since, hidden: hiddenConversations) }
            if let lost = draft?.adrift.count, lost > 0 { adriftNotice(lost) }
            HStack(spacing: 0) {
                index
                handle
                diffs
                // The facts about the pull request, where somebody
                // reviewing it would otherwise have to go back to the
                // list window to read them. A fixed width: it is a column
                // of prose, and prose wider than this is harder to read
                // rather than easier.
                if showsInspector, let inspector {
                    SidebarHandle(
                        width: inspectorEdge.width,
                        side: .trailing,
                        clamp: Settings.clampedInspectorWidth
                    ) { chosen in
                        inspectorEdge.width = chosen
                        setInspectorWidth?(chosen)
                    }
                    inspector
                        .frame(width: inspectorEdge.width)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { findKeys }
    }

    /// Said rather than acted on. The code on screen is the code the
    /// remarks in it were written against, and swapping it under somebody
    /// mid-review would move every line they had anchored to.
    private var movedOnNotice: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.triangle.branch")
            Text("This pull request has been pushed to since you opened it.")
            if let reload {
                Button("Reload", action: reload)
                    .controlSize(.small)
                    .help("Opens the new diff. What you have written comes along, on the same lines where they are still there.")
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(Ink.orange)
        .padding(.vertical, 5)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.orange.opacity(0.1))
    }

    private func adriftNotice(_ lost: Int) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.triangle.fill")
            Text(lost == 1
                ? "One of your unsent remarks lost its lines to a push."
                : "\(lost) of your unsent remarks lost their lines to a push.")
            if conversation != nil {
                Button("Show") { go(to: ChangedFile.conversationPath) }
                    .controlSize(.small)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(Ink.orange)
        .padding(.vertical, 5)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.orange.opacity(0.1))
    }

    /// What the tree, the pager and the arrow keys walk: the
    /// conversation, and then the files.
    ///
    /// First rather than last. What has already been said about a pull
    /// request is what somebody wants before they start reading it, not
    /// after -- a question already asked and answered is the one thing
    /// that changes how the diff below it reads.
    ///
    /// The conversation is a `ChangedFile` so that all three reach it
    /// without learning a second kind of thing. The counts on the bar
    /// stay on `files`: seven files is seven files, whatever else there
    /// is to read beside them.
    private var listedFiles: [ChangedFile] {
        guard conversation != nil else { return files }
        return [.conversation] + files
    }

    /// Which files the column draws: all of them, or the one being read.
    ///
    /// Paging is not scrolling with extra steps -- the others are not
    /// built at all, which is most of what makes a diff of forty-three
    /// files bearable.
    private var shownFiles: [ChangedFile] {
        guard paging == .oneFile else { return listedFiles }
        return DiffPager.shown(place.path, in: listedFiles).map { [$0] } ?? []
    }

    /// Whether the tick count is on the bar. The divider after it has
    /// nothing to divide when it is not.
    private var showsViewedCount: Bool { (progress?.filesRead ?? 0) > 0 }

    /// How far the reading has got. Nil where nothing is ticked.
    private var progress: ReadProgress? {
        viewed.map { viewed in
            ReadProgress(
                of: files, isGenerated: isGenerated, isRead: { viewed.state($0) == .viewed }
            )
        }
    }

    /// What everything in the bar is set in.
    ///
    /// Measured rather than chosen: a button at the regular control size
    /// is 13 points, which is `.body`. The counts were `.caption` at 10
    /// and the pager `.callout` at 12, so a bar of four sizes read as
    /// three bars standing next to each other.
    static let barFont = Font.body

    private var header: some View {
        HStack(spacing: 10) {
            // No headline saying how many files there are. The number is
            // in the tick count beside it, in the pager, and in the tree
            // down the side -- said a fourth time in bold it was only
            // taking the room the rest needed, and at the window's
            // narrowest it wrapped onto two lines to do it.
            //
            // The number a review is actually measured against, next to
            // the one it is measured out of.
            if let progress, progress.filesRead > 0 {
                Text(verbatim: "\(progress.filesRead) of \(progress.files) viewed \u{00B7} \(progress.percent)%")
                    .font(Self.barFont)
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
                    .help("\(progress.linesRead) of \(progress.lines) changed lines read."
                        + (progress.generated > 0
                            ? " \(progress.generated) written by a tool are not counted." : ""))
            }
            // Beside the counts, because it belongs to what is being
            // read rather than to the controls for leaving -- and because
            // the other end of the bar is three review buttons deep.
            if paging == .oneFile,
                let place = DiffPager.place(of: place.path, in: listedFiles) {
                // Only where there is something to its left. Until a
                // file has been ticked off there is no count in front of
                // it, and a divider dividing the pager from the edge of
                // the bar is a line nobody drew on purpose.
                if showsViewedCount { Divider().frame(height: 14) }
                pager(place)
            }

            if additions > 0 {
                Text(verbatim: "+\(additions)")
                    .font(Self.barFont)
                    .foregroundStyle(Ink.green)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }
            if deletions > 0 {
                Text(verbatim: "\u{2212}\(deletions)")
                    .font(Self.barFont)
                    .foregroundStyle(Ink.red)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }

            // No issue here any more. The pull request's own title says
            // it above this bar, the details strip says it again, and
            // the header is where the room runs out first.

            Spacer(minLength: 12)

            Button { find.open() } label: {
                Image(systemName: "magnifyingglass")
            }
            .buttonStyle(.accessoryBar)
            .help(browsing ? "Find in every file (\u{2318}F)" : "Find in the diff and its comments (\u{2318}F)")
            .accessibilityLabel("Find in the diff")

            if let setLayout {
                // Here as well as in Settings and the View menu, because
                // which layout suits a patch is decided by looking at the
                // patch: a file of replaced lines reads better in two
                // columns, a file of insertions in one.
                SymbolChoice(
                    options: DiffLayout.allCases.map {
                        .init(tag: $0, symbolName: $0.symbolName, label: $0.label, tip: $0.tip)
                    },
                    selection: layout,
                    choose: setLayout
                )
                .fixedSize()
            }

            if let setPaging {
                // Its own control rather than a third option beside the
                // layout: how many columns a patch has and how many files
                // are on screen are separate questions, and somebody may
                // well want two columns and one file.
                SymbolChoice(
                    options: DiffPaging.allCases.map {
                        .init(tag: $0, symbolName: $0.symbolName, label: $0.label, tip: $0.tip)
                    },
                    selection: paging,
                    choose: setPaging
                )
                .fixedSize()
            }

            if setLayout != nil || setPaging != nil {
                Divider().frame(height: 14)
            }

            // Beside the review's own buttons, because what it makes is
            // the start of that review -- and before them, because it is
            // the thing done first.
            if writing != nil, let fullReview {
                FullReviewButton(control: fullReview, files: allFiles ?? files)
                Divider().frame(height: 14)
            }

            unsentCount

            if let review {
                reviewControls(review)
                Divider().frame(height: 14)
            }

            Button { NSWorkspace.shared.open(pullRequest.appendingPathComponent("files")) } label: {
                Label("All files on GitHub", systemImage: "arrow.up.forward.square")
            }
            .buttonStyle(.accessoryBar)

            if let setShowsInspector, inspector != nil {
                Button { setShowsInspector(!showsInspector) } label: {
                    Image(systemName: showsInspector
                        ? "sidebar.right" : "info.circle")
                }
                .buttonStyle(.accessoryBar)
                .help(showsInspector ? "Hide the details" : "Show the details")
            }

            // No cancel shortcut on it. It carried one while the diff was
            // a card, where escape meant "put this away" -- in a window
            // escape belongs to the innermost thing on screen, the list of
            // names and then the box a remark is written in, and a stray
            // press should not take an hour's reading with it. Command-W
            // and the red light are the way out.
            Button("Done", action: close)
        }
        .padding(12)
        .alert(
            "\(asked.event.verb) \u{201c}\(review?.title ?? "")\u{201d}?",
            isPresented: Binding(
                get: { review?.isConfirming ?? false },
                set: { if !$0 { review?.cancel() } }
            )
        ) {
            Button(asked.event.verb) { Task { await submit() } }
            Button("Cancel", role: .cancel) { review?.cancel() }
        } message: {
            Text(confirmation)
        }
    }

    /// Back and forward through the files, with where that is.
    ///
    /// Counted over all of them, ticked or not: "4 of 6" that depended on
    /// what somebody had already read would be a number nobody could use.
    @ViewBuilder
    private func pager(_ at: (at: Int, of: Int)) -> some View {
        let back = DiffPager.file(before: place.path, in: listedFiles)
        let on = DiffPager.file(after: place.path, in: listedFiles)

        HStack(spacing: 6) {
            Button {
                if let back { withAnimation(.easeOut(duration: 0.15)) { place.go(to: back) } }
            } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(back == nil)
            .help("The file before this one (\u{2325}\u{2190})")

            // The one count the header still leads with, so it carries
            // the weight the headline used to. On one line whatever the
            // window does: wrapped over two it read as two numbers
            // rather than as a place in a sequence.
            Text(verbatim: "\(at.at) of \(at.of)")
                .font(Self.barFont.weight(.semibold))
                .monospacedDigit()
                .lineLimit(1)
                .fixedSize()

            Button {
                if let on { withAnimation(.easeOut(duration: 0.15)) { place.go(to: on) } }
            } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(on == nil)
            .help("The file after this one (\u{2325}\u{2192})")
        }
        .buttonStyle(.accessoryBar)
    }

    // MARK: - Reviewing

    /// What the header offers, which depends on where this person already
    /// stands on the pull request.
    @ViewBuilder
    private func reviewControls(_ review: ReviewActions) -> some View {
        if let message = review.failure {
            // Nothing was written; say why, and leave the button usable.
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(Ink.orange)
                .font(Self.barFont)
                .lineLimit(2)
                .frame(maxWidth: 320, alignment: .trailing)
        }

        if review.didAuthor {
            // GitHub refuses it, so the button would be a button that never
            // works. Saying why is more use than a disabled control.
            Text("Your own pull request")
                .font(Self.barFont)
                .foregroundStyle(.secondary)
        } else if review.viewerState == .approved {
            Label("Approved", systemImage: "checkmark.seal.fill")
                .foregroundStyle(Ink.green)
                .font(Self.barFont)
        } else {
            if review.viewerState == .changesRequested {
                // The button still works, and this says what it will undo.
                Text("You asked for changes")
                    .font(Self.barFont)
                    .foregroundStyle(Ink.orange)
            }

            // Only where there is something to say. A review that
            // neither approves nor objects and carries nothing written
            // is an empty envelope, and GitHub refuses it.
            //
            // Anything written, not only remarks on lines: a review
            // whose whole content is a sentence about the pull request
            // is one somebody wrote and has every right to send, and
            // until now the button that sends it was not drawn.
            if review.hasUnsent {
                Button("Comment") { press(review, .comment) }
                    .disabled(review.isBusy)
                    .help("Send what you have written, without a verdict")
            }

            Button(review.hasReviewWords ? "Request changes" : "Request changes\u{2026}") {
                if review.hasReviewWords {
                    press(review, .requestChanges)
                } else {
                    // Nothing written here to send, so this is still the
                    // errand it always was.
                    NSWorkspace.shared.open(pullRequest.appendingPathComponent("files"))
                }
            }
            .disabled(review.isBusy)
            .help(
                review.hasReviewWords
                    ? "Send what you have written and ask for changes"
                    : "Opens the pull request on GitHub, where a review can be written against the lines"
            )

            Button("Approve") { press(review, .approve) }
                .disabled(review.isBusy)
        }
    }

    /// What this review is holding, beside the buttons that send it.
    ///
    /// Beside them rather than on them: a count on a label is a count
    /// that was true once -- it moved as the buttons appeared and went,
    /// and only one of the three carried it. Here it is read off the
    /// review itself, so it falls to nothing the moment the review goes
    /// out. Next to the buttons because pressing one sends what it
    /// counts, and somebody who has forgotten they wrote three should
    /// not find that out afterwards.
    @ViewBuilder
    private var unsentCount: some View {
        if let unsent = draft?.comments.count, unsent > 0 {
            Label(
                unsent == 1 ? "1 unsent" : "\(unsent) unsent",
                systemImage: "pencil.line"
            )
            .font(Self.barFont)
            .foregroundStyle(Ink.purple)
            .lineLimit(1)
            .fixedSize()
            .help("Remarks written on lines of this diff and not sent yet")
        }
    }

    private func press(_ review: ReviewActions, _ event: ApprovalQuery.Event) {
        asked.event = event
        Task { await review.ask(event) }
    }

    private var confirmation: String {
        guard let review else { return "" }
        return ApprovalQuery.confirmation(
            repository: review.repository,
            number: review.number,
            isAutoMergeArmed: review.isAutoMergeArmed,
            event: asked.event,
            remarks: review.remarks
        )
    }

    private func submit() async {
        guard let review else { return }
        if await review.approve() { close() }
    }

    /// Without what a tool wrote, which is thousands of lines for one
    /// updated package and would be the whole number.
    private var additions: Int { files.reduce(0) { $0 + (isGenerated($1.path) ? 0 : $1.additions) } }
    private var deletions: Int { files.reduce(0) { $0 + (isGenerated($1.path) ? 0 : $1.deletions) } }

    /// The list on the left, as the directories the files live in.
    ///
    /// Bound to the same value the scroll position writes, so clicking jumps
    /// and scrolling moves the highlight.
    private var index: some View {
        // No `selection:`. A list whose rows are a flat `ForEach` of
        // mixed kinds would neither mark the chosen file nor let one be
        // chosen -- which is also why clicking a file in the tree never
        // moved the diff. The mark and the click are drawn and handled
        // here instead, where they can be seen to work.
        VStack(spacing: 0) {
        HStack(spacing: 6) {
            FilterField(
                prompt: "Filter files", text: $narrowing.text, shortcut: [.command, .option]
            )
            if !wholeTree {
            Button { hidesViewed.isOn.toggle() } label: {
                Image(systemName: hidesViewed.isOn ? "eye.slash.fill" : "eye.slash")
                    .foregroundStyle(hidesViewed.isOn ? Ink.blue : Ink.secondary)
                    .frame(width: 20, height: 20)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help(hidesViewed.isOn ? "Show the files you have ticked as viewed" : "Hide the files you have ticked as viewed")
            .accessibilityLabel("Hide viewed files")
            .accessibilityValue(hidesViewed.isOn ? "On" : "Off")
            }
        }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)

        if wholeTree, !browsing {
            checkoutState
        } else {
        List {
            FileTreeRows(
                nodes: browsing
                    ? browser.nodes(
                        key: "\(narrowing.text)\u{1}\(find.query ?? "")\u{1}\(find.hits.count)\u{1}\(browser.files.count)"
                    ) { treeFiles }
                    : FileTree.build(treeFiles),
                // While searching or filtering, every folder with a match
                // open, as in the diff: a count on a shut folder is a count
                // to dig for.
                open: browsing && find.query == nil && TextFilter.query(narrowing.text) == nil
                    ? browser.open : open,
                viewed: viewed?.states ?? [:],
                comments: ReviewThreadPlacement.openCounts(conversations),
                drafts: draft?.countsByPath ?? [:],
                found: find.query != nil ? find.counts : [:],
                // The same content the page lists, so the badge and
                // the page cannot disagree about how much is there.
                conversationCount: conversation.map { withThreads($0).count } ?? 0,
                changedPaths: browsing ? browser.changed : nil,
                annotations: around?.annotations?.byLine ?? [:],
                owned: around?.facts?.owned ?? [:],
                isGenerated: { isGenerated($0) },
                tickAll: browsing || viewed == nil
                    ? nil : around.map { around in { around.setViewed($0, $1) } },
                current: browsing ? (browser.viewing ?? place.path) : place.path,
                choose: choose
            )
        }
        // Inset rather than sidebar: the sidebar style draws an edge shadow
        // down its trailing side, which fell across the diff beside it.
        // Plain rather than inset: the inset style gives every row
        // twenty-two points of leading of its own, which on a tree six
        // levels deep was more than a third of what the indentation cost
        // -- and it does not offer to give them back.
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        }
        if let problem = around?.facts?.ownersProblem {
            Divider()
            Label("Code owners incomplete", systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(Ink.orange)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 8)
                .padding(.vertical, 6)
                .help(problem)
                .accessibilityHint(problem)
        }
        if checkout != nil {
            Divider()
            // Tabs rather than a toggle: which tree is showing is the first
            // thing to know about the sidebar, and an icon did not say it.
            // At the foot, where Xcode and Finder keep a sidebar's own switches.
            Picker("Tree", selection: Binding(
                get: { browser.showsAll },
                set: { all in
                    browser.showsAll = all
                    if !all { browser.viewing = nil }
                }
            )) {
                Text("Changed").tag(false)
                Text("All files").tag(true)
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
        }
        }
        .frame(width: sidebar.width)
    }

    /// The tree while every file is not yet there to list.
    @ViewBuilder
    private var checkoutState: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch browser.status {
            case .unknown, .checking:
                ProgressView().controlSize(.small)
            case .absent:
                Text("This pull request's files are not in the app's clone yet.")
                    .foregroundStyle(.secondary)
                Button("Load Repository") { loadCheckout() }
            case .loading(let stage):
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(stage.words)
                }
                .foregroundStyle(.secondary)
            case .failed(let why):
                Text(why).foregroundStyle(Ink.red)
                Button("Try Again") { loadCheckout() }
            case .ready:
                EmptyView()
            }
        }
        .font(.caption)
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func loadCheckout() {
        guard let checkout else { return }
        Task { await browser.load(checkout, diff: allFiles ?? files) }
    }

    /// The files the tree draws.
    ///
    /// Matched against the whole path rather than the name, so typing a
    /// directory keeps everything under it -- which on a review of two
    /// hundred files is the question actually being asked. The diff
    /// column beside it stays whole: the tree is how you get to a file,
    /// not what you are reading.
    private var treeFiles: [ChangedFile] {
        let found = find.query != nil ? find.counts : nil
        return (browsing ? browser.files : listedFiles).filter {
            // While searching, the files with matches -- ticked or not:
            // a count of seventeen over a tree holding twelve of them
            // would be a count nobody could follow.
            if let found {
                if found[$0.path] == nil { return false }
            } else if !browsing, hidesViewed.isOn, viewed?.states[$0.path] == .viewed {
                // A ticked file only. A dismissed one was ticked and has
                // changed since, which makes it the one to read again.
                return false
            }
            // The conversation answers to its own name rather than to
            // the path nobody can type.
            return TextFilter.keeps(
                $0.isConversation ? "Conversation" : $0.path, matching: narrowing.text
            )
        }
    }

    /// The divider between the file list and the diff, which can be moved.
    ///
    /// A hairline is not something anybody can hit, so the grab area is
    /// wider than the line it draws and sits over it: the divider stays a
    /// hairline and the target is eight points across.
    ///
    /// The width is kept here while it is being dragged and written to the
    /// settings when the hand comes off. Writing on every frame would put
    /// sixty values a second into preferences for one decision.
    private var handle: some View {
        SidebarHandle(width: sidebar.width) { chosen in
            sidebar.width = chosen
            setSidebarWidth?(chosen)
        }
    }



    private var diffs: some View {
        // Read once for the whole column rather than per file: renaming
        // walks the whole thread list, and this is inside a scroll.
        let shown = conversations

        // The width is measured and handed down: inside a horizontal scroll
        // view `maxWidth: .infinity` resolves to the content's own width, so
        // every band stopped at the end of its longest line and a diff of
        // short lines sat in a narrow column of colour.
        return VStack(spacing: 0) {
            if let around {
                DiffReadingBar(around: around, trail: trail, jump: { follow($0) })
                Divider()
            }
            if find.isOpen {
                DiffFindBar(
                    find: find, prompt: browsing ? "Find in every file" : "Find in diff and comments"
                )
                Divider()
            }
            ScrollViewReader { reader in
            Group {
            if browsing, let path = browser.viewing {
                wholeFile(path)
            } else {
        GeometryReader { proxy in
            ScrollView(.vertical) {
                // Pinned headers: the file being read keeps its name at the
                // top of the column, and the next file's header pushes it
                // off as it arrives. Without it a long patch leaves you
                // scrolling through code with nothing saying which file it
                // belongs to.
                LazyVStack(
                    alignment: .leading, spacing: 18, pinnedViews: [.sectionHeaders]
                ) {
                    ForEach(shownFiles) { file in
                        Section {
                            fileBody(
                                file, width: proxy.size.width, threads: shown
                            )
                        } header: {
                            fileHeader(file)
                        }
                        .id(file.path)
                    }
                }
                .scrollTargetLayout()
                // Nothing above the first header. A header pinned while
                // its file scrolls sits flush under the bar; with room
                // above, an unscrolled one -- a short file, or any file
                // at its top -- sat twelve points lower, and the header
                // seemed to change size with the length of the file.
                .padding(.bottom, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            // Asymmetric on purpose: what comes back is where the reader
            // is, what goes in is only ever a destination. See `DiffPlace`.
            .scrollPosition(
                id: Binding(
                    get: { place.wanted },
                    set: { place.report($0) }
                ),
                anchor: .top
            )
            .onChange(of: place.wanted) { _, destination in
                // Let go of it once the scroll has been asked for, so the
                // hold does not outlive the jump.
                guard let destination else { return }
                // At the top of that file now, wherever the mouse rests.
                if pointer.landing?.path != destination {
                    pointer.arrived(at: DiffLanding(path: destination))
                }
                Task { @MainActor in place.wanted = nil }
            }
        }
            }
            }
            .onChange(of: find.jumpRequest) {
                if let hit = find.current { show(hit, with: reader) }
            }
            .onChange(of: stop.request) {
                guard let hit = stop.hit else { return }
                // Back from a file of the checkout: the diff has to be
                // built again before anything in it can be found.
                let returning = browser.viewing != nil
                browser.viewing = nil
                land(on: hit, with: reader, arriving: returning)
            }
            .onChange(of: trail.request) {
                if let landing = trail.destination { arrive(at: landing, with: reader) }
            }
            }
            .environment(\.diffFind, find.marks)
            .environment(\.diffTools, tools)
            .environment(\.conversationWriting, conversationWriting)

            DiffPanelView(
                panel: panel,
                origin: { around?.origins(of: $0) },
                pullRequest: { await around?.pullRequest(of: $0, in: $1) },
                loadFiles: loadAndLookAgain,
                filesStage: {
                    if case .loading(let stage) = browser.status { stage.words } else { nil }
                }(),
                visit: visit
            )
        }
        .overlay(alignment: .top) {
            if quick.isOpen {
                QuickOpenView(
                    model: quick,
                    paths: browser.status == .ready ? browser.files.map(\.path) : files.map(\.path),
                    changed: Set(files.map(\.path)),
                    isPartial: browser.status != .ready
                ) { path in
                    let isChanged = (allFiles ?? files).contains { $0.path == path }
                    trail.go(to: DiffLanding(path: path, isWholeFile: !isChanged), from: here)
                }
            }
        }
    }

    /// Brings the files a name could not be looked for in, and looks.
    private func loadAndLookAgain() {
        guard let checkout, case .symbol(let symbol) = panel.content else { return }
        Task {
            await browser.load(checkout, diff: allFiles ?? files)
            if case .failed(let why) = browser.status {
                var failed = symbol
                failed.status = .failed(why)
                panel.content = .symbol(failed)
            } else {
                look(up: symbol.name, from: symbol.from)
            }
        }
    }

    /// A file of the commit, whole, in place of the diff.
    ///
    /// Read only: GitHub takes remarks on the lines of a diff, and these
    /// are not in it.
    private func wholeFile(_ path: String) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "doc.text").foregroundStyle(.secondary)
                Text(path).font(.callout.monospaced()).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 8)
                Text(browser.changed.contains(path) ? "Changed \u{2014} as it stands after this pull request" : "Not changed by this pull request")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .padding(.horizontal, 12)
            .frame(height: 34)
            Divider()
            if let patch = browser.patches[path] {
                GeometryReader { proxy in
                    ScrollView(.vertical) {
                        PatchLines(
                            patch: patch,
                            language: CodeLanguage.forFile(path),
                            fontSize: fontSize,
                            showsLineNumbers: showsLineNumbers,
                            path: path,
                            column: proxy.size.width - FileBlame.margin(blame(of: path, isWholeFile: true)),
                            isWholeFile: true,
                            boxes: boxes
                        )
                        .blameMargin(blame(of: path, isWholeFile: true), patch: patch)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    // A new file starts at its top, not where the last one was left.
                    .id(path)
                }
            } else {
                Group {
                    if let why = browser.unreadable[path] {
                        Text(why)
                    } else if let content = browser.contents[path] {
                        switch content {
                        case .binary: Text("This file is not text.")
                        case .tooLarge(let bytes): Text("This file is too large to show (\(ByteCountFormatter.string(fromByteCount: Int64(bytes), countStyle: .file))).")
                        case .text, .missing: Text("This file could not be read.")
                        }
                    } else {
                        ProgressView().controlSize(.small)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(12)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .task(id: path) { if let checkout { await browser.read(path, checkout) } }
    }

    /// The line that stays at the top while its file is being read.
    ///
    /// Opaque, and that is not decoration: a pinned header over a scroll
    /// view shows whatever is passing underneath it unless it brings its
    /// own background.
    @ViewBuilder
    private func fileHeader(_ file: ChangedFile) -> some View {
        if file.isConversation {
            ConversationHeader()
        } else {
            changedFileHeader(file)
        }
    }

    private func changedFileHeader(_ file: ChangedFile) -> some View {
        ChangedFileHeader(
            file: file,
            state: viewed?.state(file.path) ?? .unviewed,
            tick: viewed.map { viewed in { tick(file, viewed) } },
            isWhole: whole.holds(file.path),
            expand: file.canExpand && expanding != nil
                ? {
                    if let blob = file.blob, !whole.holds(file.path) {
                        expanding?.fetch(blob)
                    }
                    whole.toggle(file.path)
                }
                : nil,
            edit: around != nil && file.change != .removed
                ? { edit(DiffLanding(path: file.path, line: DiffJumps.firstChange(of: file))) } : nil,
            url: file.url(pullRequest: pullRequest)
        )
    }

    /// The conversations, under the names this diff knows the files by.
    ///
    /// A remark on a removed line of a renamed file arrives under the
    /// file's old name, which matches nothing here. Done once, at the
    /// top, rather than at each of the five places a path is compared.
    private var conversations: [ReviewThread] {
        // An older commit's lines are not the ones they count in.
        if around?.isPast == true { return [] }
        guard isNarrowed else { return everyConversation }
        return SpanLines.conversations(everyConversation, in: files)
    }

    /// The same, whatever the diff has been narrowed to.
    private var everyConversation: [ReviewThread] {
        ReviewThreadPlacement.underCurrentNames(threads, in: allFiles ?? files)
    }

    private var isNarrowed: Bool {
        since?.changes?.files != nil || around?.changes?.files != nil
    }

    /// The open conversations the narrowed diff has no place for.
    private var hiddenConversations: Int {
        guard isNarrowed else { return 0 }
        return everyConversation.count { !$0.isResolved } - conversations.count { !$0.isResolved }
    }

    /// The unsent remarks to draw in a file.
    private func drafts(in path: String) -> [DraftComment] {
        if around?.isPast == true { return [] }
        let mine = draft?.comments(in: path) ?? []
        return isNarrowed ? mine.filter { $0.isReply || $0.side == .new } : mine
    }

    /// The lines a remark may be written on. Nil for all of them, which is
    /// what the whole diff allows.
    private func writable(in path: String) -> Set<Int>? {
        guard isNarrowed else { return nil }
        if around?.isPast == true { return [] }
        return SpanLines.writable(in: allFiles?.first { $0.path == path }?.patch)
    }

    /// Ticks a file off and, where that folded away the one being read,
    /// moves on to the top of the next. `DiffNavigation` decides where.
    private func tick(_ file: ChangedFile, _ viewed: ViewedFiles) {
        let folding = !viewed.state(file.path).isFolded
        viewed.toggle(file.path)

        guard let destination = DiffNavigation.destination(
            ticking: file.path, folding: folding, in: files,
            isFolded: { viewed.state($0).isFolded }
        ) else { return }

        go(to: destination)
    }

    /// Moves to another file, gliding there only where there is something
    /// to glide along.
    ///
    /// Scrolling has: the column holds every file and the move is a move
    /// along it. Paging does not -- the one file on screen is replaced by
    /// another -- and asking SwiftUI to animate that has it lay the whole
    /// new file out again on every frame of the animation. Measured on a
    /// review of 259 files, a step cost 0.94 seconds of processor before
    /// and 0.35 after; the glide was half the wait for a file that is
    /// meant to appear at once.
    /// The conversation page's own content, with this diff's remarks in
    /// it. Added here rather than by whoever built the overlay: the
    /// threads arrive separately and are placed against these files.
    private func withThreads(_ content: ConversationContent) -> ConversationContent {
        var whole = content
        whole.threads = everyConversation
        return whole
    }

    private func go(to path: String) {
        guard !isNarrowed || listedFiles.contains(where: { $0.path == path }) else {
            arrive(at: path)
            return
        }
        guard paging == .scroll else {
            place.go(to: path)
            return
        }
        withAnimation(.easeOut(duration: 0.15)) { place.go(to: path) }
    }

    /// Without gliding, and widening the diff first where the file is not
    /// among those it has been narrowed to.
    private func arrive(at path: String) {
        guard isNarrowed, !listedFiles.contains(where: { $0.path == path }) else {
            place.go(to: path)
            return
        }
        if around?.range != nil { around?.read(nil) } else { since?.choose(false) }
        Task { @MainActor in
            // The file has to be drawn before it can be scrolled to.
            try? await Task.sleep(for: .milliseconds(250))
            place.go(to: path)
        }
    }

    @ViewBuilder
    private func fileBody(
        _ file: ChangedFile, width: CGFloat, threads: [ReviewThread]
    ) -> some View {
        if file.isConversation {
            ConversationPage(
                // The conversations under the names this diff knows the
                // files by, the same ones the files themselves draw --
                // a remark on a removed line of a renamed file arrives
                // under the old name and would match no row here.
                content: withThreads(conversation ?? ConversationContent()),
                jump: { path in go(to: path) },
                draft: draft,
                writing: wholeReview,
                mentioning: writing?.mentioning
            )
            // Not searched, so not marked: a mark the count leaves out is
            // one nobody can step to.
            .environment(\.diffFind, nil)
        } else {
            changedFileBody(file, width: width, threads: threads)
        }
    }

    private func changedFileBody(
        _ file: ChangedFile, width: CGFloat, threads: [ReviewThread]
    ) -> some View {
        let state = viewed?.state(file.path) ?? .unviewed
        return VStack(alignment: .leading, spacing: 6) {
            // A ticked file keeps its header and its place, and folds the
            // patch away. Folded rather than hidden: the point of the tick
            // is "done with this for now", not "never show me again".
            let tucked = isTucked(file)
            if !tucked, let patch = file.patch {
                unplaced(in: file, patch: patch)
            }
            if tucked, !state.isFolded {
                HStack(spacing: 8) {
                    Text("Written by a tool \u{2014} \(file.additions) added, \(file.deletions) removed")
                    Button("Show") { unfolded.toggle(file.path) }.controlSize(.small)
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 12)
            } else if state.isFolded, !find.revealed.contains(file.path) {
                Text("Viewed \u{2014} click the tick to unfold it again")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
            } else if let patch = file.patch {
                // Everything written about this file, settled or not.
                let mine = ReviewThreadPlacement.inFile(threads, path: file.path)
                // About the file as a whole: it has no line and never had
                // one, so its place is over all of them.
                aboutFile(mine)
                let stranded = ReviewThreadPlacement.stranded(
                    mine.filter { !$0.isAboutFile }, in: file.path, patch: patch
                )
                if !stranded.isEmpty {
                    OutdatedThreadsView(threads: stranded)
                }

                // Nothing in here scrolls sideways: a line too long for
                // the column wraps. That is what finally made this simple
                // -- no scroll views inside a file, nothing to keep in
                // step, and a row whose two halves share one height.
                // Two columns only where there are two sides. A file that
                // was added has no old version, so the left column would be
                // half a window of nothing and every line of the new file
                // would be squeezed into the other half to face it.
                let blame = blame(of: file.path, isWholeFile: false)
                let width = width - FileBlame.margin(blame)
                switch layout {
                case .sideBySide where !DiffSideBySide.isOneSided(patch):
                    SideBySidePatch(
                        patch: patch,
                        language: file.language,
                        available: width,
                        fontSize: fontSize,
                        showsLineNumbers: showsLineNumbers,
                        threads: ReviewThreadPlacement.placed(
                            mine, in: file.path, patch: patch
                        ),
                        path: file.path,
                        draft: drafts(in: file.path),
                        writing: writing,
                        writable: writable(in: file.path),
                        content: file.blob.flatMap { expanding?.content($0) },
                        isFetchingContent: file.blob.map {
                            expanding?.isFetching($0) ?? false
                        } ?? false,
                        fetchContent: file.canExpand
                            ? { if let blob = file.blob { expanding?.fetch(blob) } }
                            : nil,
                        showsWholeFile: whole.holds(file.path),
                        boxes: boxes
                    )
                    .blameMargin(blame, patch: patch)
                    .padding(.vertical, 6)
                case .unified, .sideBySide:
                    PatchLines(
                        patch: patch,
                        language: file.language,
                        fontSize: fontSize,
                        showsLineNumbers: showsLineNumbers,
                        threads: ReviewThreadPlacement.placed(
                            mine, in: file.path, patch: patch
                        ),
                        path: file.path,
                        draft: drafts(in: file.path),
                        writing: writing,
                        writable: writable(in: file.path),
                        column: width,
                        content: file.blob.flatMap { expanding?.content($0) },
                        isFetchingContent: file.blob.map {
                            expanding?.isFetching($0) ?? false
                        } ?? false,
                        fetchContent: file.canExpand
                            ? { if let blob = file.blob { expanding?.fetch(blob) } }
                            : nil,
                        showsWholeFile: whole.holds(file.path),
                        boxes: boxes
                    )
                    .blameMargin(blame, patch: patch)
                    .padding(.vertical, 6)
                }
            } else {
                if DiffImages.isImage(file.path), let around {
                    let pictures = DiffImages.sources(
                        of: file, in: around.item.repository, base: around.base
                    )
                    DiffImagesView(
                        before: pictures.before, after: pictures.after,
                        state: { around.picture($0) }, load: { around.loadPicture($0) }
                    )
                } else {
                    Text("GitHub sends no diff for this file \u{2014} it is binary, or too large.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 12)
                }
                // Its conversations are still its conversations, and the
                // list beside this counts them. Without this they were
                // counted and drawn nowhere: the badge sent you to a file
                // that said only that it had no diff.
                let mine = threads.filter { $0.path == file.path }
                aboutFile(mine)
                let others = mine.filter { !$0.isAboutFile }
                if !others.isEmpty {
                    OutdatedThreadsView(threads: others)
                }
            }
        }
    }

    /// The conversations about a file rather than about a line of it.
    @ViewBuilder
    private func aboutFile(_ threads: [ReviewThread]) -> some View {
        ForEach(threads.filter(\.isAboutFile)) { thread in
            ReviewThreadView(
                thread: thread,
                writing: writing,
                replies: (draft?.comments ?? []).filter { $0.replyTo == thread.id }
                    .sorted { $0.writtenAt < $1.writtenAt },
                boxes: boxes,
                isReplying: boxes.isReplying(to: thread.id)
            )
        }
    }

    /// What the checks said about lines of the file that the diff leaves
    /// out: a type error in a function nobody touched, say.
    @ViewBuilder
    private func unplaced(in file: ChangedFile, patch: String) -> some View {
        if let said = around?.annotations?.byLine[file.path] {
            let drawn = Set(DiffCache.shared.numbers(of: patch).compactMap(\.new))
            let others = said.filter { !drawn.contains($0.key) }.sorted { $0.key < $1.key }
                .flatMap(\.value)
            if !others.isEmpty { AnnotationRows(annotations: others, namesLines: true) }
        }
    }
}

/// The moved blocks of the diff on screen, found away from the main thread.
@MainActor
final class MovedFinder: ObservableObject {
    @Published private(set) var lines: MovedLines = .none

    func find(in files: [ChangedFile]) async {
        let found = await Task.detached { MovedCode.find(in: files) }.value
        if !Task.isCancelled, found != lines { lines = found }
    }
}

extension RepositoryClones.Stage {
    /// What a clone is doing, for whoever waits for it.
    var words: String {
        switch self {
        case .cloning: "Cloning \u{2014} the first time takes a while"
        case .fetching: "Fetching"
        case .checkingOut: "Checking out"
        }
    }
}


/// What the overlay may do with the ticks beside its files.
///
/// The state itself rather than a copy of it, which is the difference
/// between a tick that appears when it is pressed and one that appears
/// after the next launch: a snapshot taken when the overlay was built does
/// not change when the tick does, and the view has nothing to redraw for.
/// Read during `body`, so the view follows the state the way any other
/// observed read does.
@MainActor
struct ViewedFiles {
    let app: AppState
    let pullRequestID: String
    let toggle: (String) -> Void

    var states: [String: FileViewedState] { app.viewedFiles[pullRequestID] ?? [:] }

    func state(_ path: String) -> FileViewedState {
        app.viewedState(of: path, in: pullRequestID)
    }

    /// How many of these files are ticked off, for the header.
    func count(of files: [ChangedFile]) -> Int {
        app.viewedCount(of: files, in: pullRequestID)
    }
}

/// A unified diff, drawn line by line.
///
/// Never wrapped: a wrapped diff line puts its continuation under the next
/// line's marker, which is exactly the confusion a diff exists to avoid. The
/// sheet around it scrolls in both directions instead.
struct PatchLines: View {
    let patch: String
    let language: CodeLanguage?
    var fontSize: Double = Settings.defaultDiffFontSize
    var showsLineNumbers: Bool = true
    /// The conversations to draw among the lines they hang on.
    var threads: [ReviewThread] = []
    /// Which file this is, which a remark has to name.
    var path: String = ""
    /// Remarks written about this file but not sent.
    var draft: [DraftComment] = []
    /// How to write one. Nil leaves the diff a reader.
    var writing: DraftWriting?
    /// The lines of the new file it may be written on. Nil for every line.
    var writable: Set<Int>?
    /// How wide the column is, for the prose among the code. The patch
    /// itself may be wider and scroll; a comment keeps the column's width
    /// so it reads as prose rather than as a very long line.
    var column: CGFloat = 400

    /// The whole file, where it has been fetched, for the lines between
    /// the hunks. Nil leaves the patch as GitHub sent it.
    var content: FileContent?
    var isFetchingContent = false
    /// Asks for the file. Nil leaves the gaps closed and unoffered.
    var fetchContent: (() -> Void)?
    /// Every gap open at once, for a file being read rather than
    /// reviewed. The rows that offer the gaps go with it: there is
    /// nothing left for them to offer.
    var showsWholeFile = false
    /// A whole file drawn as one hunk of unchanged lines: no hunk header,
    /// and one column of numbers, as both would be the same.
    var isWholeFile = false

    /// The remarks being written. Handed in rather than owned: they
    /// belong to the review, not to whichever file is on screen.
    @ObservedObject var boxes: DraftBoxes
    @Environment(\.diffFind) private var find
    @Environment(\.diffTools) private var tools
    @StateObject private var hovered = HoveredRow()
    /// The block being drawn out with the pointer, if one is.
    @StateObject private var drag = GutterDrag()
    /// The line a plain click last opened a box on, so a shift-click can
    /// reach a block too long to drag: a drag does not scroll, on any
    /// pointing device, so a block taller than the window has no other
    /// way to be made.
    @StateObject private var anchor = DraftAnchor()
    @StateObject private var expansion = Expansion()

    /// Where the patch is silent, if the file is here to say.
    ///
    /// Keyed by the index of the patch line the gap sits above, which is
    /// the same index the conversations are anchored by -- so the rows
    /// drawn for a gap are inserted beside the patch's own rows without
    /// moving any of them.
    private var gaps: [Int: DiffGaps.Gap] {
        guard fetchContent != nil else { return [:] }
        let total = content?.lines?.count ?? 0
        // Before the file is here the gaps are still worth drawing, so
        // there is something to press. Only the tail needs its length.
        // From the cache: this runs again every time the body does, and
        // the body runs again whenever the pointer crosses a row.
        let found = DiffCache.shared.gaps(in: patch, fileLines: total)
        return Dictionary(uniqueKeysWithValues: found.map { ($0.afterPatchLine, $0) })
    }

    private var lines: [PatchLine] {
        // Numbered even where the gutter is hidden: the number is how a
        // line is told which comment it is in the middle of, and that is
        // drawn either way.
        //
        // From the cache, because this runs again every time the body
        // does, and the body runs again whenever the pointer crosses a
        // row -- reading it from the patch each time is what made a
        // large file judder.
        let numbers = DiffCache.shared.numbers(of: patch)
        // One column keeps the order the patch was written in -- that order
        // is what a unified diff is -- but the words it marks are found the
        // same way as in two columns, so the two agree.
        let marks = DiffCache.shared.emphasis(in: patch)
        let comments = DiffCache.shared.comments(in: patch, language: language)
        // Numbered and marked over the whole patch before the slice: both
        // depend on what came earlier in the file, and a stretch measured
        // on its own would start counting from one.
        return DiffCache.shared.lines(of: patch, language: language) {
            build(numbers: numbers, marks: marks, comments: comments)
        }
    }

    /// The work behind `lines`, run once per patch and then remembered.
    private func build(
        numbers: [DiffLineNumber], marks: [[ChangedRange]], comments: DiffComments
    ) -> [PatchLine] {
        var insideHunk = false
        return patch.components(separatedBy: "\n").enumerated().map { index, text in
            if DiffPatchLine.isHunkHeader(text) { insideHunk = true }
            let number = index < numbers.count ? numbers[index] : .none
            return PatchLine(
                id: index,
                text: text,
                insideHunk: insideHunk,
                // The real number, whether or not the gutter is drawn.
                // Keeping the choice out of here is what lets the whole
                // array be cached once per patch rather than once per
                // patch and setting.
                number: number,
                emphasis: index < marks.count ? marks[index] : [],
                insideComment: comments.isInsideComment(number)
            )
        }
    }

    /// Which conversations hang off which line of the patch.
    private var anchors: [Int: [ReviewThread]] {
        guard !threads.isEmpty else { return [:] }
        return ReviewThreadAnchors.unified(
            numbers: DiffCache.shared.numbers(of: patch), threads: threads
        )
    }

    /// Set once for the whole file, so the code keeps one left edge rather
    /// than stepping right where the numbers reach three digits.
    private var gutterDigits: Int {
        guard showsLineNumbers else { return 0 }
        // Wide enough for the lines filled in behind the patch too. See
        // the note in the side-by-side patch.
        return max(
            DiffLineNumbers.width(of: DiffCache.shared.numbers(of: patch)),
            String(content?.lines?.count ?? 0).count
        )
    }

    var body: some View {
        let digits = gutterDigits
        let anchors = anchors
        // Lazy. A file of three thousand patch lines built every one of
        // its rows on every pass of the body -- and the body runs again
        // whenever the pointer crosses a row. Each row costs a word
        // split, a kind, and a painted line; the painting is cached, but
        // the cache holds two thousand lines and a file this size does
        // not fit in it, so the ones scrolled past were repainted every
        // time. Only what is on screen is built now.
        LazyVStack(alignment: .leading, spacing: 0) {
            // Read once rather than per row: it is a computed property,
            // and asking it inside the loop rebuilt the whole map for
            // every line of the file.
            let hanging = anchors
            let blame = tools?.blame(path, isWholeFile)
            let all = blame == nil ? [] : lines
            ForEach(isWholeFile ? lines.filter { !DiffPatchLine.isHunkHeader($0.text) } : lines) { line in
                if let gap = gaps[line.id] {
                    expanded(gap, digits: digits)
                }
                if let end = movedEnd(of: line), end.opens, let tools {
                    MovedCaption(
                        end: end, side: line.number.new == nil ? .old : .new, path: path,
                        visit: tools.visit
                    )
                    .frame(width: column, alignment: .leading)
                }
                row(line, digits: digits, carrying: hanging[line.id])
                    .blamed(
                        blame, DiffSearch.line(line.number),
                        above: all.indices.contains(line.id - 1)
                            ? DiffSearch.line(all[line.id - 1].number) : nil
                    )
                if let said = tools?.annotations(in: path, at: line.number.new), !said.isEmpty {
                    AnnotationRows(annotations: said).frame(width: column, alignment: .leading)
                }
                if let here = hanging[line.id] {
                    conversations(here)
                        .frame(width: column, alignment: .leading)
                        .zIndex(here.contains { boxes.isReplying(to: $0.id) } ? 1 : 0)
                }
                if let writing {
                    drafting(line, writing: writing)
                        .frame(width: column, alignment: .leading)
                        .zIndex(isDrafting(line) ? 1 : 0)
                }
            }
            // Whatever follows the last hunk, which has no patch line to
            // hang off.
            if let tail = gaps.values.first(where: { $0.afterPatchLine >= lines.count }) {
                expanded(tail, digits: digits)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .coordinateSpace(.named(Self.space))
        // What was pressed before the file was here, carried out now that
        // it is. Without this the first press only fetched, and a second
        // was needed to open what had already arrived.
        .onChange(of: content) {
            guard content?.lines != nil else { return }
            expansion.applyPending(Array(gaps.values))
        }
        .onReceive(NotificationCenter.default.publisher(for: .diffOpenDraft)) { _ in
            guard writing != nil else { return }
            for place in lines.lazy.compactMap({ addable($0.number) }).prefix(2) {
                let box = boxes.open(path: path, line: place.line, side: place.side)
                if box.text.isEmpty {
                    box.text = "Why does the module id lose its quotes here?"
                }
            }
        }
    }

    /// What is drawn where the patch is silent: the lines already opened,
    /// and a row offering whatever is left.
    @ViewBuilder
    private func expanded(_ gap: DiffGaps.Gap, digits: Int) -> some View {
        let text = content?.lines
        let shown = showsWholeFile ? [gap.first...gap.last] : expansion.shown(gap)
        // Above the lines where what is left is above them. Opening a
        // gap from the bottom puts the new lines at its bottom, so a row
        // drawn after them would sit between two lines that follow one
        // another, claiming something is missing between them.
        if expansion.remainderIsAbove(gap) { expander(gap) }
        // Named by the file's own line numbers. See the note in the
        // side-by-side patch: nested lists numbered from nought in every
        // stretch tell a lazy stack that two rows are the same row.
        ForEach(ContextLine.list(shown, from: text), id: \.number) { line in
            contextRow(
                line.source,
                number: DiffLineNumber(
                    old: line.number + gap.oldOffset,
                    new: line.number
                ),
                digits: digits
            )
            .blamed(
                tools?.blame(path, isWholeFile), DiffSpot(side: .new, number: line.number),
                above: shown.contains { $0.contains(line.number - 1) }
                    ? DiffSpot(side: .new, number: line.number - 1) : nil
            )
        }
        if !expansion.remainderIsAbove(gap) { expander(gap) }
    }

    @ViewBuilder
    private func expander(_ gap: DiffGaps.Gap) -> some View {
        if let left = expansion.gap(gap), !showsWholeFile {
            ExpanderRow(
                gap: left,
                content: content,
                isLoading: isFetchingContent && expansion.isAwaiting(gap),
                open: { open(gap, $0) }
            )
            .frame(width: column, alignment: .leading)
        }
    }

    /// A press on a gap. Where the file is not here yet it is remembered
    /// and carried out when it arrives: the press means "show me", and
    /// whether that needed a request is not the reader's business.
    private func open(_ gap: DiffGaps.Gap, _ end: DiffGaps.Opening) {
        guard content?.lines != nil else {
            expansion.await(gap, end)
            fetchContent?()
            return
        }
        expansion.open(gap, end)
    }

    /// An unchanged line that the patch left out, drawn like the
    /// unchanged lines it stands among -- because that is what it is.
    private func contextRow(
        _ source: String, number: DiffLineNumber, digits: Int
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            if showsLineNumbers { gutter(number, digits: digits) }
            Text(verbatim: " ")
                .font(.system(size: fontSize).monospaced())
                .frame(width: markerWidth, alignment: .leading)
            CodeText(
                source: source,
                language: language,
                // Not known for a line the patch never carried: the
                // highlighter is handed one line at a time and this one
                // has no neighbour in the patch to inherit from.
                insideComment: false,
                font: .system(size: fontSize).monospaced(),
                emphasis: [],
                emphasisTint: .clear
            )
            .followed(
                by: tools, at: landing(DiffSearch.line(number)),
                width: codeWidth(digits: digits), fontSize: fontSize
            )
            .padding(.trailing, 12)
        }
        .padding(.vertical, 1)
        .lineMenu(tools, at: landing(DiffSearch.line(number)))
    }

    /// Whether the box is open on this row.
    ///
    /// Worth knowing only so the row can be lifted above the ones under
    /// it. The list of names floats out of the box and over the code,
    /// which is where it belongs -- but a stack paints its children in
    /// order, and overflowing the bounds does not change the order. The
    /// rows below were therefore painted on top of the half of the list
    /// that had left the box, which is what let the diff show through it.
    private func isDrafting(_ line: PatchLine) -> Bool {
        guard let place = addable(line.number) else { return false }
        return boxes.isOpen(path: path, line: place.line, side: place.side)
    }

    /// What this row carries of the review being written: the remarks
    /// already on it, and the box where one is being written.
    @ViewBuilder
    private func drafting(_ line: PatchLine, writing: DraftWriting) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(remarks(at: line.number)) { comment in
                DraftRemarkView(comment: comment, writing: writing, boxes: boxes)
            }
            if let place = addable(line.number),
                let box = boxes.box(onLine: place.line, path: path, side: place.side) {
                DraftEditorView(
                    path: path, line: place.line,
                    startLine: box.place.startLine, side: place.side,
                    source: sourceLines(box.place.lines ?? place.line...place.line,
                                        on: place.side),
                    writing: writing, box: box, boxes: boxes
                )
            }
        }
    }

    /// The conversations hanging off one line.
    ///
    /// Its own function because the body around it had grown past what
    /// the type checker will untangle in one go -- it started guessing
    /// that a list of lines was a range of integers.
    private func conversations(_ here: [ReviewThread]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(here) { thread in
                ReviewThreadView(
                    thread: thread,
                    writing: writing,
                    replies: draftReplies(to: thread),
                    boxes: boxes,
                    isReplying: boxes.isReplying(to: thread.id)
                )
            }
        }
    }

    /// What the draft answers one conversation with.
    private func draftReplies(to thread: ReviewThread) -> [DraftComment] {
        draft.filter { $0.replyTo == thread.id }.sorted { $0.writtenAt < $1.writtenAt }
    }

    private func remarks(at number: DiffLineNumber) -> [DraftComment] {
        draft.filter { comment in
            // A reply is drawn inside the conversation it answers, not
            // again beneath the line it happens to share with it.
            guard !comment.isReply else { return false }
            return comment.side == .new ? comment.line == number.new : comment.line == number.old
        }
    }

    /// Which line of which file a remark on this row would be about.
    ///
    /// The new file wherever there is one, which is what GitHub means by
    /// the right-hand side; a line that was only removed is the other
    /// one. A row with neither -- a hunk header, a note -- is not a line
    /// anybody can say anything about.
    /// The code of these lines, as the diff holds it.
    ///
    /// Without the marker a patch puts in front of every line: that
    /// column belongs to the diff, not to the file, and a suggestion
    /// carrying it would offer to add a `+` to the author's source.
    ///
    /// Only the lines asked for, so a box open on three lines of a file
    /// of nine hundred copies three.
    private func sourceLines(
        _ wanted: ClosedRange<Int>, on side: ReviewThread.Side
    ) -> [Int: String] {
        var found: [Int: String] = [:]
        for line in lines {
            guard let number = side == .old ? line.number.old : line.number.new,
                wanted.contains(number)
            else { continue }
            found[number] = DiffWords.split(line.text, emphasis: []).body
        }
        return found
    }

    private func addable(_ number: DiffLineNumber) -> (line: Int, side: ReviewThread.Side)? {
        if let new = number.new { return writable?.contains(new) == false ? nil : (new, .new) }
        // In a narrowed diff the old side is not the pull request's base,
        // and a remark there would land on another line or on none.
        if let old = number.old, writable == nil { return (old, .old) }
        return nil
    }

    /// Where a changed line came from or went to. Never for a whole file,
    /// which is not a change.
    private func movedEnd(of line: PatchLine) -> MovedLines.End? {
        guard !isWholeFile, (line.number.old == nil) != (line.number.new == nil) else { return nil }
        return tools?.moved.end(of: DiffSearch.line(line.number), in: path)
    }

    private func landing(_ spot: DiffSpot?) -> DiffLanding? {
        spot.map { DiffLanding(path: path, line: $0, isWholeFile: isWholeFile) }
    }

    /// How much of the column is left for the code itself.
    private func codeWidth(digits: Int) -> CGFloat {
        let numbers = showsLineNumbers
            ? CGFloat(isWholeFile ? digits : digits * 2 + 1) * (markerWidth - 10) + 20 : 0
        return column - numbers - markerWidth - 12
    }

    private func row(
        _ line: PatchLine, digits: Int, carrying here: [ReviewThread]? = nil
    ) -> some View {
        let kind = DiffLineKind(line: line.text, insideHunk: line.insideHunk)
        let split = DiffWords.split(line.text, emphasis: line.emphasis)
        let spot = DiffSearch.line(line.number)
        let marks = find?.marks(in: split.body, path: path, at: spot) ?? (found: [], current: nil)
        return HStack(alignment: .top, spacing: 0) {
            if showsLineNumbers {
                if writing != nil, let place = addable(line.number) {
                    gutterButton(line, digits: digits, place: place)
                } else {
                    gutter(line.number, digits: digits)
                }
            }

            // The marker in a column of its own, so a line too long for the
            // page wraps under its code rather than where a `+` would be.
            Text(verbatim: split.marker)
                .font(.system(size: fontSize).monospaced())
                .foregroundStyle(.secondary)
                .frame(width: markerWidth, alignment: .leading)

            CodeText(
                source: split.body,
                // A hunk header is not code, and the marker column at the
                // start of every other line would have the highlighter
                // reading `-` as punctuation before a keyword. Colour the
                // code, not the diff.
                language: kind == .hunk ? nil : language,
                insideComment: line.insideComment,
                font: .system(size: fontSize).monospaced(),
                emphasis: split.emphasis,
                emphasisTint: kind.emphasis,
                found: marks.found,
                current: marks.current
            )
            .followed(
                by: tools, at: landing(spot), width: codeWidth(digits: digits), fontSize: fontSize
            )
            .foregroundStyle(kind.textTint)
            .padding(.trailing, 12)
        }
        .padding(.vertical, 1)
        .frame(maxWidth: .infinity, alignment: .leading)
        // In a plain rectangle: a bare colour background rounds its
        // corners on this system, which made every added and removed line
        // look like a pill.
        .background(kind.background(moved: movedEnd(of: line) != nil), in: Rectangle())
        .lineMenu(tools, at: landing(spot))
        // The same rule a conversation carries down its own left edge,
        // continued up over the line it is about. The two then read as
        // one block, and a reader scrolling past sees the mark on the
        // code rather than having to notice the prose under it. It sits
        // in the dozen points of padding the gutter already leaves.
        .overlay(alignment: .leading) {
            if let here, !here.isEmpty {
                mark(ReviewThread.tint(of: here))
            }
        }
        // One element per line rather than one per coloured token.
        // Resolving the attributed text of every token is where nearly all
        // of the layout time went on a large diff: a thousand lines of
        // code made thousands of accessibility nodes, each walked again on
        // every frame of a scroll.
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: line.text))
        // What the search scrolls to. Named by file and line rather than
        // by position, so it is one name in the whole column.
        .id(spot.map { DiffSearch.target(path, $0) } ?? "\(path)\u{1}#\(line.id)")
    }

    /// The mark on a line a conversation hangs off.
    ///
    /// A capsule at the card's own inset rather than a bar against the
    /// window edge, so the mark and the outline below it stand on one
    /// vertical line. Square against the edge, it read as a scrollbar.
    private func mark(_ tint: Color) -> some View {
        Capsule()
            .fill(tint)
            .frame(width: 3)
            .padding(.vertical, 1)
            .padding(.leading, ReviewThreadView.inset)
    }

    /// The two numbers, old then new, before the line itself.
    ///
    /// Plain `Text` rather than the selectable kind the code uses, so
    /// copying a passage out of the diff copies the code and not a column
    /// of numbers down its left-hand side.
    ///
    /// Padded to a set number of digits with figure spaces rather than laid
    /// out with fixed frames: in a monospaced font that is what lines the
    /// columns up, and it costs no measurement.
    /// The line's number, which turns into a plus under the pointer.
    ///
    /// Nothing in the resting diff says a line can be remarked on, which
    /// is deliberate: a column of pluses beside every line of code is a
    /// column of noise. It costs nothing to find, because it is where the
    /// pointer already is.
    private func gutterButton(
        _ line: PatchLine, digits: Int, place: (line: Int, side: ReviewThread.Side)
    ) -> some View {
        let block = self.block(covering: place.line, on: place.side)
        let isHere = hovered.holds("\(line.id)") || block != nil
        return Text(
            verbatim: Self.pad(line.number.old, to: digits) + " "
                + Self.pad(line.number.new, to: digits)
        )
        .font(.system(size: fontSize).monospaced())
        .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
        // The numbers step aside rather than being replaced, so the
        // code beside them does not shift by a character as the
        // pointer passes.
        .opacity(isHere ? 0 : 1)
        .overlay(alignment: .trailing) {
            if let block {
                // The block, as a bar down the gutter with a plus at
                // each end: what is drawn is what the remark will cover,
                // so there is nothing to count off against the numbers.
                marker(place.line, in: block)
            } else if isHere {
                // Filled rather than drawn: a plus in the same grey
                // as the numbers it stands among is something you
                // find only if you already knew it was there.
                plus
            }
        }
        .padding(.leading, 12)
        .padding(.trailing, 8)
        .contentShape(Rectangle())
        .pointerStyle(.link)
        .onHover { hovered.set("\(line.id)", $0) }
        .help("Write a remark about this line \u{2014} drag, or shift-click another, "
            + "to cover a block")
        // Reported only while a drag is on, so a diff nobody is
        // dragging in measures nothing.
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(Self.space)) } action: {
            drag.report($0, for: place.line)
        }
        // A press rather than a button: the same gesture has to serve a
        // click and a drag, and a Button would swallow the drag before
        // it had gone anywhere. Mouse-down starts it, so the rows are
        // already reporting by the time the pointer moves.
        .gesture(
            DragGesture(minimumDistance: 0, coordinateSpace: .named(Self.space))
                .onChanged { gesture in
                    if !drag.isDragging { drag.began(at: place.line, side: place.side) }
                    drag.moved(to: gesture.location)
                }
                .onEnded { _ in
                    defer { drag.ended() }
                    guard let range = drag.range else { return }
                    if range.lowerBound != range.upperBound {
                        boxes.extend(
                            from: range.lowerBound, to: range.upperBound,
                            path: path, side: place.side
                        )
                        anchor.set(range.lowerBound, path: path, side: place.side)
                    } else if NSEvent.modifierFlags.contains(.shift),
                        let from = anchor.line(path: path, side: place.side) {
                        // The second way to the same block, for one
                        // longer than the window and for anybody who
                        // would rather not hold a button down.
                        boxes.extend(from: from, to: place.line, path: path, side: place.side)
                    } else {
                        boxes.open(path: path, line: place.line, side: place.side)
                        anchor.set(place.line, path: path, side: place.side)
                    }
                }
        )
    }

    /// The name the patch's own coordinates go by, so a drag that began
    /// on one row can say which row it is over now.
    nonisolated static let space = "patch"

    /// The block this line belongs to: the one being dragged out, or the
    /// one a box is already open on.
    ///
    /// Both, because the mark should not vanish the moment the pointer
    /// is let go -- the box below says the lines in words, and the
    /// gutter says the same thing in the place you were just looking.
    private func block(covering line: Int, on side: ReviewThread.Side) -> ClosedRange<Int>? {
        if drag.isDragging, drag.side == side, let range = drag.range, range.contains(line) {
            return range
        }
        return boxes.block(covering: line, path: path, side: side)
    }

    private var plus: some View {
        Image(systemName: "plus")
            .font(.system(size: max(8, fontSize - 3), weight: .bold))
            .foregroundStyle(.white)
            .frame(width: fontSize + 5, height: fontSize + 5)
            .background(Ink.blue, in: RoundedRectangle(cornerRadius: 3))
    }

    /// A plus at each end of the block and a bar joining them.
    ///
    /// Square where the bar carries on and rounded where it stops, so a
    /// block of twelve lines reads as one thing rather than as twelve
    /// marks that happen to be in a row.
    private func marker(_ line: Int, in block: ClosedRange<Int>) -> some View {
        let isEnd = line == block.lowerBound || line == block.upperBound
        return ZStack {
            Rectangle()
                .fill(Ink.blue)
                .frame(width: fontSize + 5)
                .clipShape(
                    .rect(
                        topLeadingRadius: line == block.lowerBound ? 3 : 0,
                        bottomLeadingRadius: line == block.upperBound ? 3 : 0,
                        bottomTrailingRadius: line == block.upperBound ? 3 : 0,
                        topTrailingRadius: line == block.lowerBound ? 3 : 0
                    )
                )
            if isEnd {
                Image(systemName: "plus")
                    .font(.system(size: max(8, fontSize - 3), weight: .bold))
                    .foregroundStyle(.white)
            }
        }
        .frame(width: fontSize + 5)
    }

    private func gutter(_ number: DiffLineNumber, digits: Int) -> some View {
        Text(verbatim: isWholeFile
            ? Self.pad(number.new, to: digits)
            : Self.pad(number.old, to: digits) + " " + Self.pad(number.new, to: digits))
            .font(.system(size: fontSize).monospaced())
            .foregroundStyle(.tertiary)
            .padding(.leading, 12)
            .padding(.trailing, 8)
    }

    /// One character, plus the room either side of it.
    private var markerWidth: CGFloat {
        NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular)
            .maximumAdvancement.width + 10
    }

    static func pad(_ number: Int?, to digits: Int) -> String {
        let text = number.map(String.init) ?? ""
        return String(repeating: " ", count: max(0, digits - text.count)) + text
    }

}

/// What a line of a patch is, and how it is drawn.
///
/// At file scope rather than inside one of the two layouts: both read the
/// same patch lines, and a second copy of this would be the one that
/// drifts.
enum DiffLineKind {
    case added
    case removed
    case hunk
    case context

    /// `insideHunk` because `---` is a file header before the first `@@`
    /// and a removed Markdown rule after it, and the colour behind the
    /// row should not be the one thing in the diff that still disagrees.
    init(line: String, insideHunk: Bool = true) {
        if DiffPatchLine.isHunkHeader(line) {
            self = .hunk
        } else if DiffPatchLine.isFileHeader(line, insideHunk: insideHunk) {
            self = .context
        } else if line.hasPrefix("+") {
            self = .added
        } else if line.hasPrefix("-") {
            self = .removed
        } else {
            self = .context
        }
    }

    /// A line that only moved, on a band half as strong: it is not new,
    /// and the eye should go to what is.
    func background(moved: Bool) -> Color {
        guard moved else { return background }
        return switch self {
        case .added: .green.opacity(0.06)
        case .removed: .red.opacity(0.06)
        case .hunk, .context: background
        }
    }

    var background: Color {
        switch self {
        case .added: .green.opacity(0.14)
        case .removed: .red.opacity(0.14)
        case .hunk: Color(nsColor: .quaternaryLabelColor).opacity(0.35)
        case .context: .clear
        }
    }

    /// The stronger band behind the words that actually changed, where the
    /// line opposite is close enough to say which those are.
    ///
    /// The row's own colour at roughly twice the strength: a third colour
    /// would read as a third kind of change, and the point is "this part of
    /// this change", not something new.
    var emphasis: Color {
        switch self {
        case .added: .green.opacity(0.3)
        case .removed: .red.opacity(0.3)
        case .hunk, .context: .clear
        }
    }

    /// Only the hunk header is recoloured outright; added and removed lines
    /// keep their syntax colours and are told apart by the band behind them.
    var textTint: Color {
        switch self {
        case .hunk: Color(nsColor: .secondaryLabelColor)
        case .added, .removed, .context: Color(nsColor: .labelColor)
        }
    }
}

/// Which folders in the diff's file tree are open.
///
/// Everything is open to begin with: a diff is read rather than explored,
/// and a tree that arrives shut is a tree to click open before it says
/// anything. A folder closed by hand stays closed while the overlay is up.
final class OpenFolders: ObservableObject {
    @Published private(set) var shut: Set<String> = []

    func isOpen(_ path: String) -> Bool { !shut.contains(path) }

    func toggle(_ path: String) {
        if shut.contains(path) { shut.remove(path) } else { shut.insert(path) }
    }

    func shut(_ paths: Set<String>) { shut = paths }
}

/// One level of the file tree, and the levels under it.
///
/// `AnyView` around the recursion: a `some View` body that mentions its own
/// type is a type that contains itself, which the compiler will not build.
struct FileTreeRows: View {
    let nodes: [FileTree.Node]
    @ObservedObject var open: OpenFolders
    /// Where each file stands, so the list used for jumping also says what
    /// is left to read. Empty where the overlay has no ticks.
    var viewed: [String: FileViewedState] = [:]
    /// What each file still has open from the review, by path. The list is
    /// what somebody scans to decide where to go next, and an unanswered
    /// remark is the best reason there is to go somewhere.
    var comments: [String: ReviewThreadPlacement.OpenComments] = [:]
    /// How many unsent remarks of your own stand on each file. Drawn
    /// apart from the count above it: one is what the review is waiting
    /// on, the other is what you have not sent yet.
    var drafts: [String: Int] = [:]
    /// How many matches of the search each file holds, while there is one.
    var found: [String: Int] = [:]
    /// How much has been said about the pull request rather than about
    /// a line of it, for the entry at the end. Nought draws no badge,
    /// which is what an untouched conversation deserves.
    var conversationCount: Int = 0
    /// What the pull request changed, where the tree holds every file of
    /// the commit. Nil where every file in it is a change.
    var changedPaths: Set<String>?
    /// What the checks said about lines of each file.
    var annotations: [String: [Int: [CheckAnnotation]]] = [:]
    /// The files this person answers for, with the owner that makes it so.
    var owned: [String: [String]] = [:]
    var isGenerated: (String) -> Bool = { _ in false }
    /// Ticks everything under a folder, or takes the ticks back. Nil leaves
    /// the folders without one.
    var tickAll: ((_ viewed: Bool, _ paths: [String]) -> Void)?
    /// The file the diff is showing, which this list marks.
    var current: String?
    /// What to do when one is picked.
    var choose: (String) -> Void = { _ in }

    var body: some View {
        ForEach(FileTree.rows(nodes, shut: open.shut)) { row in
            switch row.node {
            // Buttons rather than tap gestures. A list row swallows a
            // plain gesture: with `onTapGesture` on these, clicking a file
            // neither marked it nor moved the diff, and clicking a folder
            // did not even fold it.
            case .file(let file):
                Button { choose(file.path) } label: {
                    fileRow(file, depth: row.depth)
                }
                .buttonStyle(.plain)
            case .folder(let folder):
                HStack(spacing: 4) {
                    Button { open.toggle(folder.path) } label: {
                        folderRow(folder, depth: row.depth)
                    }
                    .buttonStyle(.plain)
                    if let tickAll { folderTick(folder, tickAll) }
                }
            }
        }
    }

    /// How far one level is set in.
    ///
    /// Eight points. Measured at ten, six levels of a PHP module spent
    /// sixty of the list's two hundred and sixty on indentation alone. At
    /// four the levels ran together once the tree held the whole
    /// checkout; eight is the least that leaves room between the guides
    /// for each level to be told from the next.
    private static let step: CGFloat = 8
    /// Room for the triangle, so a file sits under its folder's name
    /// rather than under its triangle.
    private static let twistWidth: CGFloat = 12
    /// What the list holds back at its leading edge whatever it is told.
    ///
    /// `listRowInsets` does not give it back and neither does
    /// `contentMargins`, so the rows are pulled back over it. It is worth
    /// about two characters of every file name.
    private static let listInset: CGFloat = 10

    private func indent(_ depth: Int) -> CGFloat { CGFloat(depth) * Self.step }

    /// Lines down from each folder above this row. Taller than the row by
    /// the gap the list leaves between rows, so they join up.
    private func guides(_ depth: Int) -> some View {
        // Offset: the row's spacing before the triangle, and half the glyph.
        IndentGuides(depth: depth, step: Self.step, offset: 9)
            .padding(.leading, 4)
            .padding(.vertical, -4)
    }

    /// A file of the commit the pull request did not touch: drawn grey,
    /// so the changes still stand out among twenty thousand.
    private func isUnchanged(_ file: ChangedFile) -> Bool {
        changedPaths.map { !$0.contains(file.path) } ?? false
    }

    /// How much of a folder has been read, on the button that ticks all of
    /// it.
    private func folderTick(
        _ folder: FileTree.Folder, _ tick: @escaping (Bool, [String]) -> Void
    ) -> some View {
        let files = folder.files
        let progress = ReadProgress(
            of: files, isGenerated: isGenerated, isRead: { viewed[$0] == .viewed }
        )
        let isDone = files.allSatisfy { viewed[$0.path] == .viewed }
        return Button { tick(!isDone, files.map(\.path)) } label: {
            HStack(spacing: 3) {
                if !isDone, progress.filesRead > 0 {
                    Text(verbatim: "\(progress.percent)%").monospacedDigit()
                }
                Image(systemName: isDone ? "checkmark.circle.fill" : "circle")
            }
            .font(.caption2)
            .foregroundStyle(isDone ? Ink.green : Ink.gray)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help(isDone
            ? "Take the ticks in \(folder.path) back"
            : "Mark everything in \(folder.path) as viewed. \(progress.linesRead) of \(progress.lines) changed lines read so far.")
        .accessibilityLabel(isDone ? "Unmark \(folder.name) as viewed" : "Mark \(folder.name) as viewed")
    }

    private func fileRow(_ file: ChangedFile, depth: Int) -> some View {
        let state = viewed[file.path] ?? .unviewed
        return HStack(alignment: .firstTextBaseline, spacing: 6) {
            Spacer()
                .frame(width: indent(depth) + Self.twistWidth)
            if file.isConversation {
                Image(systemName: "bubble.left.and.bubble.right")
                    .foregroundStyle(.secondary)
            } else {
                let icon = FileIcon.of(file.path)
                Image(systemName: icon.symbol)
                    .foregroundStyle(isUnchanged(file) ? AnyShapeStyle(.tertiary) : AnyShapeStyle(icon.color))
                    .frame(width: 14)
                    .accessibilityHidden(true)
            }
            // Only where it says something. Nearly every file in a review
            // is modified, so a pencil beside all of them is a column of
            // one repeated symbol -- and in a list this narrow that column
            // costs as much as two levels of indentation.
            if file.change != .modified, !file.isConversation, !isUnchanged(file) {
                Image(systemName: file.change.symbolName)
                    .foregroundStyle(.secondary)
                    .help(file.change.label)
            }
            // The name only: the folders above it carry the rest, which is
            // the whole point of the tree.
            Text(file.isConversation
                ? "Conversation" : (file.path as NSString).lastPathComponent)
                .lineLimit(1)
                .truncationMode(.middle)
                .foregroundStyle(state == .viewed || isUnchanged(file) ? AnyShapeStyle(.secondary) : AnyShapeStyle(.primary))
            if state != .unviewed {
                Image(systemName: state.symbolName)
                    .font(.caption)
                    .foregroundStyle(state == .viewed ? Ink.green : Ink.orange)
                    .help(state.label)
            }
            if let owners = owned[file.path] {
                Image(systemName: "person.fill")
                    .font(.caption2)
                    .foregroundStyle(Ink.teal)
                    .help("Yours to look after, as \(owners.joined(separator: ", "))")
            }
            if !file.isConversation, !isUnchanged(file), isGenerated(file.path) {
                Image(systemName: "gearshape")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .help("Written by a tool. Not counted in what is left to read.")
            }
            Spacer(minLength: 4)
            if let said = annotations[file.path]?.values.flatMap({ $0 }), !said.isEmpty {
                let worst = CheckAnnotation.Level.allCases.first { level in
                    said.contains { $0.level == level }
                } ?? .notice
                HStack(spacing: 2) {
                    Image(systemName: worst.symbolName)
                    Text(verbatim: "\(said.count)").monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(worst.tint)
                .help(said.count == 1 ? "1 message from the checks" : "\(said.count) messages from the checks")
            }
            if file.isConversation, conversationCount > 0 {
                HStack(spacing: 2) {
                    Image(systemName: "bubble.left.fill")
                    Text(verbatim: "\(conversationCount)").monospacedDigit()
                }
                .font(.caption2)
                .foregroundStyle(.secondary)
            }
            if let hits = found[file.path] {
                HStack(spacing: 2) {
                    Image(systemName: "magnifyingglass")
                    Text(verbatim: "\(hits)").monospacedDigit()
                }
                .font(.caption2.weight(.semibold))
                .foregroundStyle(Ink.yellow)
                .help(hits == 1 ? "1 match" : "\(hits) matches")
            }
            if let mine = drafts[file.path], mine > 0 {
                draftBadge(mine)
            }
            if let open = comments[file.path] {
                badge(open)
            }
            if file.additions > 0 {
                Text(verbatim: "+\(file.additions)")
                    .foregroundStyle(Ink.green).monospacedDigit()
            }
            if file.deletions > 0 {
                Text(verbatim: "\u{2212}\(file.deletions)")
                    .foregroundStyle(Ink.red).monospacedDigit()
            }
        }
        .font(.caption)
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(alignment: .leading) { guides(depth) }
        .padding(.leading, -Self.listInset)
        // Drawn here rather than left to the list, which would not draw it
        // at all for a flat row of mixed kinds.
        .background(
            file.path == current ? Color.secondary.opacity(0.22) : .clear,
            in: RoundedRectangle(cornerRadius: 5)
        )
        .contentShape(Rectangle())
        .pointerStyle(.link)
        .help(file.isConversation
            ? "What was said about the pull request rather than about a line of it"
            : file.path)
    }

    /// How much is open, for a file or for a whole folder.
    ///
    /// Blue because the other marks in this row are spoken for: green and
    /// red are the size of the change, green and orange are whether it has
    /// been read. An unanswered remark is none of those.
    private func badge(_ open: ReviewThreadPlacement.OpenComments) -> some View {
        HStack(spacing: 2) {
            Image(systemName: "bubble.left.fill")
            Text(verbatim: open.text).monospacedDigit()
        }
        .font(.caption2)
        // Blue while something is still waiting on you, grey once it is
        // all settled: a file whose remarks have been dealt with should
        // say so without asking for attention a second time.
        .foregroundStyle(
            open.conversations > 0 ? Ink.blue : Ink.gray
        )
        .help(open.label)
    }

    /// Your own remarks on a file, written and not sent.
    ///
    /// The pencil and the purple are what an unsent remark already wears
    /// where it is drawn in the diff, so the mark in the tree and the
    /// thing it stands for are recognisably the same. Kept apart from the
    /// bubble beside it on purpose: a conversation is what the review is
    /// waiting on, an unsent remark is what everybody else is.
    private func draftBadge(_ count: Int) -> some View {
        HStack(spacing: 2) {
            Image(systemName: "pencil.line")
            Text(verbatim: "\(count)").monospacedDigit()
        }
        .font(.caption2)
        .foregroundStyle(Ink.purple)
        .help(count == 1 ? "1 remark not sent yet" : "\(count) remarks not sent yet")
    }

    private func folderRow(_ folder: FileTree.Folder, depth: Int) -> some View {
        HStack(spacing: 6) {
            Spacer()
                .frame(width: indent(depth))
            Image(systemName: open.isOpen(folder.path) ? "chevron.down" : "chevron.right")
                .font(.caption2)
                .foregroundStyle(.tertiary)
                .frame(width: Self.twistWidth, alignment: .leading)
            Image(systemName: open.isOpen(folder.path) ? "folder.fill" : "folder")
                .foregroundStyle(Color.accentColor)
                .frame(width: 14)
                .accessibilityHidden(true)
            Text(folder.name)
                .lineLimit(1)
                .truncationMode(.head)
            Spacer(minLength: 4)
            // No mark here, deliberately. A folder used to carry the sum
            // of what its files held, and every level above it carried
            // that sum again -- so one remark on one test drew a bubble
            // on the file, on its folder, on the module and on the
            // repository. In a review of any size the column read as
            // remarks everywhere and pointed at none of them. The mark
            // belongs where the remark is.
            Text(verbatim: "\(folder.fileCount)")
                .monospacedDigit()
                .foregroundStyle(.tertiary)
        }
        .font(.caption.weight(.medium))
        .foregroundStyle(.secondary)
        // The same inset as a file's row, so the guides under a folder's
        // triangle and beside its files are one line.
        .padding(.vertical, 2)
        .padding(.horizontal, 4)
        .background(alignment: .leading) { guides(depth) }
        .padding(.leading, -Self.listInset)
        .help(folder.path)
        // The whole row, not just the triangle: a folder's name is the
        // thing anybody aims at, and it is the wider target by far.
        .contentShape(Rectangle())
        .pointerStyle(.link)
    }
}

/// What the diff overlay may do with the pull request it is showing.
///
/// A plain description rather than the app's state, so the overlay stays a
/// view: it asks whether it may offer the button, and hands the two verbs
/// back to whoever built it.
struct ReviewActions {
    let title: String
    let repository: String
    let number: Int
    let didAuthor: Bool
    let viewerState: ReviewState?
    let isAutoMergeArmed: Bool
    let isBusy: Bool
    /// Whether the question is on screen for this pull request.
    let isConfirming: Bool
    /// Why the last attempt wrote nothing, if there was one.
    let failure: String?
    /// How many remarks are waiting to go with it.
    ///
    /// Remarks on lines, which is what the approve button counts: a
    /// reviewer who has forgotten they wrote three should find that out
    /// before pressing, not after.
    let remarks: Int
    /// Whether anything at all is waiting to go -- those remarks, what
    /// the review says about the whole, or a remark for the
    /// conversation.
    ///
    /// Apart from the count because the two answer different questions.
    /// A review that is only a sentence about the whole has nought
    /// remarks and is still a review worth sending, and the buttons go
    /// by this.
    var hasUnsent: Bool = false
    /// Whether anything waiting can travel inside a review.
    ///
    /// Asking for changes needs words of its own: GitHub refuses a
    /// change request carrying neither a body nor a remark on a line.
    /// So where the only thing written is for the conversation, that
    /// button stays the errand to the browser it has always been.
    var hasReviewWords: Bool = false
    /// Looks at the head commit and, if it still matches, raises the
    /// question. Writes nothing either way.
    let ask: (ApprovalQuery.Event) async -> Void
    let cancel: () -> Void
    /// True when GitHub took the review.
    let approve: () async -> Bool
}

/// Which of the three the question on screen is asking about, so it can
/// be worded.
@MainActor
final class AskedEvent: ObservableObject {
    @Published var event: ApprovalQuery.Event = .approve
}

/// Where the diff is being read, for as long as it is open.
///
/// View-local state without `@State`, whose macro ships only with Xcode.
@MainActor
final class DiffPlace: ObservableObject {
    /// The file at the top of the column, as the scroll view reports it.
    ///
    /// Read only. Handing it back to `scrollPosition(id:)` is what made
    /// folding a comment scroll the page: that modifier does not merely
    /// report where you are, it *holds* the named view in place, and it
    /// re-applies that hold whenever the content changes size -- which is
    /// exactly what opening a conversation does. Asked to keep a file
    /// whose top is far above the window, it dragged the page back to it.
    @Published var path: String?

    /// A file to go to, held only until the scroll view has gone there.
    ///
    /// This is the half of `scrollPosition` worth keeping: setting it
    /// scrolls, and clearing it straight afterwards leaves the scroll view
    /// with nothing to hold on to, so the next change of content moves
    /// only what is below it.
    @Published var wanted: String?

    /// What the scroll view reports, taken only when it is news.
    ///
    /// `@Published` fires on every assignment, equal or not, and the
    /// scroll view reports the file at the top on every frame -- so
    /// scrolling through one long file told the overlay sixty times a
    /// second that nothing had changed, and the overlay drew itself again
    /// each time: the tree of every file, and a section for each of them.
    ///
    /// Nil is not an answer either. The scroll view reports it while the
    /// content settles, and taking it would put the mark in the list out
    /// just as the reader arrives somewhere.
    func report(_ seen: String?) {
        guard let seen, seen != path else { return }
        path = seen
    }

    /// Sends the diff to a file, from the list beside it or from a tick.
    func go(to path: String?) {
        self.path = path
        wanted = path
    }
}

/// The conversation the keyboard went to last.
@MainActor
final class DiffStop: ObservableObject {
    /// Counts the jumps, so that going to the same one twice is two.
    @Published private(set) var request = 0
    private(set) var hit: DiffHit?
    private(set) var last: String?

    func go(to stop: ConversationStop) {
        hit = stop.hit
        last = stop.threadID
        request += 1
    }
}

/// How wide the file list beside the diff is.
///
/// View-local state without `@State`, whose macro ships only with Xcode.
@MainActor
final class SidebarWidth: ObservableObject {
    @Published var width: CGFloat = Settings.defaultDiffSidebarWidth
}

/// The edge between the file list and the diff, which can be moved.
///
/// Its own view, holding its own state, so that dragging it redraws the
/// line and nothing else. Kept on the overlay, the proposed width redrew
/// the whole diff on every frame of the drag for a number only the line
/// was waiting on.
private struct SidebarHandle: View {
    /// Which side of the window the panel being dragged is on.
    ///
    /// It decides the sign of the arithmetic and nothing else: on the
    /// left, dragging right widens the panel; on the right it narrows it,
    /// because the edge being moved is its leading edge.
    enum Side { case leading, trailing }

    /// Where the edge is now. It does not move until the hand comes off.
    let width: CGFloat
    var side: Side = .leading
    var clamp: @MainActor (Double) -> Double = Settings.clampedSidebarWidth
    let commit: (CGFloat) -> Void

    @StateObject private var drag = HandleDrag()

    var body: some View {
        // A filled shape rather than `Color.clear`, whose hit testing is
        // not something to lean on: the first version of this was a clear
        // strip marked only by a hairline, and it could not be caught with
        // a mouse at all. Nearly-invisible grey is a surface either way,
        // and it shows itself under the pointer so there is something to
        // aim at.
        Rectangle()
            .fill(Color.secondary.opacity(drag.isHovering ? 0.22 : 0.001))
            .frame(width: Self.width)
            // Drawn, not felt: the line says where the edge is, the strip
            // around it is what the hand catches.
            .overlay(Divider().allowsHitTesting(false))
            .contentShape(Rectangle())
            // Not asked during a drag: the strip follows the pointer a
            // frame behind, so the answer keeps changing and the highlight
            // blinks all the way across.
            .onHover { if drag.proposed == nil { drag.isHovering = $0 } }
            .pointerStyle(.columnResize)
            // While the hand is on it the line goes where the pointer
            // goes, and the diff behind it stays where it was. Every line
            // of the diff wraps to its column, so changing that column on
            // every frame re-wraps the whole file sixty times a second --
            // which is not resizing, it is flickering.
            .offset(
                x: ((drag.proposed ?? width) - width) * (side == .leading ? 1 : -1)
            )
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { gesture in
                        drag.isHovering = true
                        drag.proposed = clamp(Settings.draggedWidth(
                            from: width,
                            by: gesture.translation.width,
                            onTrailingEdge: side == .trailing
                        ))
                    }
                    .onEnded { _ in
                        if let proposed = drag.proposed { commit(proposed) }
                        drag.proposed = nil
                    }
            )
    }

    /// Twelve points, centred on the line: six either side is what a mouse
    /// can find without aiming. The strip is invisible until the pointer
    /// is over it, so the width costs the diff nothing to look at.
    private static let width: CGFloat = 12
}

/// What the edge is doing, watched by the edge alone.
@MainActor
private final class HandleDrag: ObservableObject {
    @Published var proposed: CGFloat?
    @Published var isHovering = false
}
