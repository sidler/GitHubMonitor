import SwiftUI
import Testing

@testable import GitHubMonitorKit

/// Drawing a block of lines out with the pointer.
///
/// The rows say where they are rather than the drag working it out from
/// how far it has come: lines wrap, so the row under the pointer is not
/// the row the arithmetic says it is, and a block covering the wrong
/// lines is worse than no block at all.
@MainActor
@Suite("Dragging a block out of the gutter")
struct GutterDragTests {
    /// Ten rows, twenty points each, as a patch would lay them out.
    private func rows(_ drag: GutterDrag, wrapped: Set<Int> = []) {
        var y = 0.0
        for line in 10...19 {
            let tall = wrapped.contains(line) ? 40.0 : 20.0
            drag.report(CGRect(x: 0, y: y, width: 40, height: tall), for: line)
            y += tall
        }
    }

    @Test("A press with nowhere to go is one line")
    func press() {
        let drag = GutterDrag()
        rows(drag)
        drag.began(at: 12, side: .new)
        #expect(drag.range == 12...12)
        #expect(drag.isDragging)
    }

    @Test("Dragging down covers what it passed over")
    func downwards() {
        let drag = GutterDrag()
        rows(drag)
        drag.began(at: 10, side: .new)
        drag.moved(to: CGPoint(x: 20, y: 75))
        #expect(drag.range == 10...13)
    }

    /// The block is the lines it covers, not the order they were drawn
    /// in: dragging up from line 16 to line 12 is the same block as down
    /// from 12 to 16.
    @Test("Dragging upwards makes the same block")
    func upwards() {
        let drag = GutterDrag()
        rows(drag)
        drag.began(at: 16, side: .new)
        drag.moved(to: CGPoint(x: 20, y: 45))
        #expect(drag.range == 12...16)
    }

    /// A row that wrapped is twice as tall, and the arithmetic that
    /// counts rows by distance lands two lines out.
    @Test("A wrapped line is still one line")
    func wrapping() {
        let drag = GutterDrag()
        rows(drag, wrapped: [11])
        drag.began(at: 10, side: .new)
        // 20 for row 10, 40 for the wrapped 11, so 12 starts at 60.
        drag.moved(to: CGPoint(x: 20, y: 65))
        #expect(drag.range == 10...12)
    }

    /// Letting go past the end of the file should still make the block
    /// you drew, not collapse it to where the pointer happens to be.
    @Test("A pointer off the end leaves the block where it was")
    func offTheEnd() {
        let drag = GutterDrag()
        rows(drag)
        drag.began(at: 10, side: .new)
        drag.moved(to: CGPoint(x: 20, y: 75))
        drag.moved(to: CGPoint(x: 20, y: 9_000))
        #expect(drag.range == 10...13)
    }

    /// The rows report where they are when they are laid out, which is
    /// long before anybody presses anything -- and they do not report
    /// again on the press, because nothing about them has changed. A
    /// drag that only listened while it was running therefore heard
    /// nothing at all, and every drag came out one line long.
    @Test("What the rows said before the press is what the drag goes by")
    func reportedBeforeThePress() {
        let drag = GutterDrag()
        rows(drag)
        drag.began(at: 10, side: .new)
        drag.moved(to: CGPoint(x: 20, y: 55))
        #expect(drag.range == 10...12)
    }

    @Test("Letting go ends it")
    func ends() {
        let drag = GutterDrag()
        rows(drag)
        drag.began(at: 10, side: .new)
        drag.moved(to: CGPoint(x: 20, y: 75))
        drag.ended()
        #expect(drag.range == nil)
        #expect(!drag.isDragging)
    }
}
