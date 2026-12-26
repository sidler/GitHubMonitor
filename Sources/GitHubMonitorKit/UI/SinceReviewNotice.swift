import SwiftUI

/// The choice between a whole diff and what is new in it.
struct SinceReview {
    let reviewedAt: Date?
    /// Nil while the whole diff is on screen.
    let changes: SpanChanges?
    let choose: (Bool) -> Void
}

/// The line over a diff that has been pushed to since it was reviewed.
///
/// A line of its own rather than a button in the bar: it is there only for
/// a second reading, which is when it is the first thing worth knowing.
struct SinceReviewNotice: View {
    let since: SinceReview
    /// Open conversations that are not in what is left.
    let hidden: Int

    private var when: String {
        since.reviewedAt.map { "your review \(RelativeTime.string(for: $0))" } ?? "your review"
    }

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "clock.arrow.circlepath")
            switch since.changes {
            case nil:
                Text("There are changes since \(when).")
                button("Show Only Those", true)
            case .loading:
                ProgressView().controlSize(.mini)
                Text("Looking for what changed since \(when)\u{2026}")
            case .files:
                Text("Only what changed since \(when)." + outside)
                button("Show All Changes", false)
            case .nothing:
                Text("Nothing in this diff has changed since \(when).")
                button("Dismiss", false)
            case .rewritten:
                Text("The branch was rewritten since \(when), so what is new cannot be told apart. This is the whole diff.")
                button("Dismiss", false)
            case .failed(let why):
                Text("What changed since \(when) could not be read: \(why)")
                button("Try Again", true)
                button("Dismiss", false)
            }
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(Ink.blue)
        .padding(.vertical, 5)
        .padding(.horizontal, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Ink.wash(.blue, 0.1))
    }

    private var outside: String {
        switch hidden {
        case 0: ""
        case 1: " One open conversation is elsewhere."
        default: " \(hidden) open conversations are elsewhere."
        }
    }

    private func button(_ title: String, _ on: Bool) -> some View {
        Button(title) { since.choose(on) }.controlSize(.small)
    }
}
