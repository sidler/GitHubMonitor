import AppKit
import Testing

@testable import GitHubMonitorKit

/// What the panes actually do when the window is opened for the first
/// time and a pull request is clicked.
///
/// The real window with sample data in it, driven from here and
/// recorded -- rather than a model of what the window might do, which is
/// how this was got wrong three times running. Every resize of the split
/// view is written down with the widths it left behind, and the test
/// reads the recording back.
///
/// The app itself can be recorded the same way: `--trace-panes` prints
/// every layout of the columns to standard error, which is how the
/// ordering below was finally pinned down.
@MainActor
@Suite("Opening the detail pane for the first time", .serialized)
final class InspectorJitterTests {
    /// One line of the recording: the widths of the panes, in order.
    private var trace: [[CGFloat]] = []
    private var split: NSSplitView?

    private func record() {
        guard let split else { return }
        let widths = split.arrangedSubviews.map { $0.frame.width.rounded() }
        // Only a change, so a quiet layout does not fill the recording.
        if widths != trace.last { trace.append(widths) }
    }

    /// Lets AppKit lay out, animate and settle, recording as it goes.
    private func pump(_ seconds: TimeInterval) {
        let until = Date().addingTimeInterval(seconds)
        while Date() < until {
            record()
            RunLoop.main.run(mode: .default, before: Date().addingTimeInterval(0.01))
        }
        record()
    }

    @Test("The sidebar keeps its width while the detail pane opens")
    func firstOpen() throws {
        let state = AppState(settings: Settings(store: TestDefaults.make()))
        state.loadSampleData()
        let list = try #require(state.lists.first { $0.id == SavedList.Seed.reviews })
        state.sidebarSelection = .list(id: list.id, repository: nil)
        let item = try #require(state.pullRequests(in: list).first)

        let controller = RefreshController(state: state)
        let window = MainWindowController(state: state, controller: controller)
        window.show()
        split = window.splitViewForTesting
        pump(0.4)
        let beforeClick = trace.count

        // The click.
        // The sidebar as somebody who has used the app would have it:
        // dragged wider than the minimum it opens at.
        let split = try #require(window.splitViewForTesting)
        split.setPosition(280, ofDividerAt: 0)
        pump(0.2)
        trace = []

        // The click that puts the detail pane up. The window is 1060
        // points wide and the three columns want more, so it is grown --
        // and that is the moment the sidebar is squeezed.
        controller.inspect(item)
        window.openInspectorForTesting()
        pump(1.5)

        let widths = trace.map { $0.map { Int($0) } }
        #expect(widths.count >= 2, Comment(rawValue: "only \(widths.count) layouts recorded"))
        // The sidebar is the one that gave: with the pane added before
        // the window was widened, the three columns did not fit, and
        // AppKit takes that shortfall out of the sidebar whatever its
        // holding priority says -- eight points, a scroll bar, and back
        // again once the window arrived.
        let sidebar = widths.map { $0[0] }
        #expect(
            sidebar.allSatisfy { $0 == 280 },
            Comment(rawValue: "the sidebar moved: \(sidebar)")
        )
    }
}
