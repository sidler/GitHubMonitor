import AppKit
import SwiftUI

/// What the search marks, handed down to every row of the diff.
///
/// Through the environment rather than as a parameter: the rows, the
/// conversations under them and the Markdown inside those all mark the
/// same thing, and threading one value through five initialisers is how
/// one of them ends up without it.
struct DiffFindMarks: Equatable {
    let query: String
    let current: DiffHit?

    /// The matches in one line's code, and the one being shown if it is
    /// among them.
    func marks(in body: String, path: String, at spot: DiffSpot?) -> (found: [ChangedRange], current: ChangedRange?) {
        // A line in neither file -- a hunk header -- is not searched, so
        // it is not marked either: a mark the count does not include is
        // a mark nobody can step to.
        guard let spot else { return ([], nil) }
        let found = DiffSearch.ranges(of: query, in: body)
        guard let current, current.path == path, current.place == .line(spot) else {
            return (found, nil)
        }
        return (found, current.range)
    }

    /// Whether the match being shown is in this comment or remark.
    func isCurrent(_ id: String) -> Bool {
        current?.place == .comment(id)
    }
}

private struct DiffFindKey: EnvironmentKey {
    static let defaultValue: DiffFindMarks? = nil
}

extension EnvironmentValues {
    var diffFind: DiffFindMarks? {
        get { self[DiffFindKey.self] }
        set { self[DiffFindKey.self] = newValue }
    }
}

/// The colours of a match.
///
/// The system's own for the one being shown, which is the yellow every
/// Mac app finds in, with black on it in both themes. The rest are a
/// lighter wash that leaves the code its colours.
enum FindInk {
    static let match = Color.yellow.opacity(0.38)
    static let current = Color(nsColor: .findHighlightColor)
    static let currentText = Color.black
}

/// Where the search over one diff stands.
///
/// An object owned by the overlay, like its place in the scroll: typing
/// is the overlay's business, and through the app's state every key
/// would have rebuilt the window.
@MainActor
final class DiffFind: ObservableObject {
    @Published private(set) var isOpen = false
    @Published var text = ""
    @Published private(set) var hits: [DiffHit] = []
    @Published private(set) var counts: [String: Int] = [:]
    @Published private(set) var index: Int?
    /// Whether there were more matches than were taken.
    @Published private(set) var more = false
    /// Files folded away as viewed that a jump has opened. Only while the
    /// bar is up: the tick still says done, the search only looked in.
    @Published private(set) var revealed: Set<String> = []
    /// Moved by Command-F, so the field takes the cursor again even when
    /// the bar is already up.
    @Published private(set) var focusRequest = 0
    /// Moved whenever the match being shown should be scrolled to.
    @Published private(set) var jumpRequest = 0
    /// The scroll on its way to the last match, if it has not arrived.
    var scrolling: Task<Void, Never>?

    /// What is being looked for, while the bar is up and something is in it.
    var query: String? { isOpen ? TextFilter.query(text) : nil }

    var current: DiffHit? { index.map { hits[$0] } }

    var marks: DiffFindMarks? { query.map { DiffFindMarks(query: $0, current: current) } }

    /// Opens the bar; words selected when Command-F was pressed become
    /// the search, as in every Mac editor. Only a selection within one
    /// line: a search never matches across lines.
    func open(seed: String? = nil) {
        if let seed, !seed.contains(where: \.isNewline), TextFilter.query(seed) != nil {
            text = seed
        }
        isOpen = true
        focusRequest += 1
    }

    /// The text selected in the key window, if any.
    ///
    /// By copying it: selectable text in SwiftUI is no `NSTextView` to
    /// read and offers its selection to nothing but Copy. What was on the
    /// clipboard is put back straight after.
    /// shortcut: a clipboard manager sees the selection pass through, upgrade if one complains.
    static func selection() -> String? {
        let board = NSPasteboard.general
        let before = board.changeCount
        let saved = (board.pasteboardItems ?? []).map { item in
            let copy = NSPasteboardItem()
            for type in item.types {
                if let data = item.data(forType: type) { copy.setData(data, forType: type) }
            }
            return copy
        }
        guard NSApp.sendAction(#selector(NSText.copy(_:)), to: nil, from: nil),
              board.changeCount != before
        else { return nil }
        let selected = board.string(forType: .string)
        board.clearContents()
        board.writeObjects(saved)
        return selected
    }

    /// Takes the marks away and folds back what was opened. The words
    /// stay, so the next Command-F offers them again.
    func close() {
        isOpen = false
        hits = []
        counts = [:]
        index = nil
        more = false
        revealed = []
    }

    /// Searches again. `fresh` for a new query, which starts at the first
    /// match and goes there; otherwise -- a remark added, a conversation
    /// answered -- the place is kept as near as it can be.
    func search(_ files: [DiffSearchFile], fresh: Bool) {
        show(query != nil ? DiffSearch.hits(of: text, in: files) : [], fresh: fresh)
    }

    /// Takes matches found elsewhere -- in the whole checkout -- as the
    /// search's own.
    func show(_ found: [DiffHit], more: Bool = false, fresh: Bool) {
        guard query != nil else {
            hits = []
            counts = [:]
            index = nil
            self.more = false
            return
        }
        let before = current
        hits = found
        self.more = more
        counts = Dictionary(hits.map { ($0.path, 1) }, uniquingKeysWith: +)
        if hits.isEmpty {
            index = nil
        } else if fresh {
            index = 0
            jumpRequest += 1
        } else {
            index = before.flatMap { hits.firstIndex(of: $0) } ?? min(index ?? 0, hits.count - 1)
        }
    }

    /// The next match, or the one before; round the end to the other.
    func step(_ by: Int) {
        guard !hits.isEmpty else { return }
        let from = index ?? (by > 0 ? -1 : 0)
        index = ((from + by) % hits.count + hits.count) % hits.count
        jumpRequest += 1
    }

    func reveal(_ path: String) {
        revealed.insert(path)
    }
}

/// The bar the search is typed into, over the diff.
struct DiffFindBar: View {
    @ObservedObject var find: DiffFind
    var prompt = "Find in diff and comments"
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .foregroundStyle(.secondary)
            TextField(prompt, text: $find.text)
                .textFieldStyle(.plain)
                .focused($focused)
                // Return goes on, Shift-Return back: the keys every find
                // field on the Mac answers to.
                .onKeyPress(.return, phases: .down) { press in
                    find.step(press.modifiers.contains(.shift) ? -1 : 1)
                    return .handled
                }
                .onExitCommand { find.close() }

            if find.query != nil {
                Text(verbatim: tally)
                    .foregroundStyle(find.hits.isEmpty ? Ink.red : Ink.secondary)
                    .monospacedDigit()
                    .lineLimit(1)
                    .fixedSize()
            }

            Button { find.step(-1) } label: { Image(systemName: "chevron.up") }
                .help("Previous match (\u{21E7}\u{2318}G)")
                .accessibilityLabel("Previous match")
                .disabled(find.hits.isEmpty)
            Button { find.step(1) } label: { Image(systemName: "chevron.down") }
                .help("Next match (\u{2318}G)")
                .accessibilityLabel("Next match")
                .disabled(find.hits.isEmpty)
            Button { find.close() } label: { Image(systemName: "xmark.circle.fill") }
                .foregroundStyle(.secondary)
                .help("Close the search (Esc)")
                .accessibilityLabel("Close the search")
        }
        .buttonStyle(.accessoryBar)
        .font(.callout)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .onChange(of: find.focusRequest, initial: true) {
            // The words already there are selected, so typing replaces
            // them -- which is what Command-F does in every find field.
            // A field that already had the cursor keeps its caret where
            // it was unless told. Focus waits a turn too: set while the
            // bar is still appearing, it is dropped and the caret never
            // arrives.
            DispatchQueue.main.async {
                focused = true
                NSApp.sendAction(#selector(NSText.selectAll(_:)), to: nil, from: nil)
            }
        }
    }

    private var tally: String {
        guard let index = find.index else { return "No matches" }
        return "\(index + 1) of \(find.hits.count)\(find.more ? "+ \u{2014} narrow the search" : "")"
    }
}
