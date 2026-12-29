import SwiftUI

/// Who wrote each line of one file of a diff, for the column beside it.
///
/// What stands in the new file is asked of the new file, so a line this
/// pull request wrote names the commit that did. A line it takes out is
/// asked of the old one, where it still is.
@MainActor
struct FileBlame {
    /// The file as it is on the right, and on the left. Nil where it is
    /// not there, or the commit is not known yet.
    let new: FileAtCommit?
    let old: FileAtCommit?
    let origins: (FileAtCommit) -> LineOriginsState?
    let load: (FileAtCommit) -> Void
    /// Shows all there is to know about one line's commit.
    let show: (_ file: FileAtCommit, _ line: DiffSpot) -> Void

    static let width: CGFloat = 148

    /// The column's width beside a patch, nothing where it is off.
    static func margin(_ blame: FileBlame?) -> CGFloat { blame == nil ? 0 : width }

    func file(_ side: ReviewThread.Side) -> FileAtCommit? { side == .new ? new : old }

    func origin(of spot: DiffSpot?) -> LineOrigin? {
        guard let spot, let file = file(spot.side) else { return nil }
        return origins(file)?.origin(of: spot.number)
    }

    func state(_ side: ReviewThread.Side) -> LineOriginsState? { file(side).flatMap(origins) }
}

/// One line's place in the column.
///
/// Named only where the commit changes: the same name down thirty lines
/// says less than the one line where it stops being the same.
struct BlameCell: View {
    let blame: FileBlame
    let line: DiffSpot?
    /// The line drawn above this one.
    var above: DiffSpot?

    var body: some View {
        if let line, let file = blame.file(line.side), let origin = blame.origin(of: line) {
            Button { blame.show(file, line) } label: {
                HStack(spacing: 6) {
                    if blame.origin(of: above)?.abbreviated != origin.abbreviated {
                        Text(verbatim: origin.author)
                            .truncationMode(.tail)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Text(verbatim: RelativeTime.string(for: origin.date)).layoutPriority(1)
                    } else {
                        Spacer(minLength: 0)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
                .padding(.leading, 12)
                .padding(.trailing, 4)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .pointerStyle(.link)
            .help(Self.words(for: origin))
            .accessibilityLabel("\(origin.author), \(RelativeTime.string(for: origin.date)), \(origin.headline)")
        }
    }

    static func words(for origin: LineOrigin) -> String {
        var words = "\(origin.headline)\n\(origin.author), \(RelativeTime.absolute(origin.date)) \u{00B7} \(origin.abbreviated)"
        if let pull = origin.pullRequest { words += "\n#\(pull.number) \(pull.title)" }
        return words
    }
}

extension View {
    /// The column's cell, in the margin to the left of a row.
    func blamed(_ blame: FileBlame?, _ line: DiffSpot?, above: DiffSpot?) -> some View {
        overlay(alignment: .topLeading) {
            if let blame {
                BlameCell(blame: blame, line: line, above: above)
                    .frame(width: FileBlame.width)
                    .offset(x: -FileBlame.width)
            }
        }
    }

    /// Keeps the margin free beside a patch, and asks for what goes there
    /// once the patch is on screen. One view whether the column is on or
    /// off, so that what was opened in the patch stays open.
    func blameMargin(_ blame: FileBlame?, patch: String) -> some View {
        padding(.leading, FileBlame.margin(blame))
            .overlay(alignment: .topLeading) {
                if let blame { BlameStatus(blame: blame) }
            }
            .task(id: [blame?.new, blame?.old]) {
                guard let blame else { return }
                if let new = blame.new { blame.load(new) }
                // A second request, and only for the lines taken out.
                if let old = blame.old,
                    DiffCache.shared.numbers(of: patch).contains(where: { $0.old != nil && $0.new == nil })
                {
                    blame.load(old)
                }
            }
    }
}

/// What the column says while there is nothing in it.
private struct BlameStatus: View {
    let blame: FileBlame

    var body: some View {
        Group {
            switch blame.state(blame.new == nil ? .old : .new) {
            case .loading(let stage):
                HStack(alignment: .firstTextBaseline, spacing: 4) {
                    ProgressView().controlSize(.mini)
                    if let stage { Text(stage.words).foregroundStyle(.secondary) }
                }
            case .failed(let why):
                Text("No history").foregroundStyle(Ink.orange).help(why)
            case .loaded, nil: EmptyView()
            }
        }
        .font(.caption)
        .padding(.leading, 12)
        .frame(width: FileBlame.width, alignment: .leading)
    }
}
