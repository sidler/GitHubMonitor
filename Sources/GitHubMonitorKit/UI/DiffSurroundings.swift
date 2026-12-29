import SwiftUI

/// What is known around a diff, and what can be asked about it.
///
/// The state itself rather than a copy of it, for the reason `ViewedFiles`
/// gives: read during `body`, it is followed.
@MainActor
struct DiffSurroundings {
    let state: AppState
    let controller: RefreshController
    let item: PullRequestItem
    let opened: OpenedDiff
    /// Opens a line in the person's editor. Answers with why it could not,
    /// or what there is to know about the file it opened.
    let openInEditor: (
        _ path: String, _ line: Int,
        _ progress: @escaping @Sendable (RepositoryClones.Stage) async -> Void
    ) async -> String?

    private var id: String { opened.pullRequestID }
    private var commit: String? { opened.commit ?? item.headCommit }

    var facts: ReviewFacts? {
        state.reviewFacts[id].flatMap { $0.commit == commit ? $0 : nil }
    }

    func isGenerated(_ path: String) -> Bool {
        GeneratedFiles.isGenerated(path, known: facts?.generated ?? [:])
    }

    /// Only of the commit on screen: a line number of another one is a
    /// remark under the wrong line.
    var annotations: CheckAnnotations? {
        guard !isPast else { return nil }
        return state.checkAnnotations[id].flatMap { $0.commit == commit ? $0 : nil }
    }

    // MARK: Commits

    /// Newest first.
    var commits: [PullRequestCommit] {
        if case .loaded(let commits) = state.pullRequestCommits[id] { commits } else { [] }
    }

    var range: CommitRange? { state.readingCommits[id] }

    /// What the commits being read changed. Nil while it is all of them.
    var changes: SpanChanges? {
        guard let range else { return nil }
        guard let span = range.span(in: item.repository) else {
            return .failed("This is the first commit of the repository, so there is nothing to compare it with.")
        }
        return state.commitChanges[span] ?? .loading
    }

    /// Whether the right-hand side is an older commit than the review's.
    /// Its lines are not the ones GitHub takes remarks on.
    var isPast: Bool { changes?.files != nil && range?.last.oid != commit }

    func read(_ range: CommitRange?) { controller.read(range, in: opened) }

    // MARK: Files

    /// The commit the left-hand side is of.
    var base: String? {
        if changes?.files != nil { return range?.first.parent }
        if state.readingSince.contains(id),
            let span = ReviewSpan(since: item.viewerReview, in: item.repository, at: opened.commit),
            state.changesSince[span]?.files != nil
        {
            return span.from
        }
        return facts?.base
    }

    var head: String? { isPast ? range?.last.oid : commit }

    func origins(of file: FileAtCommit) -> LineOriginsState? { state.lineOrigins[file] }
    func loadOrigins(of file: FileAtCommit) {
        controller.loadOrigins(of: file, in: item)
    }
    func pullRequest(of origin: LineOrigin, in file: FileAtCommit) async -> LineOrigin.PullRequest? {
        await controller.pullRequest(of: origin, in: file, of: item)
    }

    func picture(_ source: DiffImageSource) -> DiffImageState? { state.diffImages[source] }
    func loadPicture(_ source: DiffImageSource) { controller.loadPicture(source) }

    var showsBlame: Bool { state.settings.showsBlame }
    func toggleBlame() { state.settings.showsBlame.toggle() }

    var hidesWhitespace: Bool { state.settings.hidesWhitespaceChanges }
    func toggleWhitespace() { state.settings.hidesWhitespaceChanges.toggle() }

    func setViewed(_ viewed: Bool, _ paths: [String]) {
        controller.setViewed(viewed, paths: paths, in: id)
    }
}

/// The line over the diff that says which part of the pull request is on
/// screen, and how to move about in it.
struct DiffReadingBar: View {
    let around: DiffSurroundings
    @ObservedObject var trail: DiffTrail
    let jump: (DiffJump) -> Void

    var body: some View {
        HStack(spacing: 6) {
            Button { jump(.back) } label: { Image(systemName: "arrow.backward") }
                .disabled(trail.history.past.isEmpty)
                .help("Back to where the last jump started (\u{2318}[)")
                .accessibilityLabel("Back")
            Button { jump(.forward) } label: { Image(systemName: "arrow.forward") }
                .disabled(trail.history.future.isEmpty)
                .help("Forward again (\u{2318}])")
                .accessibilityLabel("Forward")
            Divider().frame(height: 14)

            commitMenu
            if let range = around.range { reading(range) }

            Spacer(minLength: 8)

            Button { jump(.quickOpen) } label: { Image(systemName: "doc.text.magnifyingglass") }
                .help("Open a file by its name (\u{21E7}\u{2318}O)")
                .accessibilityLabel("Open file quickly")
            Button { jump(.blame) } label: {
                Image(systemName: "person.text.rectangle")
                    .foregroundStyle(around.showsBlame ? Ink.blue : Ink.secondary)
            }
            .help("Who wrote each line, and when (\u{2325}\u{2318}B)")
            .accessibilityLabel("Show who wrote each line")
            .accessibilityValue(around.showsBlame ? "On" : "Off")
            Button { around.toggleWhitespace() } label: {
                Image(systemName: "increase.indent")
                    .foregroundStyle(around.hidesWhitespace ? Ink.blue : Ink.secondary)
            }
            .help(around.hidesWhitespace
                ? "Lines whose only change is their indentation are shown as unchanged. Click to show the change."
                : "Hide changes that are only indentation")
            .accessibilityLabel("Hide indentation changes")
            .accessibilityValue(around.hidesWhitespace ? "On" : "Off")
        }
        .buttonStyle(.accessoryBar)
        .font(.callout)
        .lineLimit(1)
        .padding(.horizontal, 12)
        .frame(height: 30)
    }

    // MARK: Commits

    @ViewBuilder
    private var commitMenu: some View {
        let all = around.commits
        if all.count > 1 {
            Menu {
                Button("All Changes") { around.read(nil) }
                Button("Commit by Commit") { choose(all.last!.oid, all.last!.oid) }
                Divider()
                ForEach(all) { commit in
                    Button(title(commit)) { choose(commit.oid, commit.oid) }
                }
            } label: {
                Text(verbatim: around.range.map { title($0.first, atMost: 40) } ?? "All \(all.count) commits")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Read one commit, or several, instead of everything")
        }
    }

    @ViewBuilder
    private func reading(_ range: CommitRange) -> some View {
        let all = around.commits
        Menu {
            Button("Only This One") { choose(range.first.oid, range.first.oid) }
            Divider()
            ForEach(following(range.first, in: all)) { commit in
                Button(title(commit)) { choose(range.first.oid, commit.oid) }
            }
        } label: {
            Text(verbatim: range.commits.count == 1
                ? "to\u{2026}" : "to \(range.last.abbreviated) (\(range.commits.count) commits)")
        }
        .menuStyle(.borderlessButton)
        .fixedSize()
        .disabled(following(range.first, in: all).isEmpty)
        .help("Read on to a later commit in one go")

        step(-1, range, "chevron.left", "The commit before")
        step(1, range, "chevron.right", "The commit after")

        switch around.changes {
        case .loading:
            ProgressView().controlSize(.mini)
        case .nothing:
            Text("Changes nothing in these files.").foregroundStyle(.secondary)
        case .failed(let why):
            Text(why).foregroundStyle(Ink.red).help(why)
        case .rewritten:
            Text("Cannot be compared with the commit before it.").foregroundStyle(Ink.red)
        case .files, nil:
            if around.isPast {
                Text("Read only")
                    .foregroundStyle(.secondary)
                    .help("GitHub takes remarks on the newest commit. Conversations and ticks are back with \u{201C}Show All\u{201D}.")
            }
        }
        Button("Show All") { around.read(nil) }
    }

    private func step(
        _ by: Int, _ range: CommitRange, _ symbol: String, _ tip: String
    ) -> some View {
        let next = range.neighbour(by, in: around.commits)
        return Button { if let next { choose(next, next) } } label: { Image(systemName: symbol) }
            .disabled(next == nil)
            .help(tip)
            .accessibilityLabel(tip)
    }

    private func following(
        _ first: PullRequestCommit, in all: [PullRequestCommit]
    ) -> [PullRequestCommit] {
        Array(all.prefix { $0.oid != first.oid }.reversed())
    }

    private func choose(_ from: String, _ to: String) {
        if let range = CommitRange(from: from, to: to, in: around.commits) { around.read(range) }
    }

    private func title(_ commit: PullRequestCommit, atMost most: Int = 90) -> String {
        let headline = commit.headline.count > most
            ? commit.headline.prefix(most) + "\u{2026}" : commit.headline[...]
        return "\(commit.abbreviated) \(headline)"
    }
}
