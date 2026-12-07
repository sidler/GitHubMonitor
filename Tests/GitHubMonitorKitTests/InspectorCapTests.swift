import CoreGraphics
import Testing

@testable import GitHubMonitorKit

/// The detail pane's ceiling, and the sequence it has to settle in.
///
/// Setting the ceiling lays the split view out again, and a layout is
/// what asks for the ceiling -- so an answer given from a measurement
/// that is about to change is an answer that will be given again, with
/// the panes visibly resizing in between.
@Suite("How wide the detail pane may be drawn")
struct InspectorCapTests {
    private let dividers = 2.0
    private let listFloor = 520.0
    private let paneFloor = 400.0

    private func ceiling(sidebar: CGFloat?, splitWidth: CGFloat = 1400) -> CGFloat? {
        InspectorCap.ceiling(
            splitWidth: splitWidth, sidebarWidth: sidebar,
            listFloor: listFloor, dividers: dividers, minimum: paneFloor
        )
    }

    @Test("What is left once the sidebar and the list have had theirs")
    func room() {
        #expect(ceiling(sidebar: 260) == 618)
    }

    @Test("A collapsed sidebar gives its room up")
    func collapsed() {
        #expect(ceiling(sidebar: 0) == 878)
    }

    /// A window too narrow for all three is a fight between the
    /// minimums, and not one a ceiling should join in on.
    @Test("Never below the pane's own floor")
    func floor() {
        #expect(ceiling(sidebar: 320, splitWidth: 700) == 400)
    }

    /// The case this exists for. Opening the window for the first time
    /// and clicking a pull request used to run this three times: once
    /// with nothing laid out, once with the sidebar standing at its
    /// minimum, and once with the width it was actually drawn at -- and
    /// each answer set a ceiling, which laid the panes out again.
    @Test("Nothing is answered until the panes have been laid out")
    func settles() {
        // The window is up but nothing has a width yet.
        #expect(ceiling(sidebar: nil, splitWidth: 0) == nil)
        // The split view has its width, the sidebar has not been drawn.
        #expect(ceiling(sidebar: nil) == nil)
        // Only now, with a real sidebar width, is there an answer.
        #expect(ceiling(sidebar: 260) != nil)
    }

    /// Standing the minimum in for a sidebar that has not been drawn is
    /// the bug, written out: two answers where there should be one, and
    /// they differ by exactly however much the sidebar was widened.
    @Test("A guessed sidebar would answer twice")
    func guessing() {
        let guessed = ceiling(sidebar: 200)
        let real = ceiling(sidebar: 260)
        #expect(guessed != real)
        #expect((guessed ?? 0) - (real ?? 0) == 60)
    }

    @Test("A list column with no width yet is not an answer either")
    func listNotLaidOut() {
        #expect(
            InspectorCap.ceiling(
                splitWidth: 1400, sidebarWidth: 260, listFloor: 0,
                dividers: dividers, minimum: paneFloor
            ) == nil
        )
    }
}
