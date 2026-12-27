import AppKit
import Testing

@testable import GitHubMonitorKit

/// The word under the pointer, found by laying the line out again.
@Suite("The word under the pointer")
@MainActor
struct DiffPointerTests {
    private let size = 12.0
    private var advance: CGFloat {
        NSFont.monospacedSystemFont(ofSize: size, weight: .regular).maximumAdvancement.width
    }

    private func line(_ source: String, width: CGFloat = 1_000) -> DiffPointer.Line {
        DiffPointer.Line(
            landing: DiffLanding(path: "a"), source: source, width: width, fontSize: size
        )
    }

    @Test("By the column of a line that fits")
    func column() {
        let found = DiffPointer.character(
            at: CGPoint(x: advance * 5.5, y: 7), in: line("let total = 3")
        )
        #expect(found == 5)
    }

    @Test("In the second row of one that wraps")
    func wrapped() {
        let source = "first second"
        let found = DiffPointer.character(
            at: CGPoint(x: advance * 1.5, y: 22), in: line(source, width: advance * 8)
        )
        #expect(found == 7)
    }

    @Test("Nothing past the end of a line")
    func past() {
        #expect(DiffPointer.character(at: CGPoint(x: 600, y: 7), in: line("short")) == nil)
        #expect(DiffPointer.character(at: .zero, in: line("")) == nil)
    }

    @Test("The hand shows over a name while Command alone is held")
    func aims() {
        let pointer = DiffPointer()
        pointer.moved(to: line("total = 3"), at: CGPoint(x: advance * 1.5, y: 7))
        pointer.aim(with: .command)
        #expect(pointer.isAiming)
        pointer.aim(with: [.command, .shift])
        #expect(!pointer.isAiming)
        pointer.moved(to: line("total = 3"), at: CGPoint(x: advance * 6.5, y: 7))
        pointer.aim(with: .command)
        #expect(!pointer.isAiming)
    }

    @Test("A jump holds its place while the mouse rests")
    func parked() {
        let pointer = DiffPointer()
        let landing = DiffLanding(path: "b", line: DiffSpot(side: .new, number: 9))
        pointer.arrived(at: landing)
        // The lines moved under a mouse that did not.
        pointer.moved(to: line("x"), at: .zero)
        #expect(pointer.landing == landing)
    }
}
