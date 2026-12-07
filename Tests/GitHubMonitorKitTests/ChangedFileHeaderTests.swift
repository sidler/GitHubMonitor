import AppKit
import SwiftUI
import Testing

@testable import GitHubMonitorKit

/// Every file's header is the same height, whatever the file is.
///
/// Measured rather than argued: the row used to take its height from its
/// tallest child, and which children a file gets depends on the file --
/// an added or removed file has no gaps to open and loses the button
/// that opens them, a file the pull request cannot name loses the one
/// that goes to GitHub, and a bare symbol is shorter than a button drawn
/// round one. The tick sits first in that row, so a row whose height
/// moves is a checkbox that moves, and ticking a diff off is forty
/// clicks down one column.
@MainActor
@Suite("The height of a file's header")
struct ChangedFileHeaderTests {
    private func file(
        _ path: String, change: ChangedFile.Change = .modified, blob: String? = "sha", patch: String? = "@@"
    ) -> ChangedFile {
        ChangedFile(
            path: path, additions: 1, deletions: 1, change: change, patch: patch, blob: blob
        )
    }

    /// The header as drawn, at a width a window really has.
    private func height(of header: some View, width: CGFloat) -> CGFloat {
        let view = NSHostingView(rootView: AnyView(header.frame(width: width)))
        return view.fittingSize.height
    }

    /// The combinations a real diff produces: every kind of change, with
    /// and without each of the two buttons, and paths from eight
    /// characters to a hundred and twenty.
    private var everyHeader: [(what: String, view: AnyView)] {
        let long = "core/module_integrated_bia_pra/tests/Unit/View/ModelAction/Action/"
            + "ListEmergencyPlanOfIntegratedBiaPraModelActionTest.php"
        let url = URL(string: "https://github.com/a/b/pull/1/files#diff-1")!
        return [
            ("added, no buttons", AnyView(ChangedFileHeader(
                file: file("a.php", change: .added), state: .unviewed, tick: {}
            ))),
            ("modified, both buttons", AnyView(ChangedFileHeader(
                file: file("a.php"), state: .viewed, tick: {}, expand: {}, url: url
            ))),
            ("removed, link only", AnyView(ChangedFileHeader(
                file: file("a.php", change: .removed), state: .dismissed, tick: {}, url: url
            ))),
            ("modified, expand only", AnyView(ChangedFileHeader(
                file: file("a.php"), state: .unviewed, tick: {}, expand: {}
            ))),
            ("a long path, both buttons", AnyView(ChangedFileHeader(
                file: file(long), state: .unviewed, tick: {}, expand: {}, url: url
            ))),
            ("a long path, no buttons", AnyView(ChangedFileHeader(
                file: file(long), state: .viewed, tick: {}
            ))),
            ("a short path", AnyView(ChangedFileHeader(
                file: file("a.php"), state: .unviewed, tick: {}
            ))),
            ("no tick at all, a reader's diff", AnyView(ChangedFileHeader(
                file: file("a.php"), state: .unviewed, url: url
            ))),
            ("the conversation", AnyView(ConversationHeader())),
        ]
    }

    /// Three widths, because the window is resizable and a path that
    /// fits at 1200 points is truncated at 420.
    @Test("Every header is the same height, at every width")
    func sameHeight() {
        for width in [420.0, 760.0, 1200.0] {
            let measured = everyHeader.map { (what: $0.what, height: height(of: $0.view, width: width)) }
            let first = measured[0].height
            for one in measured {
                let said = "at \(Int(width)) points, \"\(one.what)\" came out "
                    + "\(one.height) and \"\(measured[0].what)\" \(first)"
                #expect(one.height == first, Comment(rawValue: said))
            }
        }
    }

    /// The height is only half of it. A frame gives a view its size; it
    /// does not stop a child asking for more, and a child that asks for
    /// more is drawn past the line below -- which is the jump you see
    /// even while the layout insists the row never moved. Measured
    /// unframed, because framed every one of these reads 34.
    @Test("Nothing inside a header is taller than the header")
    func nothingOverflows() {
        let link = URL(string: "https://github.com/a/b")!
        let rows: [(String, AnyView)] = [
            ("added, no buttons", AnyView(ChangedFileHeader(
                file: file("a.php", change: .added), state: .unviewed, tick: {}
            ).row)),
            ("modified, both buttons", AnyView(ChangedFileHeader(
                file: file("a.php"), state: .viewed, tick: {}, expand: {}, url: link
            ).row)),
            ("removed, link only", AnyView(ChangedFileHeader(
                file: file("a.php", change: .removed), state: .dismissed, tick: {}, url: link
            ).row)),
            ("the conversation", AnyView(ConversationHeader().row)),
        ]
        for (what, row) in rows {
            let tall = height(of: row, width: 760)
            let said = "\(what) wants \(tall) points in a \(DiffHeader.height)-point row"
            #expect(tall <= DiffHeader.height, Comment(rawValue: said))
        }
    }

    /// The number the whole thing is pinned to, so a change to it is a
    /// change somebody made on purpose.
    @Test("A header is the row plus its divider and nothing else")
    func pinned() {
        let measured = height(of: everyHeader[1].view, width: 760)
        // The divider under it is a point tall at most.
        #expect(measured >= DiffHeader.height)
        #expect(measured <= DiffHeader.height + 2)
    }
}
