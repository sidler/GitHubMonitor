import SwiftUI

/// The symbol and colour a file is drawn with in the tree, by its kind.
///
/// Symbols rather than logos: SF Symbols has no PHP or TypeScript mark,
/// and a symbol per kind -- code, data, configuration, prose, picture,
/// test -- tinted per language is what Xcode's navigator does. The colour
/// tells languages apart; the shape tells kinds apart.
struct FileIcon: Equatable {
    let symbol: String
    let color: Color

    static let code = "chevron.left.forwardslash.chevron.right"
    static let markup = "chevron.left.slash.chevron.right"

    static func of(_ path: String) -> FileIcon {
        let original = (path as NSString).lastPathComponent
        let name = original.lowercased()
        let ext = (name as NSString).pathExtension

        // A test is a test whatever it is written in, and the one kind of
        // file a reviewer looks for by kind rather than by name. "Test."
        // in its own case, so "latest.json" is not one.
        if original.contains("Test.") || original.contains("Tests.")
            || [".test.", ".spec.", "_test.", "-test."].contains(where: name.contains)
            || name.hasPrefix("test_") {
            return FileIcon(symbol: "testtube.2", color: .teal)
        }
        switch ext {
        case "md", "markdown", "mdx", "rst":
            return FileIcon(symbol: "doc.richtext", color: .blue)
        case "png", "jpg", "jpeg", "gif", "webp", "ico", "bmp", "tiff", "heic", "svg":
            return FileIcon(symbol: "photo", color: .pink)
        case "lock":
            return FileIcon(symbol: "lock", color: .gray)
        case "env", "ini", "toml", "neon", "conf", "cfg", "properties", "dist", "editorconfig":
            return FileIcon(symbol: "gearshape", color: .gray)
        case "csv", "tsv", "xlsx":
            return FileIcon(symbol: "tablecells", color: .green)
        case "txt", "log":
            return FileIcon(symbol: "doc.plaintext", color: .gray)
        case "pdf":
            return FileIcon(symbol: "doc.richtext", color: .red)
        default:
            break
        }
        if name == "composer.json" || name == "package.json" {
            return FileIcon(symbol: "shippingbox", color: .brown)
        }
        if name.hasPrefix("dockerfile") || name == "makefile" || name.hasPrefix(".git") {
            return FileIcon(symbol: "gearshape", color: .gray)
        }

        switch CodeLanguage.forFile(path) {
        case .php: return FileIcon(symbol: code, color: .indigo)
        case .javascript: return FileIcon(symbol: code, color: .yellow)
        case .typescript: return FileIcon(symbol: code, color: .blue)
        case .css: return FileIcon(symbol: "paintbrush", color: .pink)
        case .json: return FileIcon(symbol: "curlybraces", color: .orange)
        case .yaml: return FileIcon(symbol: "gearshape", color: .orange)
        case .xml: return FileIcon(symbol: markup, color: .orange)
        case .html: return FileIcon(symbol: markup, color: .red)
        case .twig: return FileIcon(symbol: markup, color: .green)
        case .python: return FileIcon(symbol: code, color: .cyan)
        case .java: return FileIcon(symbol: code, color: .red)
        case .csharp: return FileIcon(symbol: code, color: .purple)
        case .cpp: return FileIcon(symbol: code, color: .blue)
        case .go: return FileIcon(symbol: code, color: .cyan)
        case .rust: return FileIcon(symbol: code, color: .brown)
        case .swift: return FileIcon(symbol: "swift", color: .orange)
        case .kotlin: return FileIcon(symbol: code, color: .purple)
        case .ruby: return FileIcon(symbol: code, color: .red)
        case .sql: return FileIcon(symbol: "cylinder", color: .teal)
        case .shell: return FileIcon(symbol: "terminal", color: .gray)
        case nil: return FileIcon(symbol: "doc", color: .gray)
        }
    }
}

/// Hairlines down the levels above a tree row, one under each ancestor's
/// triangle, so a file six levels down can be followed back up.
struct IndentGuides: View {
    let depth: Int
    let step: CGFloat
    /// Where under a triangle the line runs: the middle of the glyph,
    /// which sits at the leading edge of its column.
    let offset: CGFloat

    var body: some View {
        Canvas { context, size in
            for level in 0..<depth {
                let x = (CGFloat(level) * step + offset).rounded() + 0.5
                context.fill(
                    Path(CGRect(x: x - 0.5, y: 0, width: 1, height: size.height)),
                    with: .color(Color(nsColor: .separatorColor))
                )
            }
        }
        // Wide enough for the last line, which a canvas would clip.
        .frame(width: CGFloat(depth) * step + offset + 1)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
