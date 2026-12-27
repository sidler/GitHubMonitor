import SwiftUI

/// A notification with an optional, lazily fetched comment preview.
struct NotificationRow: View {
    /// Whether the list has this row selected, which on the accent fill
    /// is the difference between a line being read and a line being a
    /// shade of the fill it sits on.
    @Environment(\.rowIsSelected) private var isRowSelected

    let item: NotificationItem
    let preview: PreviewState?
    let isExpanded: Bool
    var compact: Bool = false
    /// Whether the message belongs in the row. False in the window, which
    /// has a detail pane to put it in.
    var inlinePreview: Bool = true
    /// Who to look for in the comment behind the row, so a mention can say
    /// it is one.
    var viewer: String?
    let toggle: () -> Void
    let markRead: () -> Void
    let markDone: () -> Void
    let unsubscribe: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            summary
            if isExpanded, inlinePreview {
                previewBody
                actions
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(Rectangle())
        // Only where the row is not part of a selectable list: a tap gesture
        // there swallows the click the list needs to change its selection.
        .modifier(TapToToggle(enabled: inlinePreview, toggle: toggle))
        .contextMenu {
            Button("Done", action: markDone)
            Button("Mark as Read", action: markRead)
            Divider()
            Button("Unsubscribe", action: unsubscribe)
        }
    }

    private var summary: some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: item.symbolName)
                .font(compact ? .body : .title3)
                // Hierarchical rather than the label colour it names: the
                // system resolves this one against whatever it has painted
                // under the row, and the accent fill is something it has
                // painted.
                .foregroundStyle(.secondary)
                .frame(width: compact ? 22 : 26)
                .padding(.top, 1)
                .help(item.subjectType)

            VStack(alignment: .leading, spacing: 3) {
                Text(item.title)
                    .font(compact ? .callout : .body)
                    .lineLimit(isExpanded && inlinePreview ? 3 : (compact ? 1 : 2))
                // A mention is a remark addressed to the reader, and the
                // list showed only what it was about. The line itself is
                // the thing being reacted to, so it belongs in the row.
                //
                // Only for a mention, and only one line: every row carrying
                // a sentence would be a list nobody can scan.
                if item.reason == .mention || item.reason == .teamMention,
                   let said = mentioned
                {
                    HStack(alignment: .firstTextBaseline, spacing: 5) {
                        if said.isAboutYou {
                            Image(systemName: "at")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(rowTint(Ink.blue, selected: isRowSelected))
                        }
                        Text(said.line)
                            .font(.caption)
                            .lineLimit(compact ? 1 : 2)
                            // The remark is the thing the row is read for,
                            // so it keeps the full weight of the text
                            // colour -- and on the selection that means
                            // whatever the fill makes readable, not the
                            // near-black it would otherwise be.
                            .foregroundStyle(.primary)
                    }
                }

                HStack(spacing: 8) {
                    Text(item.repository)
                    // Only once the comment behind the thread has been
                    // read: the notifications API names no one.
                    if let author = preview?.preview?.author {
                        Text("by \(author.login)")
                    }
                    Text(item.reason.label)
                    Text(RelativeTime.string(for: item.updatedAt))
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            Spacer(minLength: 4)

            // Only where it means something: in the popover the row opens
            // into itself, so the caret says which way. In the window the
            // message goes to the detail pane and the selection already
            // says which row is showing.
            if inlinePreview {
                Image(systemName: "chevron.right")
                    .font(.caption2)
                    .foregroundStyle(Color(nsColor: .tertiaryLabelColor))
                    .rotationEffect(.degrees(isExpanded ? 90 : 0))
                    .padding(.top, 3)
            }
        }
    }

    /// The remark behind the row, in a line.
    ///
    /// What GitHub hands out is the thread's latest comment, which for a
    /// mention is usually the one that named you and sometimes is not --
    /// somebody may have written again since. So the row says `@` only
    /// where the line really does name you, and otherwise shows it as what
    /// it is: the last thing said.
    private var mentioned: (line: String, isAboutYou: Bool)? {
        guard let body = preview?.preview?.body else { return nil }
        let line = CommentDigest.firstLine(of: body)
        guard !line.isEmpty else { return nil }
        let isAboutYou = viewer.map { who in
            IssueComment.mentions(who, in: body)
        } ?? false
        return (line, isAboutYou)
    }

    @ViewBuilder
    private var previewBody: some View {
        Group {
            switch preview {
            case .loading, nil:
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Loading…").foregroundStyle(.secondary)
                }
            case .loaded(let loaded):
                if let body = loaded.body {
                    // Rendered, not raw: a body written by a bot is mostly
                    // pipes and asterisks as source. Cut after a few blocks
                    // -- the popover is a glance, and the window has the
                    // whole conversation.
                    MarkdownText(source: body, blockLimit: compact ? 2 : 3)
                } else {
                    Text("This notification has no message body.")
                        .foregroundStyle(.secondary)
                }
            case .failed(let message):
                Label(message, systemImage: "exclamationmark.triangle")
                    .foregroundStyle(Ink.orange)
            }
        }
        .font(.caption)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(8)
        .background(.quaternary.opacity(0.35), in: RoundedRectangle(cornerRadius: 6))
    }

    private var actions: some View {
        HStack(spacing: 10) {
            if let url = NotificationLink.browserURL(for: item) {
                Button {
                    NSWorkspace.shared.open(url)
                } label: {
                    Label("Open on GitHub", systemImage: "arrow.up.forward.square")
                }
            }

            Button(action: markRead) {
                Label("Mark as read", systemImage: "envelope.open")
            }
            // Marking read also clears it from the GitHub web inbox.
            .help("Marks the thread read on GitHub, not just here")

            Button(action: markDone) {
                Label("Done", systemImage: "checkmark")
            }
            .help("Files it away here and in GitHub's inbox, until something new happens")

            Spacer()
        }
        .buttonStyle(.accessoryBar)
        .font(.caption)
    }
}

/// Opens the preview when the row is tapped.
///
/// A modifier because the gesture has to be absent, not merely inert, where
/// a `List` is handling clicks itself.
private struct TapToToggle: ViewModifier {
    let enabled: Bool
    let toggle: () -> Void

    func body(content: Content) -> some View {
        if enabled {
            content.onTapGesture(perform: toggle)
        } else {
            content
        }
    }
}
