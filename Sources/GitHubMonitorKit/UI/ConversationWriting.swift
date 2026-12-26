import SwiftUI

/// What the views of a conversation need to write in it.
///
/// Handed down through the environment rather than through every
/// initialiser: a comment is drawn five deep in a diff, and the views in
/// between have no business with whether it can be edited.
struct ConversationWriting {
    let state: AppState
    let controller: RefreshController
    let repository: String

    @MainActor
    var mentioning: Mentioning {
        Mentioning(
            ask: { [controller, repository] query in
                controller.askForMentions(in: repository, matching: query)
            },
            candidates: { [controller, repository] query in
                controller.mentionCandidates(in: repository, matching: query)
            }
        )
    }

    /// Text that is kept while it is unsent. Nil means nobody is writing.
    @MainActor
    func unsent(_ key: String) -> Binding<String> {
        Binding(
            get: { [state] in state.unsentReplies[key] ?? "" },
            set: { [state] in state.unsentReplies[key] = $0 }
        )
    }
}

private struct ConversationWritingKey: EnvironmentKey {
    static let defaultValue: ConversationWriting? = nil
}

extension EnvironmentValues {
    var conversationWriting: ConversationWriting? {
        get { self[ConversationWritingKey.self] }
        set { self[ConversationWritingKey.self] = newValue }
    }
}

/// Where a comment is written that goes out by itself, on an issue or a
/// pull request.
///
/// Shut to a button until it is wanted. Open again on its own wherever
/// something unsent was left in it, so the sentence is found where it was
/// started.
struct ReplyBox: View {
    let writing: ConversationWriting
    /// The issue or pull request, by its node id.
    let subjectID: String

    private var isOpen: Bool { writing.state.unsentReplies[subjectID] != nil }

    var body: some View {
        if isOpen {
            WritingBox(
                writing: writing,
                key: subjectID,
                work: writing.state.itemWork[RefreshController.replyKey(subjectID)],
                action: "Comment",
                help: "Sent at once, and not as part of a review",
                send: { writing.controller.reply(on: subjectID) },
                cancel: { writing.state.unsentReplies[subjectID] = nil }
            )
        } else {
            Button {
                writing.state.unsentReplies[subjectID] = ""
            } label: {
                Label("Comment", systemImage: "text.bubble")
            }
            .controlSize(.small)
            .help("Write a comment on this")
        }
    }
}

/// The words of a comment, with a way to change them where they are one's
/// own.
struct CommentBody: View {
    let comment: IssueComment
    var overflowNote: LocalizedStringKey = "More in the window"

    @Environment(\.conversationWriting) private var writing

    /// Apart from the comment's own id, which is never a subject: the key
    /// says what the text is for.
    private var key: String { "edit.\(comment.id)" }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            words
            ReactionBar(comment: comment, writing: writing)
        }
    }

    @ViewBuilder
    private var words: some View {
        if let writing, comment.editing != nil {
            if writing.state.unsentReplies[key] != nil {
                WritingBox(
                    writing: writing,
                    key: key,
                    work: writing.state.itemWork[comment.id],
                    action: "Save",
                    help: "GitHub marks the comment as edited",
                    send: {
                        let written = writing.state.unsentReplies[key] ?? ""
                        if written == comment.body {
                            writing.state.unsentReplies[key] = nil
                        } else {
                            writing.controller.change(comment, to: written)
                        }
                    },
                    cancel: {
                        writing.state.unsentReplies[key] = nil
                        writing.state.itemWork[comment.id] = nil
                    }
                )
                // Saved: what is on the page is what was written, and the
                // box has done its work.
                .onChange(of: comment.body) { writing.state.unsentReplies[key] = nil }
            } else {
                VStack(alignment: .leading, spacing: 2) {
                    MarkdownText(source: comment.body, overflowNote: overflowNote)
                    Button("Edit") { writing.state.unsentReplies[key] = comment.body }
                        .font(.caption)
                        .controlSize(.small)
                        .buttonStyle(.accessoryBar)
                        .help("Change what you wrote")
                }
            }
        } else {
            MarkdownText(source: comment.body, overflowNote: overflowNote)
        }
    }
}

/// The reactions under a comment, and a way to leave one.
///
/// One press, and one more takes it back: a thumb is the whole answer to
/// many a remark, and it notifies nobody.
struct ReactionBar: View {
    let comment: IssueComment
    /// Nil leaves them to be read.
    let writing: ConversationWriting?

    private var canReact: Bool { writing != nil && comment.canReact }

    var body: some View {
        if canReact || !comment.reactions.isEmpty {
            HStack(spacing: 4) {
                ForEach(comment.reactions, id: \.kind) { chip($0) }
                if canReact {
                    Menu {
                        ForEach(Reaction.Kind.allCases, id: \.self) { kind in
                            Button("\(kind.emoji) \(kind.label)") {
                                writing?.controller.react(kind, to: comment)
                            }
                        }
                    } label: {
                        Image(systemName: "face.smiling")
                    }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .help("React to this")
                    .accessibilityLabel("Add a reaction")
                }
                if let work = writing?.state.itemWork[comment.id], !work.isWorking,
                    writing?.state.unsentReplies["edit.\(comment.id)"] == nil
                {
                    WorkNote(work: work)
                }
            }
            .font(.caption)
        }
    }

    private func chip(_ reaction: Reaction) -> some View {
        Button { writing?.controller.react(reaction.kind, to: comment) } label: {
            HStack(spacing: 3) {
                Text(verbatim: reaction.kind.emoji)
                Text(verbatim: "\(reaction.count)").monospacedDigit()
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 2)
            .foregroundStyle(reaction.isMine ? Ink.blue : Ink.secondary)
            .background(
                reaction.isMine ? Ink.wash(.blue, 0.15) : Color(nsColor: .quaternaryLabelColor).opacity(0.35),
                in: Capsule()
            )
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .disabled(!canReact)
        .help(reaction.kind.label + (reaction.isMine ? ", yours among them" : ""))
        .accessibilityLabel("\(reaction.kind.label), \(reaction.count)")
    }
}

/// The box itself: the Markdown buttons, the text or its preview, and what
/// sends it.
private struct WritingBox: View {
    let writing: ConversationWriting
    let key: String
    let work: ItemWork?
    let action: String
    let help: String
    let send: () -> Void
    let cancel: () -> Void

    @StateObject private var caret = CaretState()
    @StateObject private var previewing = ViewFlag()

    private var text: String { writing.state.unsentReplies[key] ?? "" }
    private var isBlank: Bool {
        text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            MarkdownBar(
                text: writing.unsent(key), caret: caret, previewing: $previewing.isOn
            )
            if previewing.isOn {
                MarkdownText(source: isBlank ? "*Nothing written yet.*" : text, overflowNote: "")
                    .font(.callout)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(5)
            } else {
                MentioningBox(
                    text: writing.unsent(key), caret: caret,
                    mentioning: writing.mentioning, focusesOnAppear: true,
                    // Escape shuts an empty box and leaves a written one:
                    // a paragraph is not thrown away by one key.
                    onCancel: { if isBlank { cancel() } }
                )
                // The list of names hangs out of the box, over the buttons.
                .zIndex(1)
            }
            HStack(spacing: 8) {
                Button(action, action: send)
                    .disabled(isBlank || work?.isWorking == true)
                    .keyboardShortcut(.return, modifiers: .command)
                    .help(help)
                Button("Cancel", action: cancel)
                    .disabled(work?.isWorking == true)
                if let work { WorkNote(work: work) }
            }
            .controlSize(.small)
        }
    }
}

/// What is being done, or why it was refused.
struct WorkNote: View {
    let work: ItemWork

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            switch work {
            case .working(let what):
                ProgressView().controlSize(.mini)
                Text(what).foregroundStyle(.secondary)
            case .failed(let why):
                Image(systemName: "exclamationmark.triangle").foregroundStyle(Ink.orange)
                Text(why)
                    .foregroundStyle(Ink.orange)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
    }
}

/// Closes an issue, or opens it again.
struct IssueStateMenu: View {
    let item: IssueItem
    let detail: IssueDetail
    let writing: PaneWriting

    private var isWorking: Bool { writing.state.itemWork[item.id]?.isWorking == true }

    var body: some View {
        if detail.state == .open, detail.abilities.canClose {
            Menu {
                ForEach(ConversationQuery.Closing.allCases, id: \.self) { reason in
                    Button(reason.label) { writing.controller.close(item, as: reason) }
                }
            } label: {
                Label("Close", systemImage: "checkmark.circle")
            }
            .fixedSize()
            .disabled(isWorking)
            .help("Close this issue on GitHub")
        } else if detail.state == .closed || detail.state == .notPlanned,
            detail.abilities.canReopen {
            Button {
                writing.controller.reopen(item)
            } label: {
                Label("Reopen", systemImage: "arrow.uturn.backward.circle")
            }
            .disabled(isWorking)
            .help("Open this issue again")
        }
    }
}

/// Gives an issue to somebody, or takes it from them.
///
/// The reviewer picker's list with ticks in it. A name stays in the list
/// once it is chosen, because taking it off again is the same press.
struct AssigneePicker: View {
    let editing: PaneWriting
    let item: IssueItem
    let assigned: [String]

    @StateObject private var open = ViewFlag()
    @StateObject private var typed = TypedText()

    /// Nothing narrower is asked until two letters, as for the reviewers.
    private var query: String { typed.text.count >= 2 ? typed.text : "" }

    private var answer: ReviewerCatalogueState? {
        editing.state.repositoryAssignees[
            ReviewerListing(repository: item.repository, query: query)
        ]
    }

    var body: some View {
        Button { open.isOn.toggle() } label: {
            Label("Assign", systemImage: "person.badge.plus").font(.caption)
        }
        .buttonStyle(.accessoryBar)
        .help("Choose who works on this")
        .popover(isPresented: $open.isOn, arrowEdge: .bottom) { picker }
        .onChange(of: open.isOn) {
            guard open.isOn else { return }
            editing.controller.loadAssignees(for: item.repository, matching: query)
        }
        .onChange(of: query) {
            guard open.isOn else { return }
            editing.controller.loadAssignees(for: item.repository, matching: query)
        }
    }

    private var picker: some View {
        VStack(alignment: .leading, spacing: 0) {
            TextField("Filter", text: $typed.text)
                .textFieldStyle(.roundedBorder)
                .padding(8)
            Divider()
            Group {
                switch answer {
                case .loaded(let catalogue): list(catalogue)
                case .failed(let message):
                    Text(message).font(.caption).foregroundStyle(Ink.red).padding(10)
                case .loading, nil:
                    ProgressView()
                        .controlSize(.small)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        }
        // Fixed, for the reason the reviewer picker's box is.
        .frame(width: 300, height: 340)
    }

    private func list(_ catalogue: ReviewerQuery.Catalogue) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if catalogue.candidates.isEmpty {
                        Text("Nobody of that name")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .padding(10)
                    }
                    ForEach(catalogue.candidates) { entry($0) }
                }
            }
            .frame(maxHeight: .infinity)
            if !catalogue.isComplete {
                Divider()
                Text(
                    "Showing \(catalogue.candidates.count) of \(catalogue.total)"
                        + " \u{2014} type to narrow"
                )
                .font(.caption2)
                .foregroundStyle(Color(nsColor: .secondaryLabelColor))
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
            }
        }
    }

    private func entry(_ person: ReviewerCandidate) -> some View {
        let isAssigned = assigned.contains {
            $0.caseInsensitiveCompare(person.login) == .orderedSame
        }
        return Button {
            editing.controller.setAssigned(!isAssigned, person, on: item.id)
        } label: {
            HStack(spacing: 7) {
                Image(systemName: "checkmark").opacity(isAssigned ? 1 : 0)
                AvatarView(url: person.avatarURL, size: 20)
                VStack(alignment: .leading, spacing: 0) {
                    Text(person.login).font(.callout)
                    if let name = person.name {
                        Text(name).font(.caption).foregroundStyle(.secondary)
                    }
                }
                .lineLimit(1)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .pointerStyle(.link)
        .accessibilityAddTraits(isAssigned ? .isSelected : [])
    }
}
