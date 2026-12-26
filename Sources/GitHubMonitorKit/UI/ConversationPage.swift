import AppKit
import SwiftUI

/// What was said about the pull request rather than about a line of it,
/// and somewhere to say more.
///
/// A diff answers the question "what changed"; this answers "what did
/// anybody make of it". Both used to be true only in a browser: the
/// conversation tab was counted in the pane and shown nowhere, and the
/// sentence somebody wrote when they sent a review -- which hangs on no
/// line, so no file could carry it -- was read nowhere at all.
struct ConversationContent: Equatable {
    /// The conversation tab, oldest last, as the detail read them.
    var comments: [IssueComment] = []
    /// What reviewers wrote when they sent their reviews.
    var summaries: [ReviewSummary] = []
    /// How many of the conversation are on GitHub and not here.
    var olderComments: Int = 0
    /// Every remark hung on a line of the diff, under the name this diff
    /// knows the file by.
    ///
    /// Listed here as well as drawn in the file: a review of forty files
    /// hides its four conversations in four places, and the only way to
    /// find them was to open each file and look. This page is where they
    /// can all be counted, read in one pass, and stepped into.
    var threads: [ReviewThread] = []

    var isEmpty: Bool { comments.isEmpty && summaries.isEmpty && threads.isEmpty }
    /// What the tree puts beside the entry: everything this page lists.
    var count: Int { comments.count + summaries.count + threads.count }
}

/// How the page writes the two things it can write.
///
/// Both are held with the review rather than sent as they are typed, the
/// same as every other box in a diff: one press sends what somebody
/// wrote while reading.
struct WholeReviewWriting {
    /// What the review says about the whole pull request.
    let setBody: (String) -> Void
    /// A remark for the conversation tab, which is not a review.
    let setNote: (String) -> Void
    /// One of the notes a full review proposed, changed or thrown away.
    var changeNote: (UUID, String) -> Void = { _, _ in }
    var removeNote: (UUID) -> Void = { _ in }
    /// What becomes of a remark whose lines a push took away.
    var removeRemark: (UUID) -> Void = { _ in }
    var makeNote: (UUID) -> Void = { _ in }
    /// Throws away everything written and not sent.
    var discard: () -> Void = {}
}

/// The page behind the last entry in the file tree.
struct ConversationPage: View {
    let content: ConversationContent
    /// Sends the diff to a file. Nil where there is nowhere to send it.
    var jump: ((String) -> Void)?
    /// What has been written and not sent, so the boxes open holding it.
    let draft: ReviewDraft?
    /// Nil where the diff is a reader: a pull request that has left the
    /// lists can be read and not written to.
    let writing: WholeReviewWriting?
    /// Who can be named with an `@` in the two boxes below. The same
    /// names the diff's own boxes offer.
    var mentioning: Mentioning?

    @StateObject private var discarding = ViewFlag()

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            said
            if !content.threads.isEmpty { onTheDiff }
            if let draft, !draft.isEmpty { yetToSend(draft) }
            if let writing { boxes(writing) }
        }
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - What was said

    @ViewBuilder
    private var said: some View {
        if content.isEmpty {
            Text("Nothing has been said about this pull request as a whole.")
                .font(.callout)
                .foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 14) {
                // The verdicts first and the conversation after: a review
                // summary is about the diff that was just read, which is
                // what somebody arriving at the end of it is holding.
                //
                // Headed, both of them. Without the headings this page
                // was two runs of remarks that looked alike and reached
                // GitHub by different routes, and the boxes below had no
                // way to say which of the two they were feeding.
                if !content.summaries.isEmpty {
                    Text("Said with a review")
                        .font(.subheadline.weight(.semibold))
                }
                ForEach(content.summaries) { summary in
                    entry(
                        author: summary.author,
                        avatar: summary.avatarURL,
                        when: summary.submittedAt,
                        body: summary.body
                    ) {
                        Label(summary.state.label, systemImage: summary.state.symbolName)
                            .labelStyle(.titleAndIcon)
                            .font(.caption)
                            .foregroundStyle(tint(summary.state))
                    }
                }

                if !content.summaries.isEmpty, !content.comments.isEmpty {
                    Divider()
                }

                if !content.comments.isEmpty {
                    HStack(spacing: 6) {
                        Text("Said on its own")
                            .font(.subheadline.weight(.semibold))
                        if content.olderComments > 0 {
                            // Say what is missing rather than passing the
                            // tail off as the whole thread.
                            Text("\(content.olderComments) older on GitHub")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                ForEach(content.comments) { comment in
                    entry(
                        author: comment.author,
                        avatar: comment.avatarURL,
                        when: comment.createdAt,
                        body: comment.body, comment: comment
                    ) { EmptyView() }
                }
            }
        }
    }

    // MARK: - What was said on the diff

    /// Every conversation hung on a line, in the order the files run,
    /// with a way into each.
    ///
    /// Open ones first within a file. A settled conversation is a
    /// question that has been answered; an open one is the reason this
    /// list is being read.
    private var onTheDiff: some View {
        VStack(alignment: .leading, spacing: 10) {
            Divider()

            HStack(spacing: 6) {
                Text("Said on the diff")
                    .font(.subheadline.weight(.semibold))
                Text(content.threads.count == 1
                    ? "1 conversation" : "\(content.threads.count) conversations")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            ForEach(ConversationIndex.files(of: content.threads), id: \.path) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.path)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    ForEach(group.threads) { thread in
                        threadRow(thread)
                    }
                }
            }
        }
    }

    // MARK: - What is written and not sent

    /// The review being written, listed where everything else about this
    /// pull request is listed.
    ///
    /// A review of forty files hides its remarks in forty places, and
    /// before this the only way to see what you had written was to walk
    /// the diff again -- which is the same reason the conversations are
    /// listed here. Read-only: a remark is edited where it was written,
    /// beside the line it is about.
    private func yetToSend(_ draft: ReviewDraft) -> some View {
        let comments = draft.comments.filter { !$0.isAdrift }
        return VStack(alignment: .leading, spacing: 10) {
            Divider()

            HStack(spacing: 6) {
                Image(systemName: "pencil.line")
                    .font(.caption)
                    .foregroundStyle(Ink.purple)
                Text("Not sent yet")
                    .font(.subheadline.weight(.semibold))
                Text(Self.counted(remarks: draft.comments.count, notes: draft.notes.count))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                Spacer(minLength: 8)
                if writing != nil {
                    Button("Discard All\u{2026}") { discarding.isOn = true }
                        .controlSize(.small)
                        .help("Throw away everything written here and not sent")
                }
            }
            .alert("Discard this review?", isPresented: $discarding.isOn) {
                Button("Discard", role: .destructive) { writing?.discard() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Every remark, note and text you have written for this pull request and not sent is deleted. This cannot be undone.")
            }

            // Before anything else: nothing here can be sent until these
            // are dealt with.
            if !draft.adrift.isEmpty { adrift(draft.adrift) }

            // The notes first: they are what this page is for, and the
            // only place they can be read or changed. The remarks are
            // listed below as an index of what waits in the diff.
            if !draft.notes.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text("For the conversation")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    ForEach(draft.notes) { note in
                        DraftNoteRow(note: note, writing: writing)
                    }
                }
            }

            ForEach(ConversationIndex.files(of: comments), id: \.path) { group in
                VStack(alignment: .leading, spacing: 4) {
                    Text(group.path)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.head)
                    ForEach(group.drafts) { comment in
                        draftRow(comment)
                    }
                }
            }
        }
    }

    /// Remarks whose lines are not in the newest diff.
    ///
    /// Their words are not lost, but there is no line they could honestly
    /// be sent on, so the reader says which way they go.
    private func adrift(_ comments: [DraftComment]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(
                "A push changed or removed the lines these were about",
                systemImage: "exclamationmark.triangle.fill"
            )
            .font(.caption.weight(.medium))
            .foregroundStyle(Ink.orange)

            ForEach(comments) { comment in
                VStack(alignment: .leading, spacing: 5) {
                    Text("\(comment.path), was \(comment.isBlock ? "lines \(comment.lines.lowerBound)\u{2013}\(comment.line)" : "line \(comment.line)")")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    if let code = comment.code {
                        Text(code.lines.prefix(6).joined(separator: "\n"))
                            .font(.caption.monospaced())
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                    }
                    MarkdownText(source: comment.body, overflowNote: "")
                        .font(.callout)
                    if let writing {
                        HStack(spacing: 6) {
                            Button("Make It a Conversation Note") { writing.makeNote(comment.id) }
                                .help("Send it as a comment beside the review, saying where it was")
                            Button("Delete") { writing.removeRemark(comment.id) }
                            Button("Open File") { jump?(comment.path) }
                                .disabled(jump == nil)
                        }
                        .font(.caption)
                        .controlSize(.small)
                    }
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Ink.orange.opacity(0.08), in: RoundedRectangle(cornerRadius: 5))
            }
        }
    }

    static func counted(remarks: Int, notes: Int) -> String {
        let parts = [
            remarks == 0 ? nil : remarks == 1 ? "1 remark" : "\(remarks) remarks",
            notes == 0 ? nil : notes == 1 ? "1 note" : "\(notes) notes",
        ].compactMap { $0 }
        return parts.joined(separator: ", ")
    }

    private func draftRow(_ comment: DraftComment) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(comment.startLine.map { "Lines \($0)\u{2013}\(comment.line)" }
                ?? "Line \(comment.line)")
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
                .frame(width: 76, alignment: .leading)

            VStack(alignment: .leading, spacing: 3) {
                if comment.isSuggested {
                    // The one thing about a remark that must not be
                    // guessed from its words: who wrote them.
                    Label("Suggested \u{2014} not read yet", systemImage: "sparkles")
                        .font(.caption)
                        .foregroundStyle(Ink.purple)
                }
                MarkdownText(source: comment.body, overflowNote: "")
                    .font(.callout)
            }

            Spacer(minLength: 8)

            Button { jump?(comment.path) } label: {
                Image(systemName: "chevron.right.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .disabled(jump == nil)
            .help("Go to this remark in \(comment.path)")
            .accessibilityLabel("Go to \(comment.path), line \(comment.line)")
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 5))
    }

    private func threadRow(_ thread: ReviewThread) -> some View {
        IndexedThread(thread: thread, jump: jump)
    }

    private func entry<Badge: View>(
        author: String,
        avatar: URL?,
        when: Date?,
        body: String,
        comment: IssueComment? = nil,
        @ViewBuilder badge: () -> Badge
    ) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                AvatarView(url: avatar, size: 18)
                Text(author).font(.caption.weight(.medium))
                if let when {
                    Text(RelativeTime.string(for: when))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .help(RelativeTime.absolute(when))
                }
                badge()
            }
            if let comment {
                CommentBody(comment: comment).font(.callout)
            } else {
                MarkdownText(source: body).font(.callout)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func tint(_ state: ReviewState) -> Color {
        switch state {
        case .approved: Ink.green
        case .changesRequested: Ink.red
        case .commented, .dismissed: Ink.gray
        case .pending: Ink.gray
        }
    }

    // MARK: - What can still be said

    /// Two boxes, because GitHub keeps two things apart and so should
    /// this: a review's own summary goes out as part of the review and
    /// notifies as one, and a conversation remark is said to everybody
    /// reading the pull request whatever the verdict turns out to be.
    private func boxes(_ writing: WholeReviewWriting) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Divider()

            WholeReviewBox(
                title: "Say it with this review",
                prompt: "Goes out attached to your verdict. On GitHub it appears in the "
                    + "conversation under Approved or Changes requested, and notifies as "
                    + "a review.",
                text: draft?.body ?? "",
                write: writing.setBody,
                mentioning: mentioning
            )
            // The list of names floats out of the box it belongs to, and
            // a stack draws its children in the order they are written
            // -- so the box below this one, and the line below that,
            // were painted over the names. Counted down, so each box
            // covers whatever comes after it.
            .zIndex(2)

            WholeReviewBox(
                title: "Say it on its own",
                prompt: "Goes out beside the review, not inside it. On GitHub it appears "
                    + "in the conversation as a plain comment, with no verdict on it.",
                text: draft?.conversation ?? "",
                write: writing.setNote,
                mentioning: mentioning
            )
            .zIndex(1)

            Text("Both are kept here until you press Comment, Request changes or Approve.")
                .font(.caption2)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
        }
    }
}

/// One of the two boxes, with the formatting bar the rest of the diff's
/// boxes carry.
///
/// Its own text rather than the draft's directly: the draft is rewritten
/// on every keystroke and handed back through the window, and binding
/// straight to it put the caret back to the start of the line.
private struct WholeReviewBox: View {
    let title: String
    let prompt: String
    let text: String
    let write: (String) -> Void
    let mentioning: Mentioning?

    @StateObject private var typed = TypedText()
    @StateObject private var caret = CaretState()
    @StateObject private var previewing = ViewFlag()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(title).font(.subheadline.weight(.semibold))
            Text(prompt)
                .font(.caption)
                .foregroundStyle(.secondary)

            // Above the box, as in the diff's own editor: the word comes
            // first in the remark and first in the writing of one.
            ConventionalCommentBar(text: $typed.text, caret: caret)

            MarkdownBar(
                text: $typed.text,
                caret: caret,
                previewing: Binding(
                    get: { previewing.isOn },
                    set: { previewing.isOn = $0 }
                )
            )

            if previewing.isOn {
                ScrollView {
                    MarkdownText(
                        source: typed.text.trimmingCharacters(in: .whitespacesAndNewlines)
                            .isEmpty ? "*Nothing written yet.*" : typed.text,
                        overflowNote: ""
                    )
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 4)
                    .padding(.horizontal, 5)
                }
                .frame(minHeight: 60)
                .background(paper)
                .overlay(edge)
            } else {
                MentioningBox(text: $typed.text, caret: caret, mentioning: mentioning)
            }
        }
        // Filled once, from what was written before this page was opened.
        // Not on every pass: the draft comes back through the window a
        // beat after each keystroke, and assigning it again would undo
        // whatever was typed in between.
        .onAppear { if typed.text.isEmpty { typed.text = text } }
        .onChange(of: typed.text) { _, written in write(written) }
        // The one thing taken from the draft afterwards: that it is gone.
        // Sent or thrown away, the words must not stay behind in the box.
        .onChange(of: text) { _, kept in if kept.isEmpty { typed.text = "" } }
    }

    private var paper: some View {
        RoundedRectangle(cornerRadius: 5)
            .fill(Color(nsColor: .textBackgroundColor))
    }

    private var edge: some View {
        RoundedRectangle(cornerRadius: 5)
            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
    }
}

/// The conversations on a diff, arranged for reading in one pass.
enum ConversationIndex {
    struct Group {
        let path: String
        let threads: [ReviewThread]
    }

    /// Grouped by file, files in the order the conversations arrive --
    /// which is the order the diff puts them in -- and within a file the
    /// open ones first, then by the line they hang on.
    ///
    /// Open first because a settled conversation is a question that has
    /// been answered, and this list is read to find the ones that have
    /// not been.
    static func files(of threads: [ReviewThread]) -> [Group] {
        var order: [String] = []
        var buckets: [String: [ReviewThread]] = [:]
        for thread in threads {
            if buckets[thread.path] == nil { order.append(thread.path) }
            buckets[thread.path, default: []].append(thread)
        }
        return order.map { path in
            Group(path: path, threads: sorted(buckets[path] ?? []))
        }
    }

    /// The same, for remarks nobody has sent yet.
    ///
    /// Grouped by file in the order they were written, and within a file
    /// by the line they hang on -- which is how they are read in the
    /// diff, and the only order that lets two remarks on one file be
    /// told apart.
    static func files(of drafts: [DraftComment]) -> [(path: String, drafts: [DraftComment])] {
        var order: [String] = []
        var buckets: [String: [DraftComment]] = [:]
        for draft in drafts {
            if buckets[draft.path] == nil { order.append(draft.path) }
            buckets[draft.path, default: []].append(draft)
        }
        return order.map { path in
            (path, (buckets[path] ?? []).sorted { $0.line < $1.line })
        }
    }

    static func sorted(_ threads: [ReviewThread]) -> [ReviewThread] {
        threads.sorted { lhs, rhs in
            lhs.isResolved == rhs.isResolved
                ? (lhs.anchorLine ?? .max) < (rhs.anchorLine ?? .max)
                : !lhs.isResolved
        }
    }
}

/// One conversation in the index: folded to a line, or opened to every
/// word of it.
///
/// Opened to begin with unless it is settled, which is the rule the diff
/// itself follows -- a conversation nobody has answered is the reason
/// this page is being read, and reading it should not cost a press. The
/// preview it used to show was the first line of the first remark and no
/// more, so a question whose point was in its second sentence looked
/// like a question about nothing.
private struct IndexedThread: View {
    let thread: ReviewThread
    let jump: ((String) -> Void)?

    @StateObject private var fold: ThreadFold

    init(thread: ReviewThread, jump: ((String) -> Void)?) {
        self.thread = thread
        self.jump = jump
        _fold = StateObject(wrappedValue: ThreadFold(isResolved: thread.isResolved))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            header
            if fold.isExpanded {
                remarks
            } else if let picture = thread.previewPicture {
                // Folded, a remark whose point is a screenshot had
                // nothing to show: the one line beside it steps over
                // pictures, so the row read as a remark about nothing.
                BodyImageView(url: picture.url, alt: picture.alt, tallest: 60)
                    .padding(.leading, 78)
            }
        }
        .padding(.vertical, 5)
        .padding(.horizontal, 6)
        .background(.quaternary.opacity(0.25), in: RoundedRectangle(cornerRadius: 5))
        // The fold was set from the resolved state this row was built
        // with, and settling one elsewhere does not rebuild the row.
        // Without this the page keeps a settled conversation open while
        // saying it folds them away.
        .onChange(of: thread.isResolved) { _, resolved in
            withAnimation(.easeOut(duration: 0.15)) { fold.settled(resolved: resolved) }
        }
    }

    /// The line it hangs on and what it is about, pressable to fold.
    ///
    /// The fold is on the text and the jump is on the chevron: one of
    /// them reads the conversation where it stands and the other leaves
    /// this page for the code, and a row that did both on one press
    /// would do the wrong one half the time.
    private var header: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Button { fold.toggle() } label: {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Image(systemName: fold.isExpanded ? "chevron.down" : "chevron.right")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .frame(width: 10)
                    // Where it hangs, which is what tells two
                    // conversations on one file apart.
                    Text(thread.anchorLine.map { "Line \($0)" } ?? "No line")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 60, alignment: .leading)

                    VStack(alignment: .leading, spacing: 2) {
                        // Folded, the one line it used to show. Open, the
                        // remarks below say it better than a preview can.
                        if !fold.isExpanded {
                            Text(thread.preview)
                                .font(.callout)
                                .lineLimit(2)
                                .multilineTextAlignment(.leading)
                        }
                        HStack(spacing: 6) {
                            if let opener = thread.comments.first?.author {
                                Text(opener)
                            }
                            Text(thread.summary)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help(fold.isExpanded ? "Fold this conversation away" : "Read the whole conversation")

            if thread.isResolved {
                Image(systemName: "checkmark.circle")
                    .foregroundStyle(Ink.green)
                    .help("Resolved")
            }

            Button { jump?(thread.path) } label: {
                Image(systemName: "chevron.right.circle")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .disabled(jump == nil)
            .help("Go to this conversation in \(thread.path)")
            .accessibilityLabel("Go to \(thread.path), line "
                + (thread.anchorLine.map(String.init) ?? "unknown"))
        }
    }

    /// Every remark in it, not the first line of the first one.
    private var remarks: some View {
        VStack(alignment: .leading, spacing: 8) {
            ForEach(thread.comments) { comment in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        AvatarView(url: comment.avatarURL, size: 16)
                        Text(comment.author).font(.caption.weight(.medium))
                        Text(RelativeTime.string(for: comment.createdAt))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .help(RelativeTime.absolute(comment.createdAt))
                    }
                    CommentBody(comment: comment)
                        .font(.callout)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // Lined up under the preview the fold replaced, so the column of
        // line numbers stays a column.
        .padding(.leading, 78)
    }
}


/// A note for the conversation, read, changed or thrown away where it is.
///
/// Edited here because there is nowhere else: a remark on the diff is
/// changed beside its line, and a note has no line. Each goes out as its
/// own comment when the review is sent.
private struct DraftNoteRow: View {
    let note: DraftNote
    let writing: WholeReviewWriting?

    @StateObject private var editing = ViewFlag()
    @StateObject private var typed = TypedText()

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if note.suggested {
                Label("Suggested by a full review \u{2014} not read yet", systemImage: "sparkles")
                    .font(.caption)
                    .foregroundStyle(Ink.purple)
            }

            if editing.isOn {
                TextEditor(text: $typed.text)
                    .font(.callout)
                    .frame(minHeight: 70)
                    .padding(4)
                    .background(
                        ReviewThreadView.shape(ReviewThreadView.innerRadius)
                            .fill(Color(nsColor: .textBackgroundColor))
                    )
                    .overlay(
                        ReviewThreadView.shape(ReviewThreadView.innerRadius)
                            .strokeBorder(Color(nsColor: .separatorColor), lineWidth: 1)
                    )
                HStack(spacing: 8) {
                    Button("Save") {
                        writing?.changeNote(note.id, typed.text)
                        editing.isOn = false
                    }
                    .buttonStyle(.borderedProminent)
                    Button("Cancel") { editing.isOn = false }
                        .buttonStyle(.bordered)
                }
                .controlSize(.small)
            } else {
                MarkdownText(source: note.body, overflowNote: "")
                    .font(.callout)
                if let writing {
                    HStack(spacing: 6) {
                        Button("Edit") {
                            typed.text = note.body
                            editing.isOn = true
                        }
                        Button("Delete") { writing.removeNote(note.id) }
                    }
                    .font(.caption)
                    .controlSize(.small)
                    .buttonStyle(.accessoryBar)
                    .foregroundStyle(Ink.purple)
                }
            }
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Ink.purple.opacity(0.07),
            in: ReviewThreadView.shape(ReviewThreadView.innerRadius)
        )
    }
}
