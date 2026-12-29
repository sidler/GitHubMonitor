import AppKit
import SwiftUI

/// Where the pointer is in a diff, and where it last was.
///
/// Nothing here is published. It changes with every movement of the mouse,
/// and what reads it -- a key, a click -- asks at that moment.
@MainActor
final class DiffPointer: ObservableObject {
    /// A line of code as it is drawn, for finding the word under a point.
    struct Line {
        let landing: DiffLanding
        let source: String
        let width: CGFloat
        let fontSize: Double
    }

    /// The line under the pointer at this moment, and where on it.
    private(set) var under: (line: Line, at: CGPoint)?
    /// The line the reader is at, as closely as is known: the last one the
    /// pointer was on, or the one a jump arrived at since.
    private(set) var landing: DiffLanding?

    /// Where the mouse was when a jump arrived. A jump moves the lines
    /// under a pointer that has not moved, and those are not where
    /// anybody is reading.
    private var parked: NSPoint?
    private var monitor: Any?

    /// Whether `landing` says where the reader is now, rather than where
    /// they were some files ago.
    var isCurrent: Bool { parked != nil || under != nil }

    func moved(to line: Line, at point: CGPoint) {
        under = (line, point)
        aim(with: NSEvent.modifierFlags)
        if let parked, parked == NSEvent.mouseLocation { return }
        parked = nil
        landing = line.landing
    }

    func left(_ landing: DiffLanding) {
        guard under?.line.landing == landing else { return }
        under = nil
        aim(with: NSEvent.modifierFlags)
    }

    /// Whether a click now would look a name up.
    private(set) var isAiming = false

    /// Shows the hand while Command is held over a name, as over a link.
    func aim(with keys: NSEvent.ModifierFlags) {
        let aims = Self.isCommand(keys) && name != nil
        defer { isAiming = aims }
        if aims {
            NSCursor.pointingHand.set()
            // And once more after the event: the code is selectable text,
            // which answers the same movement with its own cursor.
            DispatchQueue.main.async { [weak self] in
                MainActor.assumeIsolated {
                    if self?.isAiming == true { NSCursor.pointingHand.set() }
                }
            }
        } else if isAiming {
            (under == nil ? NSCursor.arrow : .iBeam).set()
        }
    }

    /// Command and nothing with it.
    private static func isCommand(_ keys: NSEvent.ModifierFlags) -> Bool {
        keys.intersection([.command, .option, .control, .shift]) == .command
    }

    /// A jump arrived.
    func arrived(at landing: DiffLanding) {
        self.landing = landing
        under = nil
        parked = NSEvent.mouseLocation
    }

    /// The name under the pointer.
    var name: String? {
        guard let under, let offset = Self.character(at: under.at, in: under.line) else { return nil }
        return SymbolLookup.name(in: under.line.source, at: offset)
    }

    /// Which character of a line is at a point of it.
    ///
    /// Laid out again rather than asked: SwiftUI's text answers no such
    /// question, and in a font with one width this comes out the same.
    static func character(at point: CGPoint, in line: Line) -> Int? {
        guard !line.source.isEmpty else { return nil }
        let storage = NSTextStorage(
            string: line.source,
            attributes: [.font: NSFont.monospacedSystemFont(ofSize: line.fontSize, weight: .regular)]
        )
        let layout = NSLayoutManager()
        let container = NSTextContainer(
            size: CGSize(width: max(line.width, 20), height: .greatestFiniteMagnitude)
        )
        container.lineFragmentPadding = 0
        layout.addTextContainer(container)
        storage.addLayoutManager(layout)
        layout.ensureLayout(for: container)

        let glyph = layout.glyphIndex(for: point, in: container)
        // Past the end of a line the nearest glyph is its last one, which
        // is not under the pointer.
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: container)
            .insetBy(dx: -1, dy: -4).contains(point)
        else { return nil }
        let index = String.Index(
            utf16Offset: layout.characterIndexForGlyph(at: glyph), in: line.source
        )
        guard index < line.source.endIndex else { return nil }
        return line.source.distance(from: line.source.startIndex, to: index)
    }

    /// Listens for Command and clicks with it on a name, and for scrolling.
    ///
    /// By the window's events rather than by a gesture: the code is
    /// selectable text, which keeps the clicks on it for itself.
    func listen(_ click: @escaping @MainActor (_ name: String, _ from: DiffLanding) -> Void) {
        guard monitor == nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.leftMouseDown, .scrollWheel, .flagsChanged]
        ) { [weak self] event in
            let kind = event.type
            let keys = event.modifierFlags
            let taken = MainActor.assumeIsolated { () -> Bool in
                guard let self, let under = self.under else { return false }
                if kind == .flagsChanged {
                    self.aim(with: keys)
                    return false
                }
                if kind == .scrollWheel {
                    // The reader is moving on their own again.
                    self.parked = nil
                    return false
                }
                guard Self.isCommand(keys), let name = self.name else { return false }
                click(name, under.line.landing)
                return true
            }
            return taken ? nil : event
        }
    }

    func stopListening() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        under = nil
        aim(with: [])
    }
}

/// Where a review has been, and where it was last sent.
@MainActor
final class DiffTrail: ObservableObject {
    @Published private(set) var history = JumpHistory()
    /// Counts the jumps, so that going to the same place twice is two.
    @Published private(set) var request = 0
    private(set) var destination: DiffLanding?

    func leave(_ here: DiffLanding?) {
        if let here { history.leave(here) }
    }

    func go(to landing: DiffLanding, from here: DiffLanding?) {
        leave(here)
        send(to: landing)
    }

    /// Without a note of where from: a step rather than a jump.
    func send(to landing: DiffLanding) {
        destination = landing
        request += 1
    }

    func back(from here: DiffLanding?) -> Bool {
        guard let here, let place = history.back(from: here) else { return false }
        send(to: place)
        return true
    }

    func forward(from here: DiffLanding?) -> Bool {
        guard let here, let place = history.forward(from: here) else { return false }
        send(to: place)
        return true
    }
}

// MARK: - What the rows need

/// What a line of a diff shows and offers besides its code.
///
/// Through the environment, as the search's marks are: both layouts draw
/// the same things, and neither has a say in them.
@MainActor
struct DiffTools {
    let pointer: DiffPointer
    var annotations: [String: [Int: [CheckAnnotation]]] = [:]
    var moved: MovedLines = .none
    var visit: (DiffLanding) -> Void = { _ in }
    var askLastChange: ((DiffLanding) -> Void)?
    var openInEditor: ((DiffLanding) -> Void)?
    /// Who wrote the lines of a file, where that is to be shown.
    var blame: (_ path: String, _ isWholeFile: Bool) -> FileBlame? = { _, _ in nil }

    func annotations(in path: String, at line: Int?) -> [CheckAnnotation] {
        line.flatMap { annotations[path]?[$0] } ?? []
    }
}

private struct DiffToolsKey: EnvironmentKey {
    static let defaultValue: DiffTools? = nil
}

extension EnvironmentValues {
    var diffTools: DiffTools? {
        get { self[DiffToolsKey.self] }
        set { self[DiffToolsKey.self] = newValue }
    }
}

extension CodeText {
    /// Tells the pointer which line it is on.
    @ViewBuilder
    func followed(
        by tools: DiffTools?, at landing: DiffLanding?, width: CGFloat, fontSize: Double
    ) -> some View {
        if let tools, let landing {
            let line = DiffPointer.Line(
                landing: landing, source: source, width: width, fontSize: fontSize
            )
            onContinuousHover(coordinateSpace: .local) { phase in
                switch phase {
                case .active(let point): tools.pointer.moved(to: line, at: point)
                case .ended: tools.pointer.left(landing)
                }
            }
        } else {
            self
        }
    }
}

extension View {
    /// What can be asked about one line, on a right click.
    @ViewBuilder
    func lineMenu(_ tools: DiffTools?, at landing: DiffLanding?) -> some View {
        if let tools, let landing {
            contextMenu {
                if let ask = tools.askLastChange {
                    Button("Who Last Changed This Line") { ask(landing) }
                }
                if let open = tools.openInEditor {
                    Button("Open in Editor") { open(landing) }
                }
                if !landing.isWholeFile,
                    let end = tools.moved.end(of: landing.line, in: landing.path)
                {
                    Button(landing.line?.side == .new ? "Show Where It Came From" : "Show Where It Went") {
                        tools.visit(DiffLanding(path: end.path, line: end.line))
                    }
                }
            }
        } else {
            self
        }
    }
}

/// What the checks said about one line, under it.
struct AnnotationRows: View {
    let annotations: [CheckAnnotation]
    /// Where the annotations stand at the top of a file rather than under
    /// their line, each says which line it means.
    var namesLines = false

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(annotations) { note in
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: note.level.symbolName).foregroundStyle(note.level.tint)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(heading(note)).fontWeight(.medium)
                        // As it came: what a tool prints is lined up with
                        // spaces and full of characters Markdown would eat.
                        Text(verbatim: note.message).textSelection(.enabled)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(Ink.wash(note.level.wash, 0.1), in: RoundedRectangle(cornerRadius: 5))
            }
        }
        .font(.caption)
        .padding(.horizontal, 12)
        .padding(.vertical, 3)
    }

    private func heading(_ note: CheckAnnotation) -> String {
        [note.check, note.title ?? "", namesLines ? "line \(note.line)" : ""]
            .filter { !$0.isEmpty }.joined(separator: " \u{00B7} ")
    }
}

extension CheckAnnotation.Level {
    var symbolName: String {
        switch self {
        case .failure: "xmark.octagon.fill"
        case .warning: "exclamationmark.triangle.fill"
        case .notice: "info.circle.fill"
        }
    }

    var tint: Color {
        switch self {
        case .failure: Ink.red
        case .warning: Ink.orange
        case .notice: Ink.blue
        }
    }

    var wash: Color {
        switch self {
        case .failure: .red
        case .warning: .orange
        case .notice: .blue
        }
    }
}

/// The line over a block of code that is only in another place now.
struct MovedCaption: View {
    let end: MovedLines.End
    /// Which end of the move this is.
    let side: ReviewThread.Side
    let path: String
    let visit: (DiffLanding) -> Void

    var body: some View {
        Button { visit(DiffLanding(path: end.path, line: end.line)) } label: {
            HStack(spacing: 5) {
                Image(systemName: "arrow.up.and.down.text.horizontal")
                Text(verbatim: "\(side == .new ? "Moved here from" : "Moved to") \(place)")
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            .font(.caption)
            .foregroundStyle(Ink.secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help("The same lines, indentation aside. Click to go to the other end.")
    }

    private var place: String {
        end.path == path ? "line \(end.line.number)" : "\(end.path):\(end.line.number)"
    }
}

// MARK: - The panel under the diff

/// What was asked about a name or a line, answered under the diff.
@MainActor
final class DiffPanel: ObservableObject {
    enum Content {
        case symbol(Symbol)
        case origin(Origin)
        case note(String)
        case waiting(String)
    }

    struct Symbol {
        enum Status {
            case searching
            /// The commit's files are not here to be searched.
            case needsFiles
            case found(SymbolLookup.Answer)
            case failed(String)
        }

        let name: String
        let from: DiffLanding
        var status: Status = .searching
    }

    struct Origin {
        let asked: DiffLanding
        /// The file and line to look up. Nil for a line that has no past.
        let file: FileAtCommit?
        let line: Int
    }

    @Published var content: Content?

    /// While a file is on its way to the editor, so one press is one file.
    var isOpening = false {
        didSet { hasWaited = false }
    }
    private var hasWaited = false

    var isWaiting: Bool {
        if case .waiting = content { true } else { false }
    }

    /// Says what is being waited for, but not over something asked for
    /// since, nor after it was closed.
    func wait(_ words: String) {
        guard !hasWaited || isWaiting else { return }
        hasWaited = true
        content = .waiting(words)
    }
}

/// The panel itself.
struct DiffPanelView: View {
    @ObservedObject var panel: DiffPanel
    let origin: (FileAtCommit) -> LineOriginsState?
    let pullRequest: (LineOrigin, FileAtCommit) async -> LineOrigin.PullRequest?
    let loadFiles: () -> Void
    let filesStage: String?
    let visit: (SymbolLookup.Mention) -> Void

    var body: some View {
        if let content = panel.content {
            VStack(alignment: .leading, spacing: 0) {
                Divider()
                HStack(alignment: .top, spacing: 8) {
                    answer(content).frame(maxWidth: .infinity, alignment: .leading)
                    Button { panel.content = nil } label: { Image(systemName: "xmark.circle.fill") }
                        .buttonStyle(.accessoryBar)
                        .foregroundStyle(.secondary)
                        .help("Close")
                        .accessibilityLabel("Close")
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .font(.callout)
            .background(.background)
        }
    }

    @ViewBuilder
    private func answer(_ content: DiffPanel.Content) -> some View {
        switch content {
        case .note(let text):
            Text(text).foregroundStyle(Ink.orange).textSelection(.enabled)
        case .waiting(let text):
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text(text).foregroundStyle(.secondary)
            }
        case .origin(let origin):
            LineOriginView(asked: origin, state: origin.file.flatMap(self.origin), pullRequest: pullRequest)
        case .symbol(let symbol):
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: symbol.name).font(.callout.monospaced().weight(.semibold))
                found(symbol)
            }
        }
    }

    @ViewBuilder
    private func found(_ symbol: DiffPanel.Symbol) -> some View {
        switch symbol.status {
        case .searching:
            ProgressView().controlSize(.small)
        case .needsFiles:
            if let filesStage {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text(filesStage).foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 8) {
                    Text("To look through every file, the app needs its own clone of the repository.")
                        .foregroundStyle(.secondary)
                    Button("Load Repository", action: loadFiles).controlSize(.small)
                }
            }
        case .failed(let why):
            Text(why).foregroundStyle(Ink.red)
        case .found(let answer) where answer.definitions.isEmpty && answer.usages.isEmpty:
            Text("Not found in any file of this commit.").foregroundStyle(.secondary)
        case .found(let answer):
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if !answer.definitions.isEmpty {
                        heading("Defined", answer.definitions.count)
                        ForEach(answer.definitions) { row($0) }
                    }
                    if !answer.usages.isEmpty {
                        heading("Used", answer.usages.count, more: answer.more)
                        ForEach(answer.usages) { row($0) }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 170)
        }
    }

    private func heading(_ title: String, _ count: Int, more: Bool = false) -> some View {
        Text(verbatim: "\(title) \u{00B7} \(count)\(more ? "+" : "")")
            .font(.caption.weight(.semibold))
            .foregroundStyle(.secondary)
            .padding(.top, 5)
    }

    private func row(_ mention: SymbolLookup.Mention) -> some View {
        Button { visit(mention) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: "\(mention.path):\(mention.line)")
                    .foregroundStyle(Ink.blue)
                    .lineLimit(1)
                    .truncationMode(.head)
                    .frame(width: 300, alignment: .leading)
                Text(verbatim: mention.text.trimmingCharacters(in: .whitespaces))
                    .font(.caption.monospaced())
                    .lineLimit(1)
                Spacer(minLength: 0)
            }
            .font(.caption)
            .padding(.vertical, 2)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .help("\(mention.path):\(mention.line)")
    }
}

/// The pull request of the commit on show, once it is found.
@MainActor
private final class FoundPullRequest: ObservableObject {
    @Published var commit: String?
    @Published var pull: LineOrigin.PullRequest?
}

/// Who last changed a line before this pull request, when, and with what.
private struct LineOriginView: View {
    let asked: DiffPanel.Origin
    let state: LineOriginsState?
    let pullRequest: (LineOrigin, FileAtCommit) async -> LineOrigin.PullRequest?
    @StateObject private var found = FoundPullRequest()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: "\(asked.asked.path):\(asked.asked.line?.number ?? asked.line)")
                .font(.caption.monospaced())
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .truncationMode(.head)
            if asked.file == nil {
                Text("This line is new here. Nobody wrote it before.")
            } else {
                switch state {
                case nil: ProgressView().controlSize(.small)
                case .loading(let stage):
                    HStack(spacing: 6) {
                        ProgressView().controlSize(.small)
                        if let stage { Text(stage.words).foregroundStyle(.secondary) }
                    }
                case .failed(let why): Text(why).foregroundStyle(Ink.red)
                case .loaded:
                    if let origin = state?.origin(of: asked.line) {
                        commit(origin)
                    } else {
                        Text("git does not say who wrote this line.").foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private func commit(_ origin: LineOrigin) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 6) {
                if let avatar = origin.avatarURL { AvatarView(url: avatar, size: 18) }
                Text(origin.author).fontWeight(.medium)
                Text(RelativeTime.string(for: origin.date))
                    .foregroundStyle(.secondary)
                    .help(RelativeTime.absolute(origin.date))
                Text(origin.headline).lineLimit(1)
                if let url = origin.url {
                    Button(origin.abbreviated) { NSWorkspace.shared.open(url) }
                        .buttonStyle(.link)
                        .help("Open this commit on GitHub")
                }
            }
            if let pull = origin.pullRequest ?? (found.commit == origin.commit ? found.pull : nil) {
                Button { NSWorkspace.shared.open(pull.url) } label: {
                    Text(verbatim: "#\(pull.number) \(pull.title)").lineLimit(1)
                }
                .buttonStyle(.link)
                .help("Open the pull request this came with")
            }
        }
        .task(id: origin.commit) {
            guard let file = asked.file else { return }
            let pull = await pullRequest(origin, file)
            guard !Task.isCancelled else { return }
            found.commit = origin.commit
            found.pull = pull
        }
    }
}

// MARK: - Opening a file by its name

@MainActor
final class QuickOpenModel: ObservableObject {
    @Published var isOpen = false
    @Published var text = "" { didSet { if text != oldValue { index = 0 } } }
    @Published var index = 0

    func open() {
        text = ""
        index = 0
        isOpen = true
    }
}

struct QuickOpenView: View {
    @ObservedObject var model: QuickOpenModel
    let paths: [String]
    let changed: Set<String>
    /// Whether only the changed files are here to be opened.
    let isPartial: Bool
    let choose: (String) -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let found = QuickOpen.matches(model.text, in: paths, first: changed)
        VStack(alignment: .leading, spacing: 0) {
            TextField("Open file by name", text: $model.text)
                .textFieldStyle(.plain)
                .font(.title3)
                .focused($focused)
                .padding(12)
                .onKeyPress(.downArrow) { move(1, of: found.count) }
                .onKeyPress(.upArrow) { move(-1, of: found.count) }
                .onKeyPress(.return) {
                    if found.indices.contains(model.index) { pick(found[model.index]) }
                    return .handled
                }
                .onExitCommand { model.isOpen = false }
            Divider()
            ScrollViewReader { reader in
                ScrollView(.vertical) {
                    LazyVStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(found.enumerated()), id: \.element) { index, path in
                            row(path, isChosen: index == model.index)
                        }
                    }
                }
                .onChange(of: model.index) {
                    if found.indices.contains(model.index) { reader.scrollTo(found[model.index]) }
                }
            }
            .frame(height: 260)
            if isPartial {
                Divider()
                Text("Only changed files. Every file is here once the repository has been loaded under \u{201C}All files\u{201D}.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .padding(8)
            }
        }
        .frame(width: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 10))
        .overlay(RoundedRectangle(cornerRadius: 10).strokeBorder(Color(nsColor: .separatorColor)))
        .shadow(radius: 14, y: 5)
        .padding(.top, 60)
        // A turn later, as the search's field does: set while the field
        // is still appearing, the focus is dropped.
        .onAppear { DispatchQueue.main.async { focused = true } }
    }

    private func row(_ path: String, isChosen: Bool) -> some View {
        let name = (path as NSString).lastPathComponent
        let folder = (path as NSString).deletingLastPathComponent
        let icon = FileIcon.of(path)
        return Button { pick(path) } label: {
            HStack(spacing: 8) {
                Image(systemName: icon.symbol).foregroundStyle(icon.color).frame(width: 16)
                Text(verbatim: name).lineLimit(1)
                Text(verbatim: folder)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.head)
                Spacer(minLength: 0)
                if changed.contains(path) {
                    Text("changed").font(.caption2).foregroundStyle(Ink.green)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 5)
            .background(isChosen ? Color.accentColor.opacity(0.22) : .clear)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .id(path)
    }

    private func move(_ step: Int, of count: Int) -> KeyPress.Result {
        model.index = max(0, min(count - 1, model.index + step))
        return .handled
    }

    private func pick(_ path: String) {
        model.isOpen = false
        choose(path)
    }
}

// MARK: - Pictures

/// A picture before and after a change, beside each other.
struct DiffImagesView: View {
    let before: DiffImageSource?
    let after: DiffImageSource?
    let state: (DiffImageSource) -> DiffImageState?
    let load: (DiffImageSource) -> Void

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            if let before { side("Before", before) }
            if let after { side("After", after) }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
    }

    private func side(_ title: String, _ source: DiffImageSource) -> some View {
        let state = state(source)
        return VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.semibold))
            switch state {
            case .loading, nil:
                ProgressView().controlSize(.small)
            case .failed(let why):
                Text(why).font(.caption).foregroundStyle(Ink.red)
            case .loaded(let data):
                if let image = Pictures.image(of: source, data: data) {
                    // Never larger than it is: a pixel drawn as four is a
                    // difference that is not in the file.
                    Image(nsImage: image)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(maxWidth: image.size.width, maxHeight: min(image.size.height, 420))
                        .background(Checkerboard())
                        .border(Color(nsColor: .separatorColor))
                    Text(verbatim: facts(image, data)).font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("This picture could not be read.").font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .task(id: source) { load(source) }
    }

    private func facts(_ image: NSImage, _ data: Data) -> String {
        let size = ByteCountFormatter.string(fromByteCount: Int64(data.count), countStyle: .file)
        // Pixels, not points: a picture made for a dense screen has a size
        // of its own that is half of what is in the file.
        guard let pixels = image.representations.max(by: { $0.pixelsWide < $1.pixelsWide }),
            pixels.pixelsWide > 0
        else { return size }
        return "\(pixels.pixelsWide) \u{00D7} \(pixels.pixelsHigh) \u{00B7} \(size)"
    }
}

/// Decoded pictures. A view's body runs often and decoding is slow.
@MainActor
private enum Pictures {
    private static let known: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 40
        return cache
    }()

    static func image(of source: DiffImageSource, data: Data) -> NSImage? {
        let key = "\(source)" as NSString
        if let image = known.object(forKey: key) { return image }
        guard let image = NSImage(data: data) else { return nil }
        known.setObject(image, forKey: key)
        return image
    }
}

/// What shows through a picture, so that what is transparent can be seen
/// to be.
private struct Checkerboard: View {
    var body: some View {
        Canvas { context, size in
            let step: CGFloat = 8
            for row in 0..<Int((size.height / step).rounded(.up)) {
                for column in 0..<Int((size.width / step).rounded(.up)) where (row + column).isMultiple(of: 2) {
                    context.fill(
                        Path(CGRect(
                            x: CGFloat(column) * step, y: CGFloat(row) * step, width: step, height: step
                        )),
                        with: .color(.gray.opacity(0.18))
                    )
                }
            }
        }
    }
}
