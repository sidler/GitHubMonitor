import Foundation

/// The commits between two readings of a pull request: the one somebody
/// last reviewed, and the one they are reading now.
public struct ReviewSpan: Hashable, Sendable {
    public let repository: String
    public let from: String
    public let to: String

    public init(repository: String, from: String, to: String) {
        self.repository = repository
        self.from = from
        self.to = to
    }

    /// What a diff of this pull request, taken at `commit`, could be
    /// narrowed to. Nil where they have not reviewed it, or where nothing
    /// has been pushed since they did.
    public init?(since review: ViewerReview?, in repository: String, at commit: String?) {
        guard let from = review?.commit, let commit, from != commit else { return nil }
        self.init(repository: repository, from: from, to: commit)
    }
}

/// What changed over a span, as far as that can be said.
public enum SpanChanges: Hashable, Sendable {
    case loading
    /// Never empty. What is left of the diff, file by file.
    case files([ChangedFile])
    /// Commits were pushed and none of them touches this diff: a merge of
    /// the base branch, or something done and undone again.
    case nothing
    /// The commit reviewed is no longer behind this one. After a rebase or
    /// an amended commit there is no telling what is new from what merely
    /// moved, and guessing would hide changes from somebody relying on it.
    case rewritten
    case failed(String)

    public var files: [ChangedFile]? {
        if case .files(let files) = self { files } else { nil }
    }
}

/// Which lines of a narrowed diff a remark may be written on.
@MainActor
public enum SpanLines {
    /// The lines of the new file that the whole diff carries.
    ///
    /// GitHub takes remarks on the lines of a pull request's own diff. A
    /// line changed since the last review need not be one of them: put
    /// back the way it was, it has left the diff altogether.
    public static func writable(in patch: String?) -> Set<Int> {
        guard let patch else { return [] }
        return Set(DiffCache.shared.numbers(of: patch).compactMap(\.new))
    }
    /// The conversations a narrowed diff can show where they are.
    ///
    /// Its left side is not the base the conversations count in, so only
    /// the right one can be trusted to have a line where it says it has.
    /// The others are left out rather than gathered above the file as
    /// conversations GitHub cannot place: in the whole diff it can.
    public static func conversations(
        _ threads: [ReviewThread], in files: [ChangedFile]
    ) -> [ReviewThread] {
        let patches = Dictionary(
            files.map { ($0.path, $0.patch) }, uniquingKeysWith: { first, _ in first }
        )
        return threads.filter { thread in
            guard let found = patches[thread.path] else { return false }
            // No diff at all: they are listed under the file's name.
            guard let patch = found else { return true }
            return thread.side == .new && thread.line != nil
                && !ReviewThreadPlacement.placed([thread], in: thread.path, patch: patch).isEmpty
        }
    }
}
