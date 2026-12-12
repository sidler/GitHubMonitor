import AppKit
import SwiftUI
import Testing

@testable import GitHubMonitorKit

/// How far a conversation's band stands out from the code around it.
///
/// Measured in pixels rather than argued from opacity numbers. A tint is
/// a fraction of a colour over a background, and both ends of that sum
/// move with the appearance: the same 16% that is plainly visible on a
/// dark editor is a whisper on a white one. Twice now a band was chosen
/// by arithmetic and turned out pale on screen, which is what this is
/// here to stop.
@MainActor
@Suite("How far a conversation stands out from the code")
struct ThreadBandTests {
    private func thread(resolved: Bool = false, outdated: Bool = false) -> ReviewThread {
        ReviewThread(
            id: "t", path: "a.php", line: 31, side: .new,
            isResolved: resolved, isOutdated: outdated,
            comments: [IssueComment(
                id: "c", author: "mira", avatarURL: nil, createdAt: .now,
                body: "hab nicht ganz verstanden wieso das jetzt noch hier reingewandert ist"
            )]
        )
    }

    /// How far two colours sit apart, as a fraction of the longest
    /// distance there is.
    ///
    /// Across all three components rather than brightness alone. A green
    /// band and a grey one of the same lightness are not equally easy to
    /// find, and brightness is blind to exactly the difference that makes
    /// -- which is how a grey band passed a brightness floor and still
    /// read as nothing on screen.
    private func apart(_ one: NSColor, _ other: NSColor) -> CGFloat {
        guard let a = one.usingColorSpace(.sRGB), let b = other.usingColorSpace(.sRGB) else {
            return 0
        }
        let red = a.redComponent - b.redComponent
        let green = a.greenComponent - b.greenComponent
        let blue = a.blueComponent - b.blueComponent
        return (red * red + green * green + blue * blue).squareRoot() / 3.0.squareRoot()
    }

    /// What the screen would show: the editor background, the band under
    /// a conversation, and an added line of code for scale.
    private func sampled(
        _ thread: ReviewThread, appearance name: NSAppearance.Name
    ) -> (background: NSColor, band: NSColor, added: NSColor, strongest: NSColor) {
        let width: CGFloat = 600
        let above: CGFloat = 20
        let shown = ZStack {
            Color(nsColor: .textBackgroundColor)
            VStack(spacing: 0) {
                Color.clear.frame(height: above)
                ReviewThreadView(thread: thread)
                DiffLineKind.added.background.frame(height: above)
            }
        }
        let view = NSHostingView(rootView: shown)
        view.appearance = NSAppearance(named: name)
        view.frame = CGRect(x: 0, y: 0, width: width, height: 220)
        view.layoutSubtreeIfNeeded()

        var read: [NSColor] = []
        var strongest = NSColor.black
        NSAppearance(named: name)?.performAsCurrentDrawingAppearance {
            guard let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
            view.cacheDisplay(in: view.bounds, to: rep)
            // Well to the right of the prose, so what is sampled is the
            // card itself rather than a letter sitting on it -- and far
            // enough from the edge to clear both the inset the card is
            // held off by and the arc of its rounded corner.
            //
            // In pixels, which is what the bitmap is read in -- twice the
            // points on a Retina screen and the same on most others. Read
            // in points, this sampled the right places only on a plain
            // screen, and on a Retina one it measured empty space above
            // the card and reported a conversation nobody could see.
            let scale = CGFloat(rep.pixelsWide) / width
            func pixel(_ points: CGFloat) -> Int { Int(points * scale) }
            let x = pixel(width - ReviewThreadView.inset - ReviewThreadView.radius - 6)
            let height = view.bounds.height
            read = [
                rep.colorAt(x: x, y: pixel(6)),
                rep.colorAt(x: x, y: pixel(above + 8)),
                // The added line is the last thing in the stack, so it
                // ends where the view does.
                rep.colorAt(x: x, y: pixel(height - 6)),
            ].map { $0 ?? .black }
            // The strongest thing anywhere down the conversation: its
            // edge, if it has one, and otherwise its band. What makes a
            // row findable while scrolling past it is its loudest pixel,
            // not its average.
            strongest = (pixel(above - 2)...pixel(above + 30))
                .compactMap { rep.colorAt(x: x, y: $0) }
                .max { self.apart($0, read[0]) < self.apart($1, read[0]) } ?? read[1]
        }
        return (read[0], read[1], read[2], strongest)
    }

    /// A settled conversation is the quietest of the three, so it is the
    /// one the floor has to hold for.
    ///
    /// Measured against an added line because that is the thing it has to
    /// compete with: a diff is mostly green and red bands, and a remark
    /// has to be findable among hundreds of them while the page is
    /// moving. A changed line only has to be told apart from the line
    /// above it, which is a far easier job -- so matching it is not
    /// enough, and the first attempt at this band matched it and still
    /// read as nothing.
    @Test("A settled conversation is louder than the code it interrupts")
    func settled() {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            let got = sampled(thread(resolved: true), appearance: name)
            let loudest = apart(got.strongest, got.background)
            let added = apart(got.added, got.background)
            let said = "\(name.rawValue): the conversation's loudest pixel is "
                + "\(loudest) from the background, an added line \(added)"
            #expect(loudest >= added * 3, Comment(rawValue: said))
        }
    }

    /// Open, the band drops to a seventh of its strength: what makes a
    /// single shut line findable makes four paragraphs a wash nobody can
    /// read. The finding is then the rules bracketing the conversation,
    /// and this is what says they are still doing it -- take them away
    /// and an open thread goes as quiet as the wash that replaced them.
    @Test("An open conversation is as easy to find as a shut one")
    func open() {
        for name in [NSAppearance.Name.aqua, .darkAqua] {
            // Outdated rather than resolved, because that is the one the
            // fold leaves open while still drawing a header.
            let got = sampled(thread(outdated: true), appearance: name)
            let loudest = apart(got.strongest, got.background)
            let added = apart(got.added, got.background)
            let said = "\(name.rawValue): the conversation's loudest pixel is "
                + "\(loudest) from the background, an added line \(added)"
            #expect(loudest >= added * 3, Comment(rawValue: said))
        }
    }
}
