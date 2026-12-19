import SwiftUI

/// One conversation from a review, drawn under the line it hangs on.
///
/// Prose, not code: it wraps, it keeps the column's width, and it does not
/// travel sideways when a long line of code is scrolled. That is why the
/// patch above it is cut into pieces around these rather than having them
/// drawn inside its horizontal scroll.
struct ReviewThreadView: View {
    let thread: ReviewThread
    /// How to answer it and settle it. Nil leaves it something to read,
    /// which is what a diff opened for a pull request that has left the
    /// lists is.
    var writing: DraftWriting?
    /// What this draft already answers it with.
    var replies: [DraftComment]
    /// Where the boxes are kept. A plain reference, used to open one;
    /// never read while drawing -- see `isReplying`.
    var boxes: DraftBoxes?
    /// Whether the box belongs to this conversation right now.
    ///
    /// Handed in rather than asked of `target`, and the difference is
    /// not cosmetic. This view does not observe the target, so SwiftUI
    /// may skip its body when none of the properties it holds has
    /// changed -- and a press that sets `replyingTo` changes none of
    /// them. It cost a round of "the Reply button is dead" to learn
    /// that; a value that differs is what makes a body run again.
    var isReplying: Bool = false
    /// Resolved threads arrive shut. Opened by hand they stay open while
    /// the diff is up, which is the same bargain the file tree makes.
    ///
    /// An object rather than `@State`: this package builds without Xcode,
    /// where the `State` macro is not available. `ThreadFold` is the same
    /// kind of thing as the `Disclosure` the detail pane's folded
    /// description uses, with the rule about resolving written into it.
    @StateObject private var fold: ThreadFold
    @Environment(\.diffFind) private var find

    init(
        thread: ReviewThread,
        writing: DraftWriting? = nil,
        replies: [DraftComment] = [],
        boxes: DraftBoxes? = nil,
        isReplying: Bool = false
    ) {
        self.thread = thread
        self.writing = writing
        self.replies = replies
        self.boxes = boxes
        self.isReplying = isReplying
        _fold = StateObject(wrappedValue: ThreadFold(isResolved: thread.isResolved))
    }

    private var isOpen: Bool { fold.isExpanded }

    /// How far the card is held off the edge of the diff, and the radius
    /// it is drawn with.
    ///
    /// The inset is shared: the mark on the code line a conversation
    /// hangs off is drawn at the same distance from the edge, so the two
    /// stand on one vertical line instead of nearly on one.
    static let inset: CGFloat = 8
    static let radius: CGFloat = 16
    /// What the card leaves between its own edge and what is in it.
    /// Concentric: the inner radius of anything drawn inside works out as
    /// the outer radius less this, which is what keeps a rounded block
    /// inside a rounded card from looking like two unrelated curves.
    static let lining: CGFloat = 10
    /// The radius anything drawn inside a card takes, so its curve is
    /// the card's own curve seen from the inside. Concentric by
    /// arithmetic rather than by a number somebody liked: six points,
    /// because sixteen less the ten the card lines itself with is six.
    static var innerRadius: CGFloat { radius - lining }

    /// The card shape, and the shape of anything sitting inside one.
    static func shape(_ radius: CGFloat) -> RoundedRectangle {
        RoundedRectangle(cornerRadius: radius, style: .continuous)
    }


    /// The line between one person's remark and the next.
    ///
    /// Inset to where the text starts, past the picture -- the whole
    /// width of the card is how a table of unrelated rows is divided,
    /// and these are turns in one conversation. The system `Divider` is
    /// no use here either way: it draws in the separator colour, a few
    /// percent of the label colour meant for a plain window background,
    /// and on the card's own tint it vanished.
    private var separator: some View {
        Rectangle()
            .fill(thread.tint.opacity(0.35))
            .frame(height: 1)
            .padding(.leading, Self.avatar + 7)
    }

    static let avatar: CGFloat = 20
    /// Where the text of a remark begins: past the picture of whoever
    /// wrote it, so a remark is a picture with a column beside it rather
    /// than a picture with a paragraph under it.
    static let column: CGFloat = avatar + 7
    /// How wide the text inside gets. Roughly ninety characters of the
    /// body font, which is about where a line stops being comfortable to
    /// come back from -- the row a conversation is drawn in is as wide as
    /// the window, and on a wide screen a paragraph ran past a thousand
    /// points.
    ///
    /// The cap is on the text and not on the card. Capping the card left
    /// it ending partway across the second column of a side-by-side
    /// diff, which reads as a card that failed to draw rather than as one
    /// that chose its width. Full width, with the prose stopping short
    /// inside it, the room left over is padding.
    static let measure: CGFloat = 760

    var body: some View {
        // A card, held off the edges and rounded, rather than a band run
        // edge to edge between two square rules.
        //
        // The rules were put there to be found while scrolling, and the
        // measurement that chose them is still the one to beat -- but a
        // closed outline does the same job with the same colour, and
        // stops a remark reading as one more row of a table. The four
        // points of padding a box costs is what the band was avoiding;
        // at the width a diff has, that was the wrong economy.
        VStack(alignment: .leading, spacing: 4) {
                if thread.isResolved || thread.isOutdated {
                    Button {
                        withAnimation(.easeOut(duration: 0.15)) { fold.toggle() }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                                .font(.caption2)
                            Image(systemName: thread.isResolved ? "checkmark.circle" : "clock.arrow.circlepath")
                            Text(thread.summary)
                                .fixedSize()
                            // What it was about, while it is shut. Open,
                            // the remark itself is two lines below and
                            // saying it twice would be the waste of
                            // space this is meant to avoid.
                            if !isOpen, !thread.preview.isEmpty {
                                Text(thread.preview)
                                    .foregroundStyle(Ink.secondary)
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                            }
                            Spacer(minLength: 0)
                        }
                        .font(.caption)
                        // This line is the app talking, not the file. In
                        // grey it sat among the grey of the comments in
                        // the code above and below it and read as one of
                        // them. `Ink.cyan` is the light blue: as light
                        // as one gets while still clearing four and a
                        // half to one on the green and the red band, and
                        // lighter and cooler than the `Ink.blue` rule
                        // that marks a conversation nobody has settled,
                        // so the two do not read as the same mark.
                        .foregroundStyle(Ink.cyan)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                }

                if isOpen {
                    // The code the remark was about, for a thread that
                    // could only be put near its place rather than on it.
                    // Without this the reader has no way to tell that the
                    // line above is not the subject.
                    let context = thread.context()
                    if !context.isEmpty {
                        VStack(alignment: .leading, spacing: 0) {
                            ForEach(Array(context.enumerated()), id: \.offset) { index, line in
                                Text(line)
                                    .font(.system(size: 11).monospaced())
                                    // The last line is the one the remark
                                    // is on -- that is how GitHub cuts a
                                    // hunk -- so it is the one to read.
                                    .foregroundStyle(
                                        index == context.count - 1
                                            ? Color(nsColor: .labelColor)
                                            : Ink.secondary
                                    )
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 5)
                        .background(
                            .quaternary.opacity(0.5),
                            in: Self.shape(Self.innerRadius)
                        )
                    }

                    // A hairline between replies, which the padding used
                    // to do on its own. Taking the padding out without
                    // putting something in its place ran one person's
                    // remark straight into the next one's.
                    ForEach(Array(thread.comments.enumerated()), id: \.element.id) { index, comment in
                        if index > 0 { separator }
                        ReviewCommentView(comment: comment)
                    }

                    if let writing, let boxes {
                        // What this draft has to say to it, under what
                        // has been said -- where it will appear once it
                        // is sent.
                        ForEach(replies) { reply in
                            separator
                            DraftRemarkView(comment: reply, writing: writing, boxes: boxes, alone: false)
                        }

                        separator
                        if isReplying, let box = boxes.box(at: DraftPlace(reply: thread)) {
                            DraftEditorView(
                                path: thread.path,
                                line: thread.anchorLine ?? 0,
                                side: thread.side,
                                thread: thread,
                                writing: writing,
                                box: box,
                                boxes: boxes
                            )
                        } else {
                            actions(writing)
                        }
                    }
                }
            }
        .frame(maxWidth: Self.measure, alignment: .leading)
        .padding(Self.lining)
        .frame(maxWidth: .infinity, alignment: .leading)
        // The band carries the same colour as the rule beside it, rather
        // than the flat grey it used to: quaternary at a quarter is a
        // couple of percent of the label colour, which among green and
        // red diff bands is nothing, and a settled thread read as one
        // more line of code.
        //
        // Two strengths, because the band has two jobs. Shut, it is a
        // single line that has to be found while the page is moving, and
        // the measurement in ThreadBandTests holds it to that. Open, it
        // is the ground under somebody's paragraphs -- and the strength
        // that makes one line findable makes four of them a wash nobody
        // can read. Open, the finding is done by the rules bracketing it
        // instead, which are at full strength and lose nothing.
        // The outline is what gets found. A wash has no edge, and among
        // green and red diff rows an edgeless tint is the one thing the
        // eye has no reason to stop on -- ThreadBandTests holds this to
        // three times the distance an added line keeps from the
        // background, shut and open alike.
        .cardGround(thread.tint, wash: isOpen ? 0.07 : 0.18)
        .padding(.horizontal, Self.inset)
        .padding(.vertical, 3)
        // No dimming for the ones that are done. It was a flat quarter
        // off everything, text included, which is the one thing the
        // contrast of this app is not allowed to be casual about -- and
        // with a grey rule and a line naming the state, it was saying a
        // third time what was already said twice.
        //
        // Settling a conversation from the Resolve button folds it here
        // and then, the way it would have been drawn had it arrived
        // settled, and unsettling it opens it again. Watched on
        // `thread.isResolved` rather than asked of the draft, because
        // this view does not observe whoever holds that state and would
        // never hear about it -- the same lesson `isReplying` carries.
        // `ThreadFold` is what decides; the chevron still overrules it
        // afterwards.
        .onChange(of: thread.isResolved) { _, resolved in
            withAnimation(.easeOut(duration: 0.15)) { fold.settled(resolved: resolved) }
        }
        // A match the search is showing is opened to, settled or not.
        .onChange(of: holdsCurrent, initial: true) { _, holds in
            if holds, !fold.isExpanded { fold.toggle() }
        }
    }

    private var holdsCurrent: Bool {
        guard let find else { return false }
        return thread.comments.contains { find.isCurrent($0.id) }
            || replies.contains { find.isCurrent($0.id.uuidString) }
    }
}

/// Whether a conversation is drawn open, and what is allowed to move it.
///
/// Two things move it, and the order matters: settling or unsettling a
/// conversation puts the fold where that state would have put it had the
/// diff been drawn afresh, and a press of the header overrules that for
/// as long as the diff is up. So resolving something you are reading
/// folds it away, and opening it again by hand keeps it open -- a later
/// redraw with the same resolved state must not shut it a second time,
/// which is why the state it last acted on is remembered rather than
/// compared against the fold.
final class ThreadFold: ObservableObject {
    @Published private(set) var isExpanded: Bool
    /// The resolved state the fold was last moved for. Without it every
    /// redraw would be indistinguishable from a fresh resolve.
    private var settledAt: Bool

    init(isResolved: Bool) {
        isExpanded = !isResolved
        settledAt = isResolved
    }

    /// Somebody pressed the header.
    func toggle() {
        isExpanded.toggle()
    }

    /// The conversation has been settled or unsettled.
    func settled(resolved: Bool) {
        guard resolved != settledAt else { return }
        settledAt = resolved
        isExpanded = !resolved
    }
}

extension ReviewThreadView {
    /// What can be done to a conversation from here: answer it, and
    /// settle it.
    ///
    /// Settling goes at once while an answer waits for the review, and
    /// that is not an inconsistency: an answer is something somebody is
    /// told, and a resolved mark is bookkeeping the same click undoes.
    @ViewBuilder
    fileprivate func actions(_ writing: DraftWriting) -> some View {
        HStack(spacing: 10) {
            Button("Reply") { boxes?.open(reply: thread) }
            Button(thread.isResolved ? "Unresolve" : "Resolve") {
                writing.setResolved(thread, !thread.isResolved)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        // The size has to be said out loud: a button in the accessory
        // bar style takes it from the control size and not from the
        // font, so `.caption` alone left two full-sized buttons under
        // every conversation -- most of a line's height each, in a place
        // where the reading is the point and the actions are an aside.
        .controlSize(.small)
        .buttonStyle(.accessoryBar)
    }
}

/// One remark, with who made it and when.
struct ReviewCommentView: View {
    let comment: IssueComment
    @Environment(\.diffFind) private var find

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // Who said it, at the size they said it in. The name used to
            // be two points under the body and the time with it, which
            // read as a caption on the remark rather than as its author
            // -- and in a thread of four it was the one thing you had to
            // squint at to follow who was answering whom.
            HStack(spacing: 7) {
                AvatarView(url: comment.avatarURL, size: ReviewThreadView.avatar)
                Text(comment.author).font(.callout.weight(.semibold))
                Text(RelativeTime.string(for: comment.createdAt))
                    .font(.callout)
                    .foregroundStyle(Ink.secondary)
                Spacer(minLength: 0)
            }
            // Rendered rather than printed: review comments carry code
            // fences and suggestions more often than issue bodies do, and
            // a suggested replacement shown as backticks is a suggestion
            // nobody can read.
            MarkdownText(source: comment.body, overflowNote: "")
                .font(.callout)
                // Under the name rather than under the picture: the
                // indent is what makes one person's turn a block.
                .padding(.leading, ReviewThreadView.column)
        }
        // Air of its own, so the hairline between two remarks separates
        // two blocks rather than touching both. Four points, not the
        // eight a box would want: a conversation still has to be shorter
        // than the hunk it is about.
        .padding(.vertical, 4)
        .frame(maxWidth: .infinity, alignment: .leading)
        .findCurrent(find?.isCurrent(comment.id) == true)
    }
}

extension View {
    /// The ground under the comment the search is showing.
    func findCurrent(_ isCurrent: Bool) -> some View {
        background {
            if isCurrent {
                RoundedRectangle(cornerRadius: ReviewThreadView.innerRadius)
                    .fill(FindInk.current.opacity(0.3))
                    .padding(-4)
            }
        }
    }
}

/// The threads a patch cannot hold, gathered at the file's header.
///
/// Only the ones GitHub gives no number for in either file now. A thread
/// whose code has since been rewritten keeps the line it was written
/// against and stands there with its own few lines of code; these are the
/// remainder, which have nothing to stand on at all. Shut to begin with:
/// the file's own diff is what somebody opened it to read.
struct OutdatedThreadsView: View {
    let threads: [ReviewThread]
    @StateObject private var disclosure = Disclosure()
    @Environment(\.diffFind) private var find

    private var isOpen: Bool { disclosure.isExpanded }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                withAnimation(.easeOut(duration: 0.15)) { disclosure.isExpanded.toggle() }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: isOpen ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                    Image(systemName: "clock.arrow.circlepath")
                    Text(label)
                    Spacer(minLength: 0)
                }
                .font(.caption)
                .foregroundStyle(Ink.secondary)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("Written against a line GitHub no longer finds, in either version")

            if isOpen {
                ForEach(threads) { thread in
                    ReviewThreadView(thread: thread)
                }
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 4)
        .onChange(of: holdsCurrent, initial: true) { _, holds in
            if holds { disclosure.isExpanded = true }
        }
    }

    private var holdsCurrent: Bool {
        guard let find else { return false }
        return threads.contains { $0.comments.contains { find.isCurrent($0.id) } }
    }

    private var label: String {
        let count = threads.count
        return count == 1
            ? "1 comment GitHub cannot place in this file"
            : "\(count) comments GitHub cannot place in this file"
    }
}


extension View {
    /// The ground a card stands on: a wash of its colour and an outline.
    ///
    /// Both behind what the card holds, the outline included. Drawn in
    /// front, as it was, the outline crossed anything that reaches past
    /// the card's edge -- the list of names an `@` opens floats down over
    /// the rows below, and the card's own border ran straight through it.
    func cardGround(_ tint: Color, wash: Double) -> some View {
        let shape = ReviewThreadView.shape(ReviewThreadView.radius)
        return background {
            shape.fill(tint.opacity(wash))
                .overlay { shape.strokeBorder(tint.opacity(0.7), lineWidth: 1) }
        }
    }
}
