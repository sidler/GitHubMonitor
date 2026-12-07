import SwiftUI

/// What a first pass is doing, for the one button that starts it.
@MainActor
final class FirstPassRun: ObservableObject {
    @Published var isRunning = false
    /// What went wrong, kept until the next press. Said in the button's
    /// tooltip rather than in an alert: a reading that found nothing to
    /// say and a reading that failed are both answers nobody needs a
    /// dialog for.
    @Published var failure: String?
    /// How many remarks the last pass proposed, or nil before the first.
    @Published var proposed: Int?
}

/// Reads the diff and puts what it would remark on into the draft.
///
/// One button: the whole question a first pass has to answer is whether
/// what comes back is worth keeping, and that is answered by pressing it.
/// What it asks for is in Settings, where the language the remarks are
/// written in is set.
struct FirstPassButton: View {
    let files: [ChangedFile]
    /// What it asks for, from Settings.
    let brief: String
    /// The checkout of this pull request's repository, where the
    /// settings name a folder that holds one. Nil leaves the reading to
    /// the diff alone, which is what it was.
    let checkout: URL?
    let suggest: (_ path: String, _ line: Int, _ side: ReviewThread.Side, _ body: String) -> Void

    @StateObject private var run = FirstPassRun()

    var body: some View {
        Button(action: start) {
            Label {
                Text(said)
            } icon: {
                if run.isRunning {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: symbol)
                }
            }
            .foregroundStyle(colour)
        }
        .buttonStyle(.accessoryBar)
        .disabled(run.isRunning || files.allSatisfy { $0.patch == nil })
        .help(tip)
    }

    /// What the button says once it has been pressed.
    ///
    /// It keeps saying it. A pass that found nothing leaves no mark on
    /// the diff, so a button that went back to offering itself was the
    /// only evidence of a reading that had happened -- and it was read
    /// as a press that had not landed, which is how one diff gets read
    /// four times.
    private var said: String {
        if run.isRunning { return "Reading\u{2026}" }
        if run.failure != nil { return "First pass failed" }
        guard let proposed = run.proposed else { return "First pass" }
        // How many it proposed is not said here. A button that counts
        // is a count that was true once: the remarks go into the review
        // and are sent, or thrown away, and the button has no way to
        // know. The header's own counter reads the review itself.
        return proposed == 0 ? "Nothing to say" : "First pass"
    }

    private var symbol: String {
        if run.failure != nil { return "exclamationmark.triangle" }
        return run.proposed == 0 ? "checkmark" : "sparkles"
    }

    private var colour: Color {
        if run.failure != nil { return Ink.red }
        return run.proposed == 0 ? Ink.gray : Color(nsColor: .labelColor)
    }

    private var tip: String {
        if run.isRunning { return "Claude Code is reading the diff\u{2026}" }
        if let failure = run.failure { return failure }
        if let proposed = run.proposed {
            return proposed == 0
                ? "The last pass read the diff and had nothing to say. Press to read it again."
                : "The last pass proposed \(proposed) remark\(proposed == 1 ? "" : "s"), "
                    + "waiting in this review. Press to read the diff again."
        }
        return "Have Claude Code read the diff and propose remarks. "
            + "They go into this review as suggestions; nothing is sent."
            + (checkout == nil ? "" : " It can read the checkout at \(checkout!.path) too.")
    }

    private func start() {
        run.isRunning = true
        run.failure = nil
        Task {
            do {
                let remarks = try await FirstPass.run(
                    on: files, brief: brief, checkout: checkout
                )
                for remark in remarks {
                    suggest(remark.path, remark.line, .new, badged(remark))
                }
                run.proposed = remarks.count
            } catch {
                run.failure = error.localizedDescription
            }
            run.isRunning = false
        }
    }

    /// The remark with its word written as a badge, which is how every
    /// other remark in this app wears one.
    private func badged(_ remark: ProposedRemark) -> String {
        guard let label = remark.label, ConventionalComment.label(named: label) != nil else {
            return remark.body
        }
        return ConventionalComment.applying(label: label, to: remark.body).text
    }
}
