import AppKit
import SwiftUI

/// The line above a file in a diff.
///
/// Its own view, and small enough to be built in a test, because the one
/// thing it has to promise cannot be read off the code: that every
/// header is the same height, whatever the file under it turns out to
/// be. The tick is the first thing in it and the row is centred, so a
/// constant height is a constant place to click -- and ticking a diff
/// off is forty clicks down one column, which only works if the column
/// is straight.
///
/// It was not. The row took its height from its tallest child, and which
/// children a file gets depends on the file: an added or removed file
/// has no gaps to open and loses the button that opens them, a file the
/// pull request cannot link to loses the one that goes to GitHub, and a
/// bare symbol is shorter than a button drawn round one.
enum DiffHeader {
    /// What every header in a diff is, and the only height any of them
    /// may be. Tall enough for a bordered button, which is the tallest
    /// thing a header carries.
    static let height: CGFloat = 34
    static let padding: CGFloat = 12
}

struct ChangedFileHeader: View {
    let file: ChangedFile
    let state: FileViewedState
    /// Nil where the diff is a reader: no tick, and no room kept for one.
    var tick: (() -> Void)?
    /// Whether the whole file is on screen rather than its hunks.
    var isWhole = false
    /// Nil where there is nothing between the hunks to go and get.
    var expand: (() -> Void)?
    /// Opens the file in the person's own editor. Nil where there is none
    /// to open it in.
    var edit: (() -> Void)?
    /// This file's diff on GitHub. Nil where the pull request cannot
    /// name it.
    var url: URL?

    /// The one that needs reading again is the only one drawn in a
    /// colour that asks for attention.
    private var tint: Color {
        switch state {
        case .unviewed: Ink.gray
        case .viewed: Ink.green
        case .dismissed: Ink.orange
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // The height is the row's, not its contents'. Measured:
            // the tallest thing a header carries wants 23 points and
            // the shortest 15, so without this a file that loses a
            // button loses eight points of header with it.
            row
                .padding(.horizontal, DiffHeader.padding)
                .frame(height: DiffHeader.height)

            Divider()
        }
        .background(.background)
    }

    /// The row's contents, unframed. Measured on its own in the tests:
    /// nothing in here may be taller than the row it goes into, or it
    /// would be drawn over the line below.
    var row: some View {
        HStack(spacing: 8) {
                if let tick {
                    Button(action: tick) {
                        Image(systemName: state.symbolName)
                            .foregroundStyle(tint)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .pointerStyle(.link)
                    .help(state.label)
                }

                Image(systemName: file.change.symbolName)
                    .foregroundStyle(.secondary)
                    .help(file.change.label)

                // The whole path here, where there is room for it: the
                // list beside it has to cut it down to the last two
                // parts.
                Text(file.path)
                    .font(.callout.weight(.medium))
                    .lineLimit(1)
                    .truncationMode(.head)
                    .textSelection(.enabled)

                if let expand {
                    Button(action: expand) {
                        Image(systemName: isWhole
                            ? "arrow.down.right.and.arrow.up.left"
                            : "arrow.up.left.and.arrow.down.right")
                    }
                    .buttonStyle(.accessoryBar)
                    .help(isWhole ? "Back to the changed lines" : "Show the whole file")
                }

                if let edit {
                    Button(action: edit) {
                        Image(systemName: "square.and.pencil")
                    }
                    .buttonStyle(.accessoryBar)
                    .help("Open in your editor (\u{2303}\u{2318}E for the line under the pointer)")
                }

                if let url {
                    Button { NSWorkspace.shared.open(url) } label: {
                        Image(systemName: "arrow.up.forward.square")
                    }
                    .buttonStyle(.accessoryBar)
                    .help("Open this file's diff on GitHub")
                }

                Spacer(minLength: 8)
        }
    }
}

/// The conversation's own header. No tick, no change symbol, no link to
/// a file's diff on GitHub: none of the three is about anything here,
/// and a checkbox beside it would offer to mark a conversation as read,
/// which is not a thing this app knows how to remember.
struct ConversationHeader: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            row
                .padding(.horizontal, DiffHeader.padding)
                .frame(height: DiffHeader.height)

            Divider()
        }
        .background(.background)
    }

    var row: some View {
        HStack(spacing: 8) {
            Image(systemName: "bubble.left.and.bubble.right")
                .foregroundStyle(.secondary)
            Text("Conversation")
                .font(.callout.weight(.medium))
            Text("about the pull request, not its lines")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
        }
    }
}
