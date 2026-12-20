import AppKit
import SwiftUI

/// Source, painted.
///
/// One `Text` built from an `AttributedString` rather than a row of views per
/// token: a run of coloured `Text`s laid out in an `HStack` cannot wrap, and
/// the layout cost of a few hundred of them is real. This way the whole block
/// is a single piece of text that happens to carry colour.
struct CodeText: View {
    let source: String
    let language: CodeLanguage?
    /// Whether the line above this one left a block comment open. A diff is
    /// painted a line at a time, and without this the second line of a
    /// docblock is read as code.
    var insideComment: Bool = false
    var font: Font = .caption.monospaced()
    /// Stretches of this line that are not in the line it replaced, or that
    /// replaced it. Drawn bold and on a stronger band.
    var emphasis: [ChangedRange] = []
    /// The band those stretches sit on, which is the row's own colour at
    /// greater strength. Clear leaves them bold and nothing more.
    var emphasisTint: Color = .clear
    /// Matches of the diff's search, and the one it is showing. Drawn
    /// over everything else: they are what was just asked for.
    var found: [ChangedRange] = []
    var current: ChangedRange?

    var body: some View {
        // Read here, in the body, so a change of scheme repaints the line.
        Text(PaintedCode.shared.text(for: self, in: SyntaxSchemeChoice.shared.scheme))
            .font(font)
            .textSelection(.enabled)
            // Wrapped rather than scrolled sideways. A line too long for
            // the column is read by letting it run on, not by dragging the
            // whole file under it; and in two columns, where each side has
            // half a window, most lines are too long.
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    fileprivate func attributed(in scheme: SyntaxScheme) -> AttributedString {
        var result = AttributedString()
        let painted = SyntaxHighlighter.tokens(
            source, language: language, insideComment: insideComment
        )
        for token in painted {
            var piece = AttributedString(token.text)
            piece.foregroundColor = token.kind.tint(in: scheme)
            result += piece
        }
        return marked(result)
    }

    /// Applies the changed stretches over the syntax colours.
    ///
    /// Over rather than instead: the word that changed is still code, and
    /// losing its colour to say it changed trades one thing the reader
    /// needs for another. Weight and ground are free -- the highlighter
    /// sets neither.
    ///
    /// Offsets are in characters, which is what the comparison counts in;
    /// `AttributedString` indexes the same way, so the two agree even where
    /// a line holds characters that are several bytes long.
    private func marked(_ text: AttributedString) -> AttributedString {
        guard !emphasis.isEmpty || !found.isEmpty else { return text }
        var result = text
        let count = result.characters.count

        func span(_ range: ChangedRange) -> Range<AttributedString.Index>? {
            let start = max(0, min(range.location, count))
            let end = max(start, min(range.end, count))
            guard start < end else { return nil }
            return result.index(result.startIndex, offsetByCharacters: start)
                ..< result.index(result.startIndex, offsetByCharacters: end)
        }

        for range in emphasis {
            guard let span = span(range) else { continue }
            result[span].inlinePresentationIntent = .stronglyEmphasized
            if emphasisTint != .clear {
                result[span].backgroundColor = emphasisTint
            }
        }
        for range in found {
            guard let span = span(range) else { continue }
            result[span].backgroundColor = FindInk.match
        }
        if let current, let span = span(current) {
            result[span].backgroundColor = FindInk.current
            result[span].foregroundColor = FindInk.currentText
        }
        return result
    }
}

extension CodeToken.Kind {
    /// The hues the system palette uses, at a weight that can be read.
    ///
    /// Not `.red`, `.teal` and the rest themselves: those are tuned to
    /// stand out on a control, not to be read as small text, and measured
    /// against a white page in light mode they came in at 2.2 to 1 for a
    /// type and 2.3 for a variable -- against a diff's own tinted band,
    /// worse. Four and a half to one is where small text stops being work,
    /// so each hue was darkened in light mode and lightened in dark until
    /// it cleared that against both of the bands it is ever drawn on --
    /// the red one is the harder of the two in light mode, the green one
    /// in dark, so neither alone was enough to tune against.
    /// The hues are the system's; only the weight has moved.
    ///
    /// Comments stay grey rather than the green an editor would use: in a
    /// pane this narrow the point is to let the eye skip them -- but a
    /// grey that is still readable, since skipping is the reader's choice
    /// and not the pane's.
    func tint(in scheme: SyntaxScheme) -> Color {
        switch scheme {
        case .standard: standard
        case .github: github
        case .xcode: xcode
        case .calm: calm
        }
    }

    /// Close to GitHub's light and dark default, each colour walked along
    /// its own brightness until it clears four and a half to one on every
    /// ground `ContrastTests` measures. Types and variables share orange
    /// there, as they do on GitHub.
    private var github: Color {
        switch self {
        case .plain: Color(nsColor: .labelColor)
        case .comment: Ink.pair(light: 0x59_60_68, dark: 0xA4_AB_B3)
        case .string: Ink.pair(light: 0x0A_30_69, dark: 0xA5_D6_FF)
        case .number: Ink.pair(light: 0x05_50_AE, dark: 0x79_C0_FF)
        case .keyword: Ink.pair(light: 0xB7_1E_29, dark: 0xFF_87_7E)
        case .type, .variable: Ink.pair(light: 0x95_38_00, dark: 0xFF_A6_57)
        case .tag: Ink.pair(light: 0x11_63_29, dark: 0x7E_E7_87)
        case .function: Ink.pair(light: 0x70_45_BF, dark: 0xD2_A8_FF)
        }
    }

    /// Close to Xcode's Default (Light) and Default (Dark), walked the same way.
    private var xcode: Color {
        switch self {
        case .plain: Color(nsColor: .labelColor)
        case .comment: Ink.pair(light: 0x52_60_6B, dark: 0xA2_AA_B2)
        case .string: Ink.pair(light: 0xB8_18_15, dark: 0xFD_87_7C)
        case .number: Ink.pair(light: 0x1C_00_CF, dark: 0xD0_BF_69)
        case .keyword, .tag: Ink.pair(light: 0x9B_23_93, dark: 0xFD_82_B7)
        case .type: Ink.pair(light: 0x0B_4F_79, dark: 0x5D_D8_FF)
        case .function: Ink.pair(light: 0x2F_67_6D, dark: 0x67_B7_A4)
        case .variable: Ink.pair(light: 0x0E_62_97, dark: 0x65_B3_CC)
        }
    }

    /// Three marks and the rest as text, for a diff where the change is
    /// the thing to read and the code's grammar is not.
    private var calm: Color {
        switch self {
        case .comment: Ink.gray
        case .string: Ink.green
        case .keyword, .tag: Ink.blue
        case .plain, .number, .type, .variable, .function: Color(nsColor: .labelColor)
        }
    }

    private var standard: Color {
        switch self {
        case .plain: Color(nsColor: .labelColor)
        // Grey, but a grey that can be read: the system's secondary label
        // came in at 3.3 to one over the band behind a removed line, and a
        // comment is often the line explaining what the change is for.
        case .comment: Ink.gray
        case .string: Ink.red
        case .number: Ink.blue
        case .keyword: Ink.purple
        // Teal, which is far enough from the purple of the keywords beside
        // it that a signature reads as words and types rather than as one
        // coloured run.
        case .type: Ink.teal
        case .tag: Ink.purple
        // Orange and indigo are what is left that reads in both themes
        // without colliding with the four above: a variable is not a
        // string, a number, a keyword or a type, and in PHP it is the word
        // the eye follows down the column.
        case .variable: Ink.orange
        case .function: Ink.indigo
        }
    }
}


/// Lines already painted.
///
/// Building the `AttributedString` means scanning the line character by
/// character and appending a piece per token, and SwiftUI runs `body`
/// again on every frame of a scroll -- measured at five and a half
/// milliseconds for a screenful of a large PHP diff, a third of a frame
/// spent re-deriving something that had not changed.
///
/// Two generations rather than a queue with a least-recently-used order:
/// keeping that order means finding the entry on every hit, and finding it
/// means comparing whole lines. Here a hit is one lookup. When the new
/// generation fills, it becomes the old one and a fresh one starts, so
/// nothing is held for more than two turns and nothing has to be swept.
@MainActor
final class PaintedCode {
    static let shared = PaintedCode()

    /// What the painting depends on, and nothing else: the same line in the
    /// same language with the same stretches marked is the same picture,
    /// whatever row it is drawn in. The font is applied outside.
    private struct Key: Hashable {
        let source: String
        let language: CodeLanguage?
        let insideComment: Bool
        let emphasis: [ChangedRange]
        let tint: Color
        let found: [ChangedRange]
        let current: ChangedRange?
        let scheme: SyntaxScheme
    }

    /// How many lines are held before the generation rolls.
    ///
    /// Memory, not a feeling: a painted line measured at **4.4 KB** --
    /// `AttributedString` keeps its runs, which for a seventy-character
    /// line of code is some sixty bytes a character. The two generations
    /// mean the cache holds between this many lines and twice it, so
    /// four thousand is a footprint oscillating between eighteen and
    /// thirty-four megabytes. It was 2.6 KB and eleven to twenty-one
    /// when the figure was last taken; `PaintedCodeTests` measures it.
    ///
    /// Two thousand was too few for what the app now does. One file of a
    /// large review does not fit in it -- the note on `lines` in the
    /// patch view says so -- and since this is one cache for every tab,
    /// a second review open beside the first rolled the generation and
    /// the lines scrolled past were painted again at five and a half
    /// milliseconds a screenful, against a frame of eight.
    ///
    /// Four thousand holds two reviews the size of the largest measured
    /// here (1631 lines of patch across 55 files) with room over. It is
    /// not raised further because the next doubling buys a third review
    /// and costs another twenty megabytes; `PaintedCodeTests` holds the
    /// per-line figure this is reasoned from.
    let limit = 4096
    private var fresh: [Key: AttributedString] = [:]
    private var stale: [Key: AttributedString] = [:]

    func text(for code: CodeText, in scheme: SyntaxScheme = .standard) -> AttributedString {
        let key = Key(
            source: code.source, language: code.language,
            insideComment: code.insideComment,
            emphasis: code.emphasis, tint: code.emphasisTint,
            found: code.found, current: code.current, scheme: scheme
        )
        if let known = fresh[key] { return known }
        if let known = stale[key] {
            fresh[key] = known
            return known
        }

        let painted = code.attributed(in: scheme)
        if fresh.count >= limit {
            stale = fresh
            fresh = [:]
        }
        fresh[key] = painted
        return painted
    }

    /// For the tests, and for anything that wants the measurement cold.
    func forget() {
        fresh.removeAll()
        stale.removeAll()
    }

    var count: Int { fresh.count + stale.count }
}
