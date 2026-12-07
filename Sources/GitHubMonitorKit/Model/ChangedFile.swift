import CryptoKit
import Foundation

/// One file a pull request touches.
public struct ChangedFile: Identifiable, Hashable, Sendable {
    public enum Change: String, Hashable, Sendable {
        case added
        case modified
        case removed
        case renamed
        case other

        public init(apiValue: String?) {
            switch apiValue {
            case "added", "copied": self = .added
            case "modified", "changed": self = .modified
            case "removed": self = .removed
            case "renamed": self = .renamed
            default: self = .other
            }
        }

        public var symbolName: String {
            switch self {
            case .added: "plus.circle"
            case .modified: "pencil.circle"
            case .removed: "minus.circle"
            case .renamed: "arrow.right.circle"
            case .other: "circle"
            }
        }

        public var label: String {
            switch self {
            case .added: "Added"
            case .modified: "Modified"
            case .removed: "Removed"
            case .renamed: "Renamed"
            case .other: "Changed"
            }
        }
    }

    /// The one entry in the tree that is not a file: what was said
    /// about the pull request rather than about a line of it.
    ///
    /// A `ChangedFile` so that the tree, the pager and the arrow keys
    /// reach it without learning a second kind of thing -- the diff
    /// column is the only place that has to tell it apart, and it does
    /// so by this one path.
    ///
    /// The path begins with a character no file name may contain, so
    /// nothing a repository holds can collide with it.
    public static let conversationPath = "\u{0}conversation"

    public static let conversation = ChangedFile(
        path: conversationPath, additions: 0, deletions: 0, change: .other,
        patch: nil, blob: nil
    )

    public var isConversation: Bool { path == Self.conversationPath }

    public var id: String { path }
    public let path: String
    public let additions: Int
    public let deletions: Int
    public let change: Change
    /// Absent for a binary file, and for one GitHub judged too large to send.
    public let patch: String?
    /// The file's blob as it stands in the pull request's head commit.
    ///
    /// It arrives with the patch and used to be thrown away. It is what
    /// the whole file can be fetched by -- a blob is named by its own
    /// contents, so no commit and no path are needed, and a rename does
    /// not confuse it.
    public let blob: String?

    /// What the file was called before this pull request moved it, where
    /// it moved one.
    ///
    /// Kept because GitHub files a conversation under the name the side it
    /// hangs on knows: a remark on a removed line of a renamed file comes
    /// back under the old path, and the diff is drawn under the new one.
    /// See `ReviewThreadPlacement.underCurrentNames`.
    public let previousPath: String?

    public init(
        path: String,
        additions: Int,
        deletions: Int,
        change: Change,
        patch: String?,
        blob: String? = nil,
        previousPath: String? = nil
    ) {
        self.path = path
        self.additions = additions
        self.deletions = deletions
        self.change = change
        self.patch = patch
        self.blob = blob
        self.previousPath = previousPath
    }

    /// Whether there is unchanged code around the patch worth asking for.
    ///
    /// A file that was added is all additions and one that was deleted is
    /// all removals: neither has a line that stayed the same, so there is
    /// nothing between the hunks to go and get. And without a blob there
    /// is nowhere to get it from.
    public var canExpand: Bool {
        guard blob != nil, patch != nil else { return false }
        switch change {
        case .added, .removed: return false
        default: return true
        }
    }

    public var changedLines: Int { additions + deletions }

    /// The file's own place in the pull request's diff on GitHub, which
    /// anchors on the SHA-256 of the path.
    public func url(pullRequest: URL) -> URL? {
        let digest = SHA256.hash(data: Data(path.utf8))
            .map { String(format: "%02x", $0) }
            .joined()
        return URL(string: pullRequest.absoluteString + "/files#diff-\(digest)")
    }

    /// The language the patch is written in, for colouring it.
    public var language: CodeLanguage? { CodeLanguage.forFile(path) }

    /// The part of the path worth reading in a narrow pane: the name, and the
    /// directory above it where there is one.
    public var shortPath: String {
        let parts = path.split(separator: "/")
        guard parts.count > 1 else { return path }
        return parts.suffix(2).joined(separator: "/")
    }
}

/// Lifecycle of the file list, which is fetched beside the rest of a detail.
public enum ChangedFilesState: Equatable, Sendable {
    case loading
    case loaded([ChangedFile])
    case failed(String)
}

/// Whether this person has ticked a file off while reviewing.
///
/// GitHub's own three answers, not two. `dismissed` is the one worth
/// keeping apart: it means the file was ticked and has changed since, so
/// the tick was taken back. "Looked at, but not at this" is a different
/// thing from "not looked at", and it is the one a reviewer most needs to
/// see.
public enum FileViewedState: String, Hashable, Sendable {
    case unviewed
    case viewed
    case dismissed

    public init(apiValue: String?) {
        switch apiValue {
        case "VIEWED": self = .viewed
        case "DISMISSED": self = .dismissed
        default: self = .unviewed
        }
    }

    /// Whether the patch is folded away. Only a plain tick folds it: a
    /// dismissed file is exactly the one to read again.
    public var isFolded: Bool { self == .viewed }

    public var label: String {
        switch self {
        case .unviewed: "Not viewed"
        case .viewed: "Viewed"
        case .dismissed: "Changed since you viewed it"
        }
    }

    public var symbolName: String {
        switch self {
        case .unviewed: "square"
        case .viewed: "checkmark.square.fill"
        case .dismissed: "exclamationmark.square"
        }
    }
}

/// Where the diff goes next when a file is ticked off.
///
/// Folding a file takes height out of the column above where the reader is
/// looking, so the offset that was the start of the following file becomes
/// somewhere in the middle of it. Landing mid-patch is worse than not
/// folding at all: the lines above are gone from view and nothing says they
/// were skipped. The cure is to say where to land rather than let the
/// shrinking layout decide.
public enum DiffNavigation {
    /// The file after `path`, or nil if it is the last one.
    ///
    /// The next file as listed, not the next unviewed one. Skipping ahead
    /// over files already ticked would be a second guess about where the
    /// reader wants to be, and one they did not ask for.
    public static func file(after path: String, in files: [ChangedFile]) -> String? {
        guard
            let index = files.firstIndex(where: { $0.path == path }),
            files.indices.contains(index + 1)
        else { return nil }
        return files[index + 1].path
    }

    /// Where to leave the scroll when `ticked` is ticked off, or nil to
    /// leave it alone.
    ///
    /// Every tick moves, and it moves to the next file still open. That
    /// is what makes ticking a diff off a column of clicks rather than
    /// forty separate aims: a header is pinned to the top of the view or
    /// sitting under the last line of the file above it, and which of
    /// the two it is depends on how long that file was. Bringing the
    /// next open file up puts its tick in the one place every time.
    ///
    /// Unticking still never moves. It is the opposite request -- you
    /// want to see that file, so going somewhere else would be exactly
    /// wrong.
    ///
    /// Open rather than merely next: a file already ticked has nothing
    /// to read and nothing to tick, so stopping on it is a stop at
    /// nothing. Nothing open left keeps the file just ticked, so the
    /// tick ends somewhere deliberate rather than wherever the
    /// shrinking layout happens to leave it.
    public static func destination(
        ticking ticked: String,
        folding: Bool,
        in files: [ChangedFile],
        isFolded: (String) -> Bool
    ) -> String? {
        guard folding else { return nil }
        guard let index = files.firstIndex(where: { $0.path == ticked }) else { return nil }
        return files[(index + 1)...].first { !isFolded($0.path) }?.path ?? ticked
    }
}
