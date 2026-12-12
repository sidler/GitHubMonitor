import AppKit
import SwiftUI
import Testing

@testable import GitHubMonitorKit

/// The words in the diff's bar stand on one line.
///
/// Measured in pixels, at the bottom of each label's first letter -- an F
/// or an R, both of which stand on the baseline and neither of which
/// reaches below it. A label used to set its words on its symbol's own
/// baseline, and every symbol keeps that somewhere different: a sparkle
/// and a page with a lens put "First pass" and "Full review" a point
/// apart, which is enough to see and not enough to find by looking at
/// the code.
@MainActor
@Suite("The words in the diff's bar stand on one line")
struct DiffBarAlignmentTests {
    private let files = [
        ChangedFile(
            path: "a.php", additions: 1, deletions: 0, change: .modified,
            patch: "@@ -1 +1,2 @@\n one\n+two\n"
        )
    ]

    private func control(_ run: FullReviewRun?) -> FullReviewControl {
        FullReviewControl(run: { run }, head: "abc", start: { _ in }, cancel: {})
    }

    /// Where the first letter after `from` points ends, measured from the
    /// view's vertical middle -- which is where the bar's row centres it.
    private func baseline(of view: some View, from left: CGFloat) -> CGFloat? {
        let host = NSHostingView(rootView: AnyView(view.font(.body).background(Color.white)))
        host.appearance = NSAppearance(named: .aqua)
        let fit = host.fittingSize
        host.frame = CGRect(origin: .zero, size: fit)
        host.layoutSubtreeIfNeeded()
        guard let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) else { return nil }
        host.cacheDisplay(in: host.bounds, to: rep)
        let scale = CGFloat(rep.pixelsWide) / fit.width

        func bottom(_ x: Int) -> Int? {
            (0..<rep.pixelsHigh).last { y in
                (rep.colorAt(x: x, y: y)?.brightnessComponent ?? 1) < 0.55
            }
        }
        var x = Int(left * scale)
        while x < rep.pixelsWide, bottom(x) == nil { x += 1 }
        var lowest = -1
        while x < rep.pixelsWide, let y = bottom(x) {
            lowest = max(lowest, y)
            x += 1
        }
        guard lowest >= 0 else { return nil }
        return (CGFloat(rep.pixelsHigh) / 2 - CGFloat(lowest + 1)) / scale
    }

    @Test("First pass, every state of Full review, and a plain button share a baseline")
    func oneLine() throws {
        var running = FullReviewRun()
        running.begin(.reading)
        running.saw(.reading("a.php"))
        var done = running
        done.end(.done(remarks: 1, notes: 0, cost: 0.5, commit: "abc"))

        // Past the symbol: every label in the bar starts its words at the
        // same distance, so anything beyond thirty points is a letter.
        let measured: [(String, CGFloat?)] = [
            ("First pass", baseline(
                of: FirstPassButton(files: files, brief: "", suggest: { _, _, _, _ in }), from: 30
            )),
            ("Full review", baseline(
                of: FullReviewButton(control: control(nil), files: files), from: 30
            )),
            ("Full review, reading", baseline(
                of: FullReviewButton(control: control(running), files: files), from: 30
            )),
            ("Full review, done", baseline(
                of: FullReviewButton(control: control(done), files: files), from: 30
            )),
            ("Request changes", baseline(
                of: Button("Request changes\u{2026}") {}.buttonStyle(.bordered), from: 0
            )),
        ]
        let first = try #require(measured[0].1)
        for (name, value) in measured {
            let found = try #require(value, Comment(rawValue: "\(name) drew no letter"))
            // Equal, not close: drawn at twice the size, a half-point
            // step is one row of pixels, and half a point is what one
            // label's symbol moved its words by against another's.
            #expect(
                abs(found - first) < 0.25,
                Comment(rawValue: "\(name) stands at \(found), First pass at \(first)")
            )
        }
    }
}

/// The full review button follows its run without the diff being rebuilt.
///
/// The diff is rebuilt only when what it tracks changes, and the runs are
/// not among those: they change with every file Claude Code opens. A run
/// handed to the button as a value was the run as it stood when the diff
/// was built -- so a press looked like nothing until the remarks landed
/// and rebuilt it. This builds the button once and changes only the run.
@MainActor
@Suite("The full review button follows its run")
struct FullReviewButtonFollowsTests {
    @Observable
    final class Runs {
        var run: FullReviewRun?
    }

    private func settle() {
        RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.1))
    }

    @Test("Starting a run changes the button, with nothing rebuilt")
    func follows() {
        let runs = Runs()
        let button = FullReviewButton(
            control: FullReviewControl(
                run: { runs.run }, head: nil, start: { _ in }, cancel: {}
            ),
            files: []
        )
        let host = NSHostingView(rootView: button.font(.body))
        host.frame = CGRect(origin: .zero, size: host.fittingSize)
        settle()
        let before = host.fittingSize.width

        var run = FullReviewRun()
        run.begin(.reading)
        run.saw(.reading("a.php"))
        runs.run = run
        settle()
        host.layoutSubtreeIfNeeded()
        let after = host.fittingSize.width

        // "Full review" becomes "Reviewing · 1 file · 0:00" and a stop
        // button beside it, which is a great deal wider.
        #expect(after > before + 40, Comment(rawValue: "width went from \(before) to \(after)"))
    }
}
