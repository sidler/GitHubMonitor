import AppKit
import SwiftUI

/// A patch in two columns: the old file on the left, the new on the right.
///
/// Nothing here scrolls sideways. A line too long for its column wraps,
/// which is what finally made this layout simple: there are no scroll
/// views inside a file, nothing to keep in step, and the two sides of a
/// row share one height because they are one row.
///
/// Before that the file was cut into a piece per hunk and a piece per
/// comment, each piece a pair of scroll views kept level by passing
/// positions around -- and a review of forty files became hundreds of
/// scroll views sending one another messages.
///
/// The divider sits at the middle, always, so every file opens looking
/// the same.
struct SideBySidePatch: View {
    let patch: String
    let language: CodeLanguage?
    /// The width the two columns share.
    let available: CGFloat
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

    /// The remarks being written. Handed in rather than owned: they
    /// belong to the review, not to whichever file is on screen.
    @ObservedObject var boxes: DraftBoxes
    @Environment(\.diffFind) private var find
    @Environment(\.diffTools) private var tools
    @StateObject private var hovered = HoveredRow()
    /// Where a block of lines starts, the same as the one-column diff.
    @StateObject private var anchor = DraftAnchor()
    @StateObject private var expansion = Expansion()

    var body: some View {
        let width = columnWidth
        // Lazy, for the same reason the single column is: a long file
        // built every row on every pass, and most of them were nowhere
        // near the screen.
        let rows = rows
        let blame = tools?.blame(path, false)
        LazyVStack(alignment: .leading, spacing: 0) {
            ForEach(rows) { row in
                switch row.kind {
                case .gap(let gap):
                expanded(gap, width: width)
            case .threads(let here):
                    // Prose belongs to the row, not to a column: it is as
                    // wide as the pair of them.
                    conversations(here)
                        .frame(width: width * 2 + Self.dividerWidth, alignment: .leading)
                        .zIndex(here.contains { boxes.isReplying(to: $0.id) } ? 1 : 0)
                default:
                    if let tools, case .pair(let left, let right) = row.kind {
                        captions(tools, left: left, right: right, width: width)
                    }
                    // Both sides in one row, so a line that wraps on one
                    // side takes the other down with it and the two columns
                    // cannot drift apart.
                    HStack(alignment: .top, spacing: 0) {
                        cell(row, side: .old, width: width)
                        Divider().frame(width: Self.dividerWidth)
                        cell(row, side: .new, width: width)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    // What the search scrolls to, named the way the one
                    // column names its rows -- by the right-hand line
                    // where there is one. See `DiffSearch.row(showing:)`.
                    .id(row.line.map { DiffSearch.target(path, $0) } ?? "\(path)\u{1}#\(row.id)")
                    // The rule a conversation carries, continued up over
                    // the line it is about -- at the row's left edge,
                    // which is where the conversation's own starts, so
                    // the two read as one block. On the row rather than
                    // on a column: a thread hangs off the row here, the
                    // same as the conversation below it spans both.
                    .overlay(alignment: .leading) {
                        if !row.carrying.isEmpty {
                            // A capsule at the card's own inset, so the
                            // mark and the outline below it stand on one
                            // vertical line.
                            Capsule()
                                .fill(ReviewThread.tint(of: row.carrying))
                                .frame(width: 3)
                                .padding(.vertical, 1)
                                .padding(.leading, ReviewThreadView.inset)
                        }
                    }

                    .blamed(
                        blame, Self.blamedLine(row),
                        above: rows.indices.contains(row.id - 1) ? Self.blamedLine(rows[row.id - 1]) : nil
                    )

                    if case .pair(_, let right) = row.kind,
                        let said = tools?.annotations(in: path, at: right?.number), !said.isEmpty
                    {
                        // Under the new file, which is the one the checks read.
                        AnnotationRows(annotations: said)
                            .frame(width: width, alignment: .leading)
                            .padding(.leading, width + Self.dividerWidth)
                    }

                    if let writing {
                        drafting(row, writing: writing)
                            .frame(width: width * 2 + Self.dividerWidth, alignment: .leading)
                            .zIndex(isDrafting(row) ? 1 : 0)
                    }
                }
            }
        }
        // What was pressed before the file was here, carried out now that
        // it is. Without this the first press only fetched, and a second
        // was needed to open what had already arrived.
        .onChange(of: content) {
            guard content?.lines != nil else { return }
            expansion.applyPending(gaps)
        }
        .onReceive(NotificationCenter.default.publisher(for: .diffOpenDraft)) { _ in
            guard writing != nil else { return }
            for place in rows.lazy.compactMap({ self.place(of: $0) }).prefix(2) {
                let box = boxes.open(path: path, line: place.line, side: place.side)
                if box.text.isEmpty {
                    box.text = "Why does the module id lose its quotes here?"
                }
            }
        }
    }

    /// The conversations hanging off one row, and whatever this draft
    /// has to say about it.
    ///
    /// The same shape as the one column has. Reviewing from two columns
    /// was a reader's seat for a while, which it should not have been:
    /// which layout suits a patch is a judgement about the patch, not
    /// about whether you intend to say anything.
    private func conversations(_ here: [ReviewThread]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(here) { thread in
                ReviewThreadView(
                    thread: thread,
                    writing: writing,
                    replies: draft
                        .filter { $0.replyTo == thread.id }
                        .sorted { $0.writtenAt < $1.writtenAt },
                    boxes: boxes,
                    isReplying: boxes.isReplying(to: thread.id)
                )
            }
        }
    }

    /// The line of a row whose author is named: the one taken out, where
    /// there is one. Who wrote the line that replaces it is no question.
    private static func blamedLine(_ row: Row) -> DiffSpot? {
        guard case .pair(let left, let right) = row.kind else { return nil }
        if let left, left.text.hasPrefix("-"), let number = left.number {
            return DiffSpot(side: .old, number: number)
        }
        return right?.number.map { DiffSpot(side: .new, number: $0) }
    }

    /// Where the lines of a row came from or went to, where a block of
    /// them starts here.
    @ViewBuilder
    private func captions(
        _ tools: DiffTools, left: DiffCell?, right: DiffCell?, width: CGFloat
    ) -> some View {
        let gone = movedEnd(left?.number, .old, kind: left?.text)
        let came = movedEnd(right?.number, .new, kind: right?.text)
        if gone?.opens == true || came?.opens == true {
            HStack(alignment: .top, spacing: Self.dividerWidth) {
                Group {
                    if let gone, gone.opens {
                        MovedCaption(end: gone, side: .old, path: path, visit: tools.visit)
                    } else {
                        Color.clear.frame(height: 0)
                    }
                }
                .frame(width: width, alignment: .leading)
                Group {
                    if let came, came.opens {
                        MovedCaption(end: came, side: .new, path: path, visit: tools.visit)
                    } else {
                        Color.clear.frame(height: 0)
                    }
                }
                .frame(width: width, alignment: .leading)
            }
        }
    }

    private func movedEnd(
        _ number: Int?, _ side: ReviewThread.Side, kind text: String?
    ) -> MovedLines.End? {
        guard let number, let text, text.hasPrefix(side == .old ? "-" : "+") else { return nil }
        return tools?.moved.end(of: DiffSpot(side: side, number: number), in: path)
    }

    /// What a row carries of the review being written.
    @ViewBuilder
    private func drafting(_ row: Row, writing: DraftWriting) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(remarks(on: row)) { comment in
                DraftRemarkView(comment: comment, writing: writing, boxes: boxes)
            }
            if let place = place(of: row),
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

    private func remarks(on row: Row) -> [DraftComment] {
        guard case .pair(let left, let right) = row.kind else { return [] }
        return draft.filter { comment in
            guard !comment.isReply else { return false }
            return comment.side == .new
                ? comment.line == right?.number
                : comment.line == left?.number
        }
    }

    /// Whether the box is open on this row.
    ///
    /// Worth knowing only so the row can be lifted above the ones under
    /// it. The list of names floats out of the box and over the code,
    /// which is where it belongs -- but a stack paints its children in
    /// order, and overflowing the bounds does not change the order. The
    /// rows below were therefore painted on top of the half of the list
    /// that had left the box, which is what let the diff show through it.
    private func isDrafting(_ row: Row) -> Bool {
        guard let place = place(of: row) else { return false }
        return boxes.isOpen(path: path, line: place.line, side: place.side)
    }

    /// Which line of which file a remark on this row would be about.
    private func place(of row: Row) -> (line: Int, side: ReviewThread.Side)? {
        guard case .pair(let left, let right) = row.kind else { return nil }
        if let new = right?.number { return isWritable(new, .new) ? (new, .new) : nil }
        if let old = left?.number { return isWritable(old, .old) ? (old, .old) : nil }
        return nil
    }

    /// The one-column diff's rule: in a narrowed diff, a line of the new
    /// file that the whole one carries as well.
    private func isWritable(_ number: Int, _ side: ReviewThread.Side) -> Bool {
        guard let writable else { return true }
        return side == .new && writable.contains(number)
    }

    /// The line's number, which turns into a plus under the pointer.
    ///
    /// One gutter per column, so which of them the pointer is in is part
    /// of what is remembered -- the same line can be numbered on both
    /// sides, and only the one being pointed at should offer itself.
    @ViewBuilder
    private func gutter(_ row: Row, side: ReviewThread.Side) -> some View {
        let number = number(row, side: side)
        let key = "\(row.id)-\(side.rawValue)"
        let isHere = hovered.holds(key)

        if writing != nil, let number, isWritable(number, side) {
            Button {
                // The same gesture as the one-column diff: shift extends
                // the last box into a block.
                if NSEvent.modifierFlags.contains(.shift),
                    let from = anchor.line(path: path, side: side) {
                    boxes.extend(from: from, to: number, path: path, side: side)
                } else {
                    boxes.open(path: path, line: number, side: side)
                    anchor.set(number, path: path, side: side)
                }
            } label: {
                Text(verbatim: PatchLines.pad(number, to: gutterDigits))
                    .font(font)
                    .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                    .opacity(isHere ? 0 : 1)
                    .overlay(alignment: .trailing) {
                        if isHere {
                            Image(systemName: "plus")
                                .font(.system(size: max(8, fontSize - 3), weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: fontSize + 5, height: fontSize + 5)
                                .background(Ink.blue, in: RoundedRectangle(cornerRadius: 3))
                        }
                    }
                    .padding(.leading, 12)
                    .frame(width: gutterWidth, alignment: .topLeading)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .onHover { hovered.set(key, $0) }
            .help("Write a remark about this line")
        } else {
            Text(verbatim: PatchLines.pad(number, to: gutterDigits))
                .font(font)
                .foregroundStyle(.tertiary)
                .padding(.leading, 12)
                .frame(width: gutterWidth, alignment: .topLeading)
        }
    }

    /// One side of one row: its number, its marker and its code.
    private func cell(_ row: Row, side: ReviewThread.Side, width: CGFloat) -> some View {
        let text = self.text(row, side: side)
        let kind = text.map { DiffLineKind(line: $0.whole) }
        // An unchanged line is on both sides and counted once, on the
        // right; marked on the left as well it would be two marks for
        // one match.
        let searched = side == .new || kind != .context
        let marks = text.flatMap { text in
            searched ? find?.marks(in: text.body, path: path, at: text.spot) : nil
        } ?? (found: [], current: nil)
        return HStack(alignment: .top, spacing: 0) {
            if showsLineNumbers {
                gutter(row, side: side)
            }

            if let text {
                // The marker in a column of its own, so what wraps lines up
                // under the code rather than where a `+` would be.
                Text(verbatim: text.marker)
                    .font(font)
                    .foregroundStyle(.secondary)
                    .frame(width: markerWidth, alignment: .leading)

                CodeText(
                    source: text.body,
                    language: row.isHunk ? nil : language,
                    insideComment: text.insideComment,
                    font: font,
                    emphasis: text.emphasis,
                    emphasisTint: kind?.emphasis ?? .clear,
                    found: marks.found,
                    current: marks.current
                )
                    .followed(
                        by: tools, at: text.spot.map { DiffLanding(path: path, line: $0) },
                        width: codeWidth(width), fontSize: fontSize
                    )
                    .foregroundStyle(kind?.textTint ?? Color(nsColor: .labelColor))
                    .padding(.trailing, 12)
            } else {
                Spacer(minLength: 0)
            }
        }
        .padding(.vertical, 1)
        .frame(width: width, alignment: .topLeading)
        .frame(maxHeight: .infinity, alignment: .topLeading)
        .background(
            kind?.background(
                moved: movedEnd(text?.spot?.number, side, kind: text?.whole) != nil
            ) ?? Self.absent,
            in: Rectangle()
        )
        .lineMenu(tools, at: text?.spot.map { DiffLanding(path: path, line: $0) })
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(verbatim: text?.whole ?? ""))
    }

    // MARK: - What a row holds

    private struct Piece {
        let whole: String
        let marker: String
        let body: String
        let emphasis: [ChangedRange]
        /// Whether the line above this one, on this side of the patch,
        /// left a block comment open.
        var insideComment: Bool = false
        /// Which line of the file this is, for the search. Nil for what
        /// is in neither file.
        var spot: DiffSpot?
    }

    private func text(_ row: Row, side: ReviewThread.Side) -> Piece? {
        switch row.kind {
        case .hunk(let line):
            let halves = DiffSideBySide.halves(ofHunk: line)
            let whole = side == .old ? halves.old : halves.new
            return Piece(whole: whole, marker: "", body: whole, emphasis: [])
        case .note(let line):
            // Whichever file it is about, the note is short enough to say
            // on both sides and the row needs the same height either way.
            return Piece(whole: line, marker: "", body: line, emphasis: [])
        // Neither is a line of the patch: one is a conversation, the
        // other the app offering code the patch does not carry.
        case .gap:
            return nil
        case .threads:
            return nil
        case .pair(let left, let right):
            guard let cell = side == .old ? left : right else { return nil }
            let split = DiffWords.split(cell.text, emphasis: cell.emphasis)
            return Piece(
                whole: cell.text, marker: split.marker,
                body: split.body, emphasis: split.emphasis,
                insideComment: DiffCache.shared
                    .comments(in: patch, language: language)
                    .isInsideComment(line: cell.number, side: side),
                spot: cell.number.map { DiffSpot(side: side, number: $0) }
            )
        }
    }

    /// The code of these lines, for a suggestion to start from. The
    /// cells already hold it without the diff's own marker column.
    private func sourceLines(
        _ wanted: ClosedRange<Int>, on side: ReviewThread.Side
    ) -> [Int: String] {
        var found: [Int: String] = [:]
        for row in rows {
            guard case .pair(let left, let right) = row.kind,
                let cell = side == .old ? left : right,
                let number = cell.number, wanted.contains(number)
            else { continue }
            found[number] = cell.text
        }
        return found
    }

    private func number(_ row: Row, side: ReviewThread.Side) -> Int? {
        guard case .pair(let left, let right) = row.kind else { return nil }
        return (side == .old ? left : right)?.number
    }

    // MARK: - Measuring

    /// Half of what is on offer, less half the divider.
    private var columnWidth: CGFloat {
        max((available - Self.dividerWidth) / 2, Self.narrowest)
    }

    /// As wide as the widest number in the file, so the code keeps one left
    /// edge down the column.
    private var gutterDigits: Int {
        guard showsLineNumbers else { return 0 }
        let inPatch = DiffCache.shared.rows(of: patch).reduce(0) { widest, row in
            guard case .pair(let left, let right) = row else { return widest }
            return max(widest, left?.number ?? 0, right?.number ?? 0)
        }
        // The lines filled in behind the patch reach further than the
        // patch does: a file of a thousand lines whose patch touches
        // only the top still numbers its last line in four digits, and
        // a gutter measured on the patch alone would be a digit short
        // of it.
        return max(String(max(inPatch, content?.lines?.count ?? 0)).count, 1)
    }

    private var gutterWidth: CGFloat {
        guard showsLineNumbers else { return 0 }
        return CGFloat(gutterDigits) * advance + Self.gutterPadding
    }

    /// How much of a column is left for the code itself.
    private func codeWidth(_ column: CGFloat) -> CGFloat {
        column - gutterWidth - markerWidth - 12
    }

    /// One character, plus the room either side of it.
    private var markerWidth: CGFloat { advance + 10 }

    private var font: Font { .system(size: fontSize).monospaced() }

    private var advance: CGFloat {
        NSFont.monospacedSystemFont(ofSize: fontSize, weight: .regular).maximumAdvancement.width
    }

    // MARK: - Rows

    /// Every row of the file, in order, with the conversations among them.
    private var rows: [Row] {
        let patchRows = DiffCache.shared.rows(of: patch)
        let anchors = ReviewThreadAnchors.sideBySide(rows: patchRows, threads: threads)
        // Matched to the hunk each one sits above rather than to a row
        // index: a removal and the addition answering it are two lines of
        // the patch and one row here, so the two do not count alike. What
        // a hunk header states is a line number, and a gap knows the line
        // number it ends at.
        var pending = gaps
        var result: [Row] = []

        for (index, row) in patchRows.enumerated() {
            if case .hunk(let text) = row,
                let starts = DiffLineNumbers.starts(ofHunk: text),
                let found = pending.firstIndex(where: { $0.last + 1 == starts.new }) {
                result.append(Row(id: result.count, kind: .gap(pending.remove(at: found))))
            }
            switch row {
            case .hunk(let text): result.append(Row(id: result.count, kind: .hunk(text)))
            case .note(let text): result.append(Row(id: result.count, kind: .note(text)))
            case .pair(let left, let right):
                result.append(
                    Row(
                        id: result.count, kind: .pair(left, right),
                        carrying: anchors[index] ?? []
                    )
                )
            }
            if let here = anchors[index] {
                result.append(Row(id: result.count, kind: .threads(here)))
            }
        }
        // Whatever is left is below the last hunk.
        for gap in pending { result.append(Row(id: result.count, kind: .gap(gap))) }
        return result
    }

    /// Where the patch is silent, if the file is here to say.
    private var gaps: [DiffGaps.Gap] {
        guard fetchContent != nil else { return [] }
        return DiffCache.shared.gaps(
            in: patch, fileLines: content?.lines?.count ?? 0
        )
    }

    /// The lines already opened at a gap, and a row offering what is left.
    @ViewBuilder
    private func expanded(_ gap: DiffGaps.Gap, width: CGFloat) -> some View {
        let text = content?.lines
        let shown = showsWholeFile ? [gap.first...gap.last] : expansion.shown(gap)
        // Above the lines where what is left is above them, or the row
        // sits between two lines that follow one another.
        if expansion.remainderIsAbove(gap) { expander(gap, width: width) }
        // One list named by the file's own line numbers, not a list of
        // ranges each holding a list numbered from nought. Nested, the
        // inner names repeated -- nought, one, two -- in every stretch of
        // every gap, and a lazy stack that is told two rows are the same
        // row draws one of them where the other belongs. That is how a
        // stretch of line 36 came to stand under the heading for line 1.
        ForEach(ContextLine.list(shown, from: text), id: \.number) { line in
            // The same text on both sides, because that is what an
            // unchanged line is. One blob fills two columns.
            HStack(alignment: .top, spacing: 0) {
                contextCell(line.source, number: line.number + gap.oldOffset, line: line.number, width: width)
                Divider().frame(width: Self.dividerWidth)
                contextCell(line.source, number: line.number, line: line.number, width: width)
            }
            .fixedSize(horizontal: false, vertical: true)
            .blamed(
                tools?.blame(path, false), DiffSpot(side: .new, number: line.number),
                above: shown.contains { $0.contains(line.number - 1) }
                    ? DiffSpot(side: .new, number: line.number - 1) : nil
            )
        }
        if !expansion.remainderIsAbove(gap) { expander(gap, width: width) }
    }

    @ViewBuilder
    private func expander(_ gap: DiffGaps.Gap, width: CGFloat) -> some View {
        if let left = expansion.gap(gap), !showsWholeFile {
            ExpanderRow(
                gap: left,
                content: content,
                isLoading: isFetchingContent && expansion.isAwaiting(gap),
                open: { open(gap, $0) }
            )
            .frame(width: width * 2 + Self.dividerWidth, alignment: .leading)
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

    private func contextCell(
        _ source: String, number: Int, line: Int, width: CGFloat
    ) -> some View {
        HStack(alignment: .top, spacing: 0) {
            // The patch rows' own gutter, to the point. It used to be a
            // width of its own -- a different one, trailing-aligned --
            // so the code of a filled-in line started at a different
            // place from the code of the line above it.
            if showsLineNumbers {
                Text(verbatim: PatchLines.pad(number, to: gutterDigits))
                    .font(font)
                    .foregroundStyle(.tertiary)
                    .padding(.leading, 12)
                    .frame(width: gutterWidth, alignment: .topLeading)
            }
            // The column a patch row keeps for its + or -, left empty:
            // an unchanged line has no marker, and without the column
            // its code would stand one character to the left of the
            // changed lines it sits between.
            Text(verbatim: " ")
                .font(font)
                .frame(width: markerWidth, alignment: .leading)
            CodeText(
                source: source,
                language: language,
                insideComment: false,
                font: font,
                emphasis: [],
                emphasisTint: .clear
            )
            .followed(
                by: tools,
                at: DiffLanding(path: path, line: DiffSpot(side: .new, number: line)),
                width: codeWidth(width) + 12, fontSize: fontSize
            )
            Spacer(minLength: 0)
        }
        .frame(width: width, alignment: .leading)
        .padding(.vertical, 1)
    }

    private static let absent = Color(nsColor: .quaternaryLabelColor).opacity(0.18)
    private static let dividerWidth: CGFloat = 1
    private static let gutterPadding: CGFloat = 20
    /// Below this a column holds nothing worth reading, and the measurement
    /// is being taken before the layout has a width to give.
    private static let narrowest: CGFloat = 120

    private struct Row: Identifiable {
        enum Kind {
            case hunk(String)
            case note(String)
            case pair(DiffCell?, DiffCell?)
            case threads([ReviewThread])
            /// Lines the patch leaves out, and the row offering them.
            case gap(DiffGaps.Gap)
        }

        let id: Int
        let kind: Kind
        /// The conversations hanging off this row, so the line can wear
        /// the same rule they do. Empty for every row but a pair.
        var carrying: [ReviewThread] = []

        var isHunk: Bool { if case .hunk = kind { true } else { false } }

        /// The line a pair is named by, for the search to scroll to.
        var line: DiffSpot? {
            guard case .pair(let left, let right) = kind else { return nil }
            return DiffSearch.line(left: left, right: right)
        }
    }
}
