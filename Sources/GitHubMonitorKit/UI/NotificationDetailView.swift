import SwiftUI

/// The detail pane for a notification: the message behind the headline.
///
/// The window shows this instead of expanding the row in place. An expanded
/// row pushed everything below it down the list, so reading one message cost
/// the reader their place in the others; the pane leaves the list still.
struct NotificationDetailView: View {
    let item: NotificationItem
    let preview: PreviewState?
    /// The conversation behind it: the description and the end of the
    /// comments, which is where a mention actually lives.
    let thread: IssueDetailState?
    /// Who to look for in those comments.
    let viewer: String?
    let reload: () -> Void
    let markRead: () -> Void
    let markDone: () -> Void
    let unsubscribe: () -> Void
    let close: () -> Void
    /// What the box for an answer needs. Nil leaves the pane a reader.
    var writing: ConversationWriting?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: PaneLayout.betweenSections) {
                    conversation
                    facts
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(14)
            }

            if let work = writing?.state.itemWork[item.id] {
                WorkNote(work: work).padding(.horizontal, 14).padding(.bottom, 6)
            }
            footer
        }
        .environment(\.conversationWriting, writing)
    }

    // MARK: - Chrome

    private var header: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top) {
                Text(item.title)
                    .font(.headline)
                    .lineLimit(4)
                    .textSelection(.enabled)
                Spacer(minLength: 6)
                Button(action: close) {
                    Image(systemName: "xmark")
                }
                .buttonStyle(.accessoryBar)
                .help("Close details")
            }

            HStack(spacing: 6) {
                // The sender is only known once the comment has been read,
                // so the line is written to read sensibly without them.
                if let author = preview?.preview?.author {
                    AvatarView(url: author.avatarURL, size: 18)
                    Text("by \(author.login)")
                } else {
                    Image(systemName: item.symbolName)
                        .help(item.subjectType)
                }
                Text(item.repository)
                Text(RelativeTime.string(for: item.updatedAt))
                    .help(RelativeTime.absolute(item.updatedAt))
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(14)
    }

    private var footer: some View {
        BottomBar {
            HStack {
                if let writing, item.pullRequest != nil {
                    Button {
                        writing.controller.openReview(for: item)
                    } label: {
                        Label("Review", systemImage: "plus.forwardslash.minus")
                    }
                    .disabled(writing.state.itemWork[item.id]?.isWorking == true)
                    .help("Read the changes and review them here")
                }
                if let url = NotificationLink.browserURL(for: item) {
                    Button {
                        NSWorkspace.shared.open(url)
                    } label: {
                        Label("Open on GitHub", systemImage: "arrow.up.forward.square")
                    }
                }

                Spacer()

                Button(action: reload) {
                    Image(systemName: "arrow.clockwise")
                }
                .help("Reload the conversation")

                Button(action: unsubscribe) {
                    Label("Unsubscribe", systemImage: "bell.slash")
                        .labelStyle(.iconOnly)
                }
                .help("No more news about this until you are named or write in it, and gone from the inbox. A repository you watch still sends its news.")

                Button(action: markDone) {
                    Label("Done", systemImage: "checkmark")
                }
                .help("Files it away here and in GitHub's inbox, until something new happens")

                Button(action: markRead) {
                    Label("Mark as read", systemImage: "envelope.open")
                }
                // Marking read also clears it from the GitHub web inbox.
                .help("Marks the thread read on GitHub, not just here")
            }
            .buttonStyle(.accessoryBar)
        }
    }

    // MARK: - Body

    /// The description and then the comments, oldest of those kept first, so
    /// the thread reads downwards the way it does on GitHub.
    @ViewBuilder
    private var conversation: some View {
        switch thread {
        case .loaded(let thread):
            // First, and before the description: a mention is the one
            // thing in the pane that is addressed to the reader, and it
            // used to sit among twenty comments under a description that
            // is often a template. What somebody has to answer should not
            // have to be hunted for.
            //
            // Shown here and again in its place below, which is deliberate
            // duplication: the top is the remark to answer, the thread is
            // the conversation it sits in, and a thread with a hole where
            // the mention was reads worse than one that repeats it.
            let mentions = viewer.map { who in
                thread.comments.filter { $0.mentions(who) }
            } ?? []
            if !mentions.isEmpty {
                section(
                    mentions.count == 1 ? "Mentions you" : "\(mentions.count) mentions of you"
                ) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(mentions) { comment($0) }
                    }
                }
            }

            if !thread.body.isEmpty {
                section("Description") {
                    MarkdownText(source: thread.body)
                }
            }

            if thread.comments.isEmpty {
                Text("No comments on this one yet.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                section(
                    thread.totalComments == 1 ? "1 comment" : "\(thread.totalComments) comments",
                    trailing: thread.olderComments > 0
                        ? "\(thread.olderComments) older on GitHub"
                        : nil
                ) {
                    VStack(alignment: .leading, spacing: 14) {
                        ForEach(thread.comments) { comment in
                            self.comment(comment)
                        }
                    }
                }
            }

            // Under the conversation it answers. A discussion or a commit
            // has no node this can be written on, and then there is no box.
            if let writing, let subject = thread.subjectID {
                ReplyBox(writing: writing, subjectID: subject).id(subject)
            }

        case .loading, nil:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading the conversation…").foregroundStyle(.secondary)
            }
            .font(.callout)

        case .failed(let error):
            // The single message the notification points at is still worth
            // showing when the conversation cannot be read -- a commit
            // comment has no conversation at all.
            message
            Label(error, systemImage: "exclamationmark.triangle")
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    @ViewBuilder
    private func comment(_ comment: IssueComment) -> some View {
        let isMention = viewer.map(comment.mentions) ?? false

        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                AvatarView(url: comment.avatarURL, size: 18)
                Text(comment.author).font(.caption.weight(.medium))
                Text(RelativeTime.string(for: comment.createdAt))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .help(RelativeTime.absolute(comment.createdAt))

                if isMention {
                    // The reason this thread is in the list at all: without
                    // it the mention is one comment among twenty.
                    Text("mentions you")
                        .font(.caption2.weight(.semibold))
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Ink.wash(.blue, 0.15), in: Capsule())
                        .foregroundStyle(Ink.blue)
                }
            }
            CommentBody(comment: comment)
        }
        .padding(.leading, isMention ? 8 : 0)
        .overlay(alignment: .leading) {
            if isMention {
                Capsule()
                    .fill(Color.accentColor)
                    .frame(width: 3)
            }
        }
    }

    @ViewBuilder
    private func section(
        _ title: String,
        trailing: String? = nil,
        @ViewBuilder content: () -> some View
    ) -> some View {
        VStack(alignment: .leading, spacing: PaneLayout.headingGap) {
            HStack {
                Text(title)
                    .font(.subheadline.weight(.semibold))
                Spacer()
                if let trailing {
                    Text(trailing)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            content()
        }
    }

    /// The single message the notification points at.
    ///
    /// The fallback: shown when the conversation cannot be read, which is
    /// the case for the subjects that have none -- a commit, a release.
    @ViewBuilder
    private var message: some View {
        switch preview {
        case .loading, nil:
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("Loading message…").foregroundStyle(.secondary)
            }
            .font(.callout)
        case .loaded(let preview):
            if let body = preview.body {
                MarkdownText(source: body)
            } else {
                Text("This notification has no message body.")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
        case .failed(let message):
            Label(message, systemImage: "exclamationmark.triangle")
                .font(.callout)
                .foregroundStyle(Ink.orange)
        }
    }

    /// Why this thread is in the list at all, which is the question a
    /// notification raises and its title rarely answers.
    private var facts: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Why you got this")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Label(item.reason.label, systemImage: "bell")
                .font(.callout)
            Label(item.subjectType, systemImage: item.symbolName)
                .font(.callout)
                .foregroundStyle(.secondary)
        }
    }
}
