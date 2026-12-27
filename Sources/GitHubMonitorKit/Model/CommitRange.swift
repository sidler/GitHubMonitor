import Foundation

/// The commits of a pull request somebody is reading, instead of all of it.
public struct CommitRange: Hashable, Sendable {
    /// Oldest first, never empty.
    public let commits: [PullRequestCommit]

    /// The commits from one to the other, whichever way round they are named.
    ///
    /// - Parameter all: newest first, as the app holds them.
    public init?(from one: String, to other: String, in all: [PullRequestCommit]) {
        let ordered = Array(all.reversed())
        guard let start = ordered.firstIndex(where: { $0.oid == one }),
            let end = ordered.firstIndex(where: { $0.oid == other })
        else { return nil }
        commits = Array(ordered[min(start, end)...max(start, end)])
    }

    public var first: PullRequestCommit { commits[0] }
    public var last: PullRequestCommit { commits[commits.count - 1] }

    /// What to compare. Nil for the first commit of a repository, which has
    /// nothing before it.
    public func span(in repository: String) -> ReviewSpan? {
        first.parent.map { ReviewSpan(repository: repository, from: $0, to: last.oid) }
    }

    /// Whether it brings in what others did on another branch. Those files
    /// are not under review here.
    public var mergesOthers: Bool { commits.contains { $0.isMerge } }

    /// The commit after this range, or the one before it.
    public func neighbour(_ step: Int, in all: [PullRequestCommit]) -> String? {
        let ordered = Array(all.reversed())
        let edge = step > 0 ? last.oid : first.oid
        guard let index = ordered.firstIndex(where: { $0.oid == edge }),
            ordered.indices.contains(index + step.signum())
        else { return nil }
        return ordered[index + step.signum()].oid
    }
}
