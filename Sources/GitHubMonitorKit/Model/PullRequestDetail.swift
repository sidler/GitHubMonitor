import Foundation

/// A single check on the pull request's head commit.
public struct CheckRun: Identifiable, Hashable, Sendable {
    /// GitHub's own id for the run, which the name is not.
    ///
    /// A matrix job names every leg the same, two workflows can both have
    /// a job called `build`, and an app can post a CheckRun and a
    /// StatusContext under one name. The name is what the row says; this
    /// is what tells two rows apart, and a list holding the same id twice
    /// is one SwiftUI draws wrong -- it reuses a row and the pane shows
    /// three passes where one of them failed.
    public let id: String
    public let name: String
    public let status: ChecksStatus
    /// Where its log is.
    public let url: URL?
    /// What it says about itself in a line, where it does.
    public let note: String?
    /// The node its complaints can be asked of. Nil for a commit status,
    /// which has none, and has said all it has to say in its note.
    public let runID: String?

    public init(
        id: String? = nil, name: String, status: ChecksStatus, url: URL? = nil,
        note: String? = nil, runID: String? = nil
    ) {
        self.id = id ?? name
        self.name = name
        self.status = status
        self.url = url
        self.note = note
        self.runID = runID
    }
}

/// Where a reviewer stands.
public enum ReviewState: String, Hashable, Sendable, CaseIterable {
    case approved
    case changesRequested
    case commented
    case dismissed
    /// Requested but not yet answered.
    case pending

    public var label: String {
        switch self {
        case .approved: "Approved"
        case .changesRequested: "Changes requested"
        case .commented: "Commented"
        case .dismissed: "Dismissed"
        case .pending: "Awaiting review"
        }
    }

    public var symbolName: String {
        switch self {
        case .approved: "checkmark.circle.fill"
        case .changesRequested: "arrow.uturn.backward.circle.fill"
        case .commented: "bubble.left.circle.fill"
        case .dismissed: "slash.circle.fill"
        case .pending: "clock.circle"
        }
    }

    public init(apiValue: String?) {
        switch apiValue {
        case "APPROVED": self = .approved
        case "CHANGES_REQUESTED": self = .changesRequested
        case "COMMENTED": self = .commented
        case "DISMISSED": self = .dismissed
        default: self = .pending
        }
    }
}

/// What somebody wrote when they sent a review: the whole-review
/// remark, as against one hung on a line of the diff.
///
/// It has nowhere to be in a diff, because it was never about a line --
/// which is why it belongs on the page that collects what was said about
/// the pull request rather than about its code.
public struct ReviewSummary: Identifiable, Hashable, Sendable {
    /// One review per author is what GitHub hands back here, so the
    /// author names it.
    public var id: String { author }
    public let author: String
    public let avatarURL: URL?
    public let state: ReviewState
    public let submittedAt: Date?
    public let body: String

    public init(
        author: String,
        avatarURL: URL?,
        state: ReviewState,
        submittedAt: Date?,
        body: String
    ) {
        self.author = author
        self.avatarURL = avatarURL
        self.state = state
        self.submittedAt = submittedAt
        self.body = body
    }
}

public struct ReviewerStatus: Identifiable, Hashable, Sendable {
    public var id: String { (isTeam ? "team:" : "user:") + name }
    public let name: String
    public let avatarURL: URL?
    public let state: ReviewState
    public let isTeam: Bool
    /// Whether they answer for one of the files, by CODEOWNERS.
    public var isCodeOwner: Bool

    public init(
        name: String, avatarURL: URL?, state: ReviewState, isTeam: Bool, isCodeOwner: Bool = false
    ) {
        self.isCodeOwner = isCodeOwner
        self.name = name
        self.avatarURL = avatarURL
        self.state = state
        self.isTeam = isTeam
    }

    /// What is blocking first, what is settled last.
    ///
    /// Shared, so a list assembled here and one assembled from a fetch are
    /// in the same order -- otherwise the reviewers would visibly reshuffle
    /// the moment the fetch came back.
    ///
    /// Code owners before the others in the same state: theirs is the
    /// review a merge is more likely to hang on.
    public static func ordered(_ reviewers: [ReviewerStatus]) -> [ReviewerStatus] {
        reviewers.sorted { lhs, rhs in
            if lhs.state != rhs.state { return priority(lhs.state) < priority(rhs.state) }
            if lhs.isCodeOwner != rhs.isCodeOwner { return lhs.isCodeOwner }
            return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
        }
    }

    /// The same reviewers with the owners among them marked. GitHub marks
    /// only those it is still waiting for.
    public static func marking(
        _ reviewers: [ReviewerStatus], owners people: Set<String>
    ) -> [ReviewerStatus] {
        ordered(reviewers.map { reviewer in
            guard !reviewer.isTeam, people.contains(reviewer.name.lowercased()) else { return reviewer }
            var marked = reviewer
            marked.isCodeOwner = true
            return marked
        })
    }

    static func priority(_ state: ReviewState) -> Int {
        switch state {
        case .changesRequested: 0
        case .pending: 1
        case .commented: 2
        case .approved: 3
        case .dismissed: 4
        }
    }
}

/// Everything the detail pane shows, fetched for one pull request at a time.
public struct PullRequestDetail: Hashable, Sendable {
    /// The branch being merged, and the one it targets.
    public let headBranch: String
    public let baseBranch: String
    public let additions: Int
    public let deletions: Int
    public let changedFiles: Int
    /// Remarks in the conversation, which is not what a review leaves.
    /// How many were said in the conversation tab, which may be more
    /// than were read: the detail asks for the last few.
    public internal(set) var totalComments: Int
    /// The conversation itself -- what was said about the pull request
    /// rather than about a line of it.
    ///
    /// Read here and nowhere else until now: the pane counted them and
    /// then had nothing to show, which made the one thing GitHub calls
    /// the conversation the one thing this app would not let you read.
    public internal(set) var comments: [IssueComment]

    /// How many are on GitHub and not here, so the pane can say so
    /// rather than quietly showing the tail as the whole thread.
    public var olderComments: Int { max(0, totalComments - comments.count) }
    /// Conversations hanging off the diff's own lines.
    ///
    /// Counted apart because the two are different things and a pane
    /// showing only the first said "0 comments" over a review carrying
    /// forty of the second.
    public let reviewConversations: Int
    /// The text the author wrote when opening it, as Markdown.
    ///
    /// Carried here rather than fetched on demand: it is a plain field on
    /// the pull request, so the request that already loads this pane pays
    /// nothing more for it.
    public let body: String
    /// Read again here rather than taken from the row: GitHub works it out
    /// in the background, so a pull request that was still unknown when the
    /// list loaded usually has an answer by the time its pane is opened.
    public let mergeStatus: MergeStatus
    /// Every label it carries, with the ids the mutations need.
    ///
    /// Only here, never on the row. A pull request row already says more
    /// than an issue row does -- checks, reviewers, the draft mark, the
    /// issues it closes -- and the labels would be the line that broke
    /// it. Asking for them here also keeps them out of the refresh: this
    /// query is made when somebody opens one, not sixty times an hour.
    public var labels: [IssueLabel]

    /// The same detail with a different set of labels, for showing a
    /// change before GitHub has confirmed it.
    ///
    /// A copy with one field set, not a detail built again from
    /// fourteen. Built again, it carried only the fields somebody
    /// remembered to name -- and twice now a field added later was not
    /// one of them, so a label change silently emptied the pane of
    /// something else while GitHub was being asked.
    public func withLabels(_ labels: [IssueLabel]) -> PullRequestDetail {
        var changed = self
        changed.labels = labels
        return changed
    }
    public let checks: [CheckRun]
    public var reviewers: [ReviewerStatus]
    /// What reviewers wrote when they sent their reviews, where they
    /// wrote anything. The latest review from each person, which is what
    /// this query reads anyway -- an earlier round's summary is not worth
    /// a second connection.
    public let summaries: [ReviewSummary]
    /// How many commits it stands on, which comes free with this query.
    /// The commits themselves are read only when somebody asks.
    public let commitCount: Int
    /// What this person may do to it.
    public let abilities: PullRequestAbilities

    public init(
        headBranch: String,
        baseBranch: String,
        additions: Int,
        deletions: Int,
        changedFiles: Int,
        totalComments: Int,
        comments: [IssueComment] = [],
        reviewConversations: Int = 0,
        body: String = "",
        mergeStatus: MergeStatus = .unknown,
        checks: [CheckRun],
        reviewers: [ReviewerStatus],
        summaries: [ReviewSummary] = [],
        labels: [IssueLabel] = [],
        commitCount: Int = 0,
        abilities: PullRequestAbilities = PullRequestAbilities()
    ) {
        self.abilities = abilities
        self.commitCount = commitCount
        self.labels = labels
        self.headBranch = headBranch
        self.baseBranch = baseBranch
        self.additions = additions
        self.deletions = deletions
        self.changedFiles = changedFiles
        self.totalComments = totalComments
        self.comments = comments
        self.reviewConversations = reviewConversations
        self.body = body
        self.mergeStatus = mergeStatus
        self.checks = checks
        self.reviewers = reviewers
        self.summaries = summaries
    }

    /// The same detail with this person shown as having approved.
    ///
    /// Written from what GitHub just confirmed rather than waited for: a
    /// detail fetched in the moment after the mutation can still answer with
    /// the review set from before it, and the pane would then show the state
    /// the approval just left behind. The fetch that follows replaces this
    /// with GitHub's own account of it.
    public func countingApproval(by login: String, avatarURL: URL?) -> PullRequestDetail {
        let others = reviewers.filter {
            $0.isTeam || $0.name.caseInsensitiveCompare(login) != .orderedSame
        }
        let approved = ReviewerStatus(
            name: login, avatarURL: avatarURL, state: .approved, isTeam: false,
            isCodeOwner: reviewers.contains {
                !$0.isTeam && $0.isCodeOwner && $0.name.caseInsensitiveCompare(login) == .orderedSame
            }
        )
        var counted = self
        counted.reviewers = ReviewerStatus.ordered(others + [approved])
        return counted
    }

    public var failingChecks: [CheckRun] { checks.filter { $0.status == .failure } }
    public var passingChecks: [CheckRun] { checks.filter { $0.status == .success } }
    public var runningChecks: [CheckRun] { checks.filter { $0.status == .pending } }
}

/// Lifecycle of a lazily fetched detail.
public enum DetailState: Equatable, Sendable {
    case loading
    case loaded(PullRequestDetail)
    case failed(String)
}

extension Array where Element == CheckRun {
    /// The same runs, with no id appearing twice.
    ///
    /// A repeat keeps the name and takes a number, so the row still reads
    /// as itself and the list still has something to key on.
    func uniquedByID() -> [CheckRun] {
        var seen: Set<String> = []
        return enumerated().map { offset, run in
            guard !seen.insert(run.id).inserted else { return run }
            return CheckRun(
                id: "\(run.id)#\(offset)", name: run.name, status: run.status,
                url: run.url, note: run.note, runID: run.runID
            )
        }
    }
}
