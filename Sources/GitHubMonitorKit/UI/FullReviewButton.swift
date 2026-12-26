import SwiftUI

/// What the diff needs to offer a full review: where the run stands, and
/// how to start and stop one. Closures rather than the controller, the
/// same as `DraftWriting`.
struct FullReviewControl {
    /// Asked, not handed over. The diff is rebuilt only when what it
    /// tracks changes, and a run changes with every file Claude Code
    /// opens -- so a run handed in as a value was the run as it stood
    /// when the diff was built, and the button said nothing until the
    /// remarks landed and rebuilt it. Read through this inside the
    /// button's body, the run is observed by the button alone, which
    /// redraws itself and nothing else.
    let run: () -> FullReviewRun?
    /// The commit the pull request is at now, to say when a finished
    /// reading was of an older one.
    let head: String?
    /// Handed the files on screen, which are what the remarks have to
    /// land on.
    let start: ([ChangedFile]) -> Void
    let cancel: () -> Void
}

/// The square every symbol in the diff's bar is drawn in.
///
/// One size for all of them. The symbols themselves differ -- a sparkle
/// is short, a page with a lens is tall -- and a button takes its height
/// and its text's position from what it holds, so two neighbours with
/// different symbols set their words at different heights. A spinner
/// swapped in for a symbol moved the words sideways as well.
struct BarSymbol<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        content.frame(width: Self.side, height: Self.side)
    }

    static var side: CGFloat { 16 }
}

/// A label in the diff's bar: symbol and words centred on each other.
///
/// Not the system's arrangement, which sets the words on the symbol's own
/// baseline -- and every symbol keeps its baseline somewhere different.
/// Two buttons with different symbols set their words a point apart,
/// measured at the bottom of each label's first letter. The bar centres
/// everything else in its row, so its labels centre too.
struct BarLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .center, spacing: 5) {
            configuration.icon
            configuration.title
        }
    }
}

/// A spinner that lays out like a symbol.
///
/// A `ProgressView` brings alignment marks of its own, and a label sets
/// its words by its icon's: with a spinner in place of a symbol the
/// words of a running button stood a point higher than its neighbours'
/// -- measured, in the rendered bar. Drawn over an invisible symbol, it
/// is a symbol as far as layout can tell.
struct BarSpinner: View {
    var body: some View {
        Image(systemName: "circle")
            .opacity(0)
            .overlay { ProgressView().controlSize(.small) }
            .accessibilityLabel("Working")
    }
}

/// Starts a full review, says where it has got to, and stops it.
///
/// It reads the run rather than owning it: the run belongs to the pull
/// request and outlives this view, so closing the diff and opening it
/// again finds the button where the reading has got to.
///
/// Pressed while a run is going or after one, it opens the run's account
/// -- each step and how long it took, what Claude Code is reading now --
/// rather than starting another. Stop stays one press away beside it: a
/// reading that costs minutes and money must not hide its brake.
struct FullReviewButton: View {
    let control: FullReviewControl
    let files: [ChangedFile]

    @StateObject private var showing = ViewFlag()

    private var run: FullReviewRun? { control.run() }

    var body: some View {
        // The clock around the whole button rather than inside its label.
        // Inside, the timeline was a container the label could not see
        // through, and the words it held sat a point higher than every
        // other button's in the bar -- measured, not guessed. Paused when
        // nothing is running: a finished run has nothing left to count.
        TimelineView(.animation(minimumInterval: 1, paused: run?.isRunning != true)) { context in
            content(at: context.date)
        }
    }

    private func content(at now: Date) -> some View {
        HStack(spacing: 2) {
            Button {
                if run == nil {
                    control.start(files)
                    // Open from the first second: a press that starts a
                    // clone or a fetch otherwise looks like a press that
                    // did nothing until the first step shows up.
                    showing.isOn = true
                } else {
                    showing.isOn.toggle()
                }
            } label: {
                Label {
                    Text(FullReviewWords.short(run, at: now))
                        .monospacedDigit()
                } icon: {
                    BarSymbol {
                        if run?.isRunning == true {
                            BarSpinner()
                        } else {
                            Image(systemName: symbol)
                        }
                    }
                }
                .labelStyle(BarLabelStyle())
                .foregroundStyle(colour)
            }
            .buttonStyle(.accessoryBar)
            .help(run == nil ? Self.offer : "Show what the full review did")
            .popover(isPresented: $showing.isOn, arrowEdge: .bottom) {
                FullReviewPanel(
                    run: control.run, head: control.head,
                    again: {
                        showing.isOn = false
                        control.start(files)
                    },
                    stop: control.cancel
                )
            }

            if run?.isRunning == true {
                Button(action: control.cancel) {
                    BarSymbol { Image(systemName: "stop.circle") }
                }
                .buttonStyle(.accessoryBar)
                .help("Stop the full review. Nothing it found so far is kept.")
                .accessibilityLabel("Stop the full review")
            }
        }
    }

    static let offer = "Check this pull request out at its own commit and have Claude Code "
        + "review it with the whole repository open. It reads, never runs or changes "
        + "anything. What it finds goes into this review as suggestions; nothing is sent."

    private var symbol: String {
        switch run?.ending {
        case .failed: "exclamationmark.triangle"
        case .done(let remarks, let notes, _, _) where remarks + notes == 0: "checkmark"
        default: "sparkles"
        }
    }

    private var colour: Color {
        switch run?.ending {
        case .failed: Ink.red
        case .done(let remarks, let notes, _, _) where remarks + notes == 0: Ink.gray
        default: Color(nsColor: .labelColor)
        }
    }
}

/// The run's account: every step, how long it took, and what is
/// happening now.
struct FullReviewPanel: View {
    /// Asked inside the body, for the same reason the button asks.
    let run: () -> FullReviewRun?
    let head: String?
    let again: () -> Void
    let stop: () -> Void

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { context in
            let run = run()
            VStack(alignment: .leading, spacing: 10) {
                Text("Full review")
                    .font(.headline)

                if let run {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(Array(run.steps.enumerated()), id: \.offset) { _, step in
                            stepRow(step, in: run, at: context.date)
                        }
                    }
                    ending(run)
                }

                HStack {
                    Spacer()
                    if run?.isRunning == true {
                        Button("Stop", role: .destructive, action: stop)
                    } else {
                        Button("Review again", action: again)
                            .buttonStyle(.borderedProminent)
                    }
                }
                .controlSize(.small)
            }
            .padding(14)
            .frame(width: 340, alignment: .leading)
        }
    }

    private func stepRow(_ step: FullReviewStep, in run: FullReviewRun, at now: Date) -> some View {
        let isNow = step.ended == nil && run.isRunning
        return HStack(alignment: .firstTextBaseline, spacing: 8) {
            BarSymbol {
                if isNow {
                    BarSpinner()
                } else if step.ended == nil {
                    // The step a failed or stopped run ended in.
                    Image(systemName: "xmark.circle").foregroundStyle(Ink.red)
                } else {
                    Image(systemName: "checkmark.circle").foregroundStyle(Ink.green)
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(FullReviewWords.name(step.kind))
                    .font(.callout.weight(isNow ? .semibold : .regular))
                if step.kind == .ticket, let tickets = run.tickets {
                    Text(FullReviewWords.tickets(tickets, unread: run.unreadTickets))
                        .font(.caption)
                        .foregroundStyle(Ink.secondary)
                }
                if step.kind == .reading {
                    Text(FullReviewWords.tally(run))
                        .font(.caption)
                        .foregroundStyle(Ink.secondary)
                    if isNow, let activity = run.activity {
                        Text(FullReviewWords.activity(activity))
                            .font(.caption.monospaced())
                            .foregroundStyle(Ink.secondary)
                            .lineLimit(1)
                            // In the middle: the verb at the front and the
                            // file's own name at the end are what say
                            // something; the folders between them can go.
                            .truncationMode(.middle)
                    }
                }
            }
            Spacer(minLength: 8)
            Text(FullReviewWords.duration((step.ended ?? now).timeIntervalSince(step.started)))
                .font(.callout.monospacedDigit())
                .foregroundStyle(Ink.secondary)
        }
    }

    @ViewBuilder
    private func ending(_ run: FullReviewRun) -> some View {
        switch run.ending {
        case nil:
            EmptyView()
        case .failed(let why):
            Text(why)
                .font(.callout)
                .foregroundStyle(Ink.red)
                .fixedSize(horizontal: false, vertical: true)
        case .done(let remarks, let notes, let cost, let commit):
            VStack(alignment: .leading, spacing: 3) {
                Text(
                    remarks + notes == 0
                        ? "Nothing worth remarking on."
                        : "\(remarks) remark\(remarks == 1 ? "" : "s") and \(notes) note\(notes == 1 ? "" : "s") for the conversation, waiting in this review."
                )
                .font(.callout)
                .fixedSize(horizontal: false, vertical: true)
                if let cost {
                    Text("Cost \(FullReviewWords.dollars(cost))")
                        .font(.caption)
                        .foregroundStyle(Ink.secondary)
                }
                if let head, head != commit {
                    Text("It read \(commit.prefix(7)); the pull request has moved on since.")
                        .font(.caption)
                        .foregroundStyle(Ink.orange)
                }
            }
        }
    }
}

/// What a run is called, in the button and in its account.
///
/// Apart from the views so the words can be checked without drawing
/// anything.
enum FullReviewWords {
    static func short(_ run: FullReviewRun?, at now: Date) -> String {
        guard let run else { return "Full review" }
        if let step = run.current {
            let elapsed = duration(now.timeIntervalSince(run.steps.first?.started ?? step.started))
            switch step.kind {
            case .ticket: return "Reading the ticket \u{00B7} \(elapsed)"
            case .cloning: return "Cloning \u{00B7} \(elapsed)"
            case .fetching: return "Fetching \u{00B7} \(elapsed)"
            case .checkingOut: return "Checking out \u{00B7} \(elapsed)"
            case .reading:
                let files = run.filesRead.count
                return files == 0
                    ? "Reviewing \u{00B7} \(elapsed)"
                    : "Reviewing \u{00B7} \(files) file\(files == 1 ? "" : "s") \u{00B7} \(elapsed)"
            }
        }
        switch run.ending {
        case .failed: return "Full review failed"
        case .done(_, _, let cost, _):
            return cost.map { "Full review \u{00B7} \(dollars($0))" } ?? "Full review"
        case nil: return "Full review"
        }
    }

    static func name(_ kind: FullReviewStep.Kind) -> String {
        switch kind {
        case .ticket: "Reading the ticket and the discussion"
        case .cloning: "Cloning the repository"
        case .fetching: "Fetching the pull request"
        case .checkingOut: "Checking out its commit"
        case .reading: "Claude Code reviewing"
        }
    }

    /// Which tickets the review checks the change against -- or that it
    /// has none, which is worth saying: a review that could not check the
    /// requirements should not look as though it had.
    static func tickets(_ tickets: [String], unread: [String] = []) -> String {
        var said = tickets.joined(separator: ", ")
        if !unread.isEmpty {
            if !said.isEmpty { said += "; " }
            said += "could not read \(unread.joined(separator: ", "))"
        }
        if tickets.isEmpty {
            said += said.isEmpty ? "No ticket linked" : ""
            said += " \u{2014} requirements not checked"
        }
        return said
    }

    static func tally(_ run: FullReviewRun) -> String {
        let files = run.filesRead.count
        let searches = run.searches
        return "\(files) file\(files == 1 ? "" : "s") read, "
            + "\(searches) search\(searches == 1 ? "" : "es")"
    }

    static func activity(_ activity: ReviewActivity) -> String {
        switch activity {
        case .reading(let file): "Reading \(file)"
        case .searching(let pattern): "Searching for \(pattern)"
        case .listing(let pattern): "Listing \(pattern)"
        }
    }

    /// Minutes and seconds, the way a stopwatch says it.
    static func duration(_ seconds: TimeInterval) -> String {
        let whole = max(0, Int(seconds))
        return String(format: "%d:%02d", whole / 60, whole % 60)
    }

    static func dollars(_ amount: Double) -> String {
        amount.formatted(.currency(code: "USD").precision(.fractionLength(2)))
    }
}
