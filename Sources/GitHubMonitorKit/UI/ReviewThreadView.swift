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

    private var edge: some View {
        Rectangle().fill(thread.tint).frame(height: 1)
    }

    var body: some View {
        // A rule down the left rather than a box around everything. What
        // the box was for -- telling a remark apart from the code above
        // it -- three points of colour do as well, and they say which
        // kind of remark it is at the same time. The padding a box needs
        // on four sides is most of what made a conversation of four
        // replies taller than the hunk it was about.
        HStack(alignment: .top, spacing: 0) {
            Rectangle()
                .fill(thread.tint)
                .frame(width: 4)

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
                                    .foregroundStyle(Color(nsColor: .secondaryLabelColor))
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
                                            : Color(nsColor: .secondaryLabelColor)
                                    )
                                    .lineLimit(1)
                                    .truncationMode(.tail)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                        .padding(.vertical, 3)
                        .padding(.horizontal, 5)
                        .background(.quaternary.opacity(0.5), in: RoundedRectangle(cornerRadius: 4))
                    }

                    // A hairline between replies, which the padding used
                    // to do on its own. Taking the padding out without
                    // putting something in its place ran one person's
                    // remark straight into the next one's.
                    ForEach(Array(thread.comments.enumerated()), id: \.element.id) { index, comment in
                        if index > 0 { Divider() }
                        ReviewCommentView(comment: comment)
                    }

                    if let writing, let boxes {
                        // What this draft has to say to it, under what
                        // has been said -- where it will appear once it
                        // is sent.
                        ForEach(replies) { reply in
                            Divider()
                            DraftRemarkView(comment: reply, writing: writing, boxes: boxes)
                        }

                        Divider()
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
            .padding(.vertical, 4)
            .padding(.horizontal, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        // The band under a conversation carries the same colour as the
        // rule beside it, rather than the flat grey it used to. Quaternary
        // at a quarter is a couple of percent of the label colour, which
        // among green and red diff bands is nothing: a settled thread read
        // as one more line of code and people scrolled past it. A tint of
        // the thread's own colour makes the row a band you cannot mistake
        // for the file, and says which kind of remark it is while doing it.
        .background(thread.tint.opacity(0.22))
        // Hairlines top and bottom, in the colour at full strength. The
        // band alone was not enough and the measurement says why: a wash
        // has no edge, and among green and red diff rows an edgeless grey
        // is the one thing the eye has no reason to stop on. Two lines
        // close a bracket around the row for two points of height, which
        // is the cheapest weight there is.
        .overlay(alignment: .top) { edge }
        .overlay(alignment: .bottom) { edge }
        .padding(.vertical, 1)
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
private struct ReviewCommentView: View {
    let comment: IssueComment

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 6) {
                AvatarView(url: comment.avatarURL, size: 16)
                Text(comment.author).font(.caption.weight(.medium))
                Text(RelativeTime.string(for: comment.createdAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 0)
            }
            // Rendered rather than printed: review comments carry code
            // fences and suggestions more often than issue bodies do, and
            // a suggested replacement shown as backticks is a suggestion
            // nobody can read.
            MarkdownText(source: comment.body, overflowNote: "")
                .font(.callout)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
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
                .foregroundStyle(.secondary)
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
    }

    private var label: String {
        let count = threads.count
        return count == 1
            ? "1 comment GitHub cannot place in this file"
            : "\(count) comments GitHub cannot place in this file"
    }
}

