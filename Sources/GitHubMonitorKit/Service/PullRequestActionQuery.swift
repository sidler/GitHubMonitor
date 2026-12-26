import Foundation

/// What this person may do to a pull request besides reviewing it.
///
/// GitHub's own answers rather than rules worked out here: who may arm a
/// merge or bring a branch up to date depends on the repository's settings,
/// its protection rules and the fork it came from, and an app that guessed
/// would offer buttons that only ever fail.
public struct PullRequestAbilities: Hashable, Sendable {
    public var canEnableAutoMerge = false
    public var canDisableAutoMerge = false
    /// Also false where the branch is up to date, which is the same
    /// answer to the only question asked of it.
    public var canUpdateBranch = false
    public var canUpdate = false
    /// How the repository allows a merge to be made.
    public var methods: [MergeQuery.Method] = []

    public init() {}

    static func read(from node: [String: Any]) -> PullRequestAbilities {
        var can = PullRequestAbilities()
        can.canEnableAutoMerge = node["viewerCanEnableAutoMerge"] as? Bool ?? false
        can.canDisableAutoMerge = node["viewerCanDisableAutoMerge"] as? Bool ?? false
        can.canUpdateBranch = node["viewerCanUpdateBranch"] as? Bool ?? false
        can.canUpdate = node["viewerCanUpdate"] as? Bool ?? false
        can.methods = MergeQuery.methods(from: node["repository"] as? [String: Any] ?? [:])
        return can
    }
}

/// One of the things that can be done to a pull request from its pane.
public enum PullRequestAction: Hashable, Sendable {
    /// Merge by itself once the checks have passed and the reviews are in.
    case mergeWhenReady(MergeQuery.Method)
    case stopAutoMerge
    /// The base branch merged into the pull request's own, or the pull
    /// request's commits put on top of it.
    case updateBranch(rebase: Bool)
    case markReady
    case convertToDraft

    /// What it is doing, while GitHub is asked.
    public var progress: String {
        switch self {
        case .mergeWhenReady: "Turning on auto-merge\u{2026}"
        case .stopAutoMerge: "Turning off auto-merge\u{2026}"
        case .updateBranch: "Updating the branch\u{2026}"
        case .markReady: "Marking it ready for review\u{2026}"
        case .convertToDraft: "Converting it to a draft\u{2026}"
        }
    }

    /// The question before it is done, or nil where none is needed.
    ///
    /// Asked where it reaches past the pull request: a merge that happens
    /// while nobody is looking, a push to somebody's branch, a request for
    /// review that goes out to people. The rest is undone by the same menu.
    public func question(number: Int, base: String) -> (title: String, message: String, action: String)? {
        switch self {
        case .mergeWhenReady(let method):
            (
                "Merge #\(number) into \(base) when it is ready?",
                "GitHub merges it by itself, as \u{201c}\(method.label)\u{201d}, once its checks have passed and the reviews it needs are in. You can turn this off again until then.",
                "Merge When Ready"
            )
        case .updateBranch(let rebase):
            (
                rebase ? "Rebase #\(number) onto \(base)?" : "Merge \(base) into #\(number)?",
                rebase
                    ? "This rewrites the commits on the pull request's branch. Whoever has it checked out has to fetch it again, and its checks run again."
                    : "This adds a merge commit to the pull request's branch, and its checks run again.",
                "Update Branch"
            )
        case .markReady:
            (
                "Mark #\(number) ready for review?",
                "Everybody asked to review it is notified.",
                "Ready for Review"
            )
        case .stopAutoMerge, .convertToDraft: nil
        }
    }

    /// The mutation, and what goes with it.
    ///
    /// Bound to the commit on screen where it can be: arming a merge for a
    /// commit nobody has read is the same mistake as approving one.
    func request(pullRequestID: String, head: String?) -> (document: String, variables: [String: Any]) {
        var variables: [String: Any] = ["id": pullRequestID]
        switch self {
        case .mergeWhenReady(let method):
            variables["method"] = method.rawValue
            if let head { variables["head"] = head }
            return ("""
                mutation($id: ID!, $method: PullRequestMergeMethod!, $head: GitObjectID) {
                  enablePullRequestAutoMerge(input: {
                    pullRequestId: $id, mergeMethod: $method, expectedHeadOid: $head
                  }) { clientMutationId }
                }
                """, variables)
        case .stopAutoMerge:
            return (Self.simple("disablePullRequestAutoMerge"), variables)
        case .updateBranch(let rebase):
            variables["method"] = rebase ? "REBASE" : "MERGE"
            if let head { variables["head"] = head }
            return ("""
                mutation($id: ID!, $method: PullRequestBranchUpdateMethod, $head: GitObjectID) {
                  updatePullRequestBranch(input: {
                    pullRequestId: $id, updateMethod: $method, expectedHeadOid: $head
                  }) { clientMutationId }
                }
                """, variables)
        case .markReady:
            return (Self.simple("markPullRequestReadyForReview"), variables)
        case .convertToDraft:
            return (Self.simple("convertPullRequestToDraft"), variables)
        }
    }

    private static func simple(_ mutation: String) -> String {
        """
        mutation($id: ID!) {
          \(mutation)(input: { pullRequestId: $id }) { clientMutationId }
        }
        """
    }

    /// What the pane offers, given what GitHub says and what the row shows.
    public static func offered(
        for item: PullRequestItem, _ can: PullRequestAbilities
    ) -> [PullRequestAction] {
        guard item.state == .open else { return [] }
        var actions: [PullRequestAction] = []
        if item.isDraft {
            if can.canUpdate { actions.append(.markReady) }
        } else if can.canDisableAutoMerge {
            actions.append(.stopAutoMerge)
        } else if can.canEnableAutoMerge {
            actions += can.methods.map { .mergeWhenReady($0) }
        }
        if can.canUpdateBranch {
            actions += [.updateBranch(rebase: false), .updateBranch(rebase: true)]
        }
        if !item.isDraft, can.canUpdate { actions.append(.convertToDraft) }
        return actions
    }
}

/// Where one of those stands, or the re-running of checks.
public enum PullRequestWork: Equatable, Sendable {
    case working(String)
    case failed(String)

    public var isWorking: Bool {
        if case .working = self { true } else { false }
    }
}
