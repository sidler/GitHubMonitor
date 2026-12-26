import SwiftUI

/// Everything a pull request's pane can do that is not a merge right now.
///
/// Beside the merge button rather than behind it: "merge when it is ready"
/// is what somebody wants exactly when merging is not possible yet, which
/// is when that button is grey.
struct PullRequestActionsMenu: View {
    let item: PullRequestItem
    let abilities: PullRequestAbilities
    /// The branch it goes into, for the questions.
    let base: String
    let writing: PaneWriting

    @StateObject private var asked = AskedAction()

    var body: some View {
        let offered = PullRequestAction.offered(for: item, abilities)
        if !offered.isEmpty {
            Menu {
                ForEach(offered, id: \.self) { action in
                    Button(label(action, among: offered)) { press(action) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuIndicator(.hidden)
            .fixedSize()
            .disabled(writing.state.pullRequestWork[item.id]?.isWorking == true)
            .help("Auto-merge, updating the branch, draft or ready")
            .accessibilityLabel("More actions")
            .confirmationDialog(
                question?.title ?? "",
                isPresented: Binding(
                    get: { asked.action != nil },
                    set: { if !$0 { asked.action = nil } }
                ),
                titleVisibility: .visible,
                presenting: asked.action
            ) { action in
                Button(question(action)?.action ?? "OK") {
                    writing.controller.perform(action, on: item)
                }
                Button("Cancel", role: .cancel) {}
            } message: { action in
                Text(question(action)?.message ?? "")
            }
        }
    }

    private var question: (title: String, message: String, action: String)? {
        asked.action.flatMap(question)
    }

    private func question(
        _ action: PullRequestAction
    ) -> (title: String, message: String, action: String)? {
        action.question(number: item.number, base: base)
    }

    private func press(_ action: PullRequestAction) {
        if question(action) == nil {
            writing.controller.perform(action, on: item)
        } else {
            asked.action = action
        }
    }

    private func label(_ action: PullRequestAction, among offered: [PullRequestAction]) -> String {
        switch action {
        case .mergeWhenReady(let method):
            // Which way only where there is more than one.
            offered.count { if case .mergeWhenReady = $0 { true } else { false } } == 1
                ? "Merge When Ready\u{2026}" : "Merge When Ready: \(method.label)\u{2026}"
        case .stopAutoMerge: "Turn Off Auto-Merge"
        case .updateBranch(let rebase):
            rebase ? "Update Branch by Rebasing\u{2026}" : "Update Branch\u{2026}"
        case .markReady: "Ready for Review\u{2026}"
        case .convertToDraft: "Convert to Draft"
        }
    }
}

@MainActor
private final class AskedAction: ObservableObject {
    @Published var action: PullRequestAction?
}

/// One check: what it is called, how it ended, where its log is, and for a
/// failed one what it said.
struct CheckRow: View {
    let check: CheckRun
    /// Nil leaves the row without its reasons.
    let writing: PaneWriting?

    @StateObject private var disclosure = Disclosure()

    private var canExplain: Bool {
        check.status == .failure && (check.runID != nil || check.note != nil) && writing != nil
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 7) {
                Image(systemName: check.status.symbolName)
                    // A step above the row text: the result is what is being
                    // scanned for, the name only says which check it was.
                    .font(.body)
                    .foregroundStyle(check.status.tint)
                name
                Spacer(minLength: 0)
                if canExplain {
                    Button {
                        disclosure.isExpanded.toggle()
                        if disclosure.isExpanded { writing?.controller.loadProblems(of: check) }
                    } label: {
                        Image(systemName: disclosure.isExpanded ? "chevron.up" : "chevron.down")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help(disclosure.isExpanded ? "Hide what it said" : "Show what it said")
                    .accessibilityLabel("What \(check.name) said")
                }
            }
            .font(.callout)

            if canExplain, disclosure.isExpanded { reasons }
        }
    }

    @ViewBuilder
    private var name: some View {
        if let url = check.url {
            Button { NSWorkspace.shared.open(url) } label: {
                Text(check.name).lineLimit(1).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help("Open the log of \(check.name)")
        } else {
            Text(check.name).lineLimit(1).help(check.name)
        }
    }

    @ViewBuilder
    private var reasons: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let note = check.note, !note.isEmpty { Text(note) }
            switch writing?.state.checkProblems[check.id] {
            case .loading:
                ProgressView().controlSize(.small)
            case .loaded(let problems, let summary):
                if problems.isEmpty {
                    if let summary, summary != check.note {
                        MarkdownText(source: String(summary.prefix(2_000)))
                    } else if check.note == nil {
                        Text("It left no message. The log has the rest.")
                            .foregroundStyle(.secondary)
                    }
                }
                ForEach(problems) { problem in
                    VStack(alignment: .leading, spacing: 1) {
                        if let place = problem.place {
                            Text(place)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                                .truncationMode(.head)
                                .help(place)
                        }
                        if let title = problem.title { Text(title).fontWeight(.medium) }
                        Text(problem.message)
                            .font(.caption.monospaced())
                            .lineLimit(12)
                            .textSelection(.enabled)
                    }
                }
            case .failed(let why):
                Text(why).foregroundStyle(Ink.orange)
            case nil:
                EmptyView()
            }
        }
        .font(.caption)
        .padding(6)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.red.opacity(0.06), in: RoundedRectangle(cornerRadius: 5))
        .padding(.leading, 22)
    }
}
