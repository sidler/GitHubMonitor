import Foundation

/// Fetches and parses the extra detail shown for one pull request.
///
/// Deliberately a separate request rather than extra fields on the list
/// query: checks, reviewers and review requests are all nested connections,
/// and asking for them across every pull request in the queue would multiply
/// the GraphQL cost of a refresh for data the user sees one row at a time.
public enum PullRequestDetailQuery {
    public static let document = """
    query($id: ID!) {
      node(id: $id) {
        ... on PullRequest {
          headRefName
          baseRefName
          additions
          deletions
          changedFiles
          # The conversation tab: what was said about the pull request
          # rather than about a line of it. The last few, in the request
          # already being made, the way an issue's are -- a pane that
          # counted them and would not show them was the one place in
          # this app where something was said and nowhere read.
          comments(last: \(IssueQuery.commentLimit)) {
            totalCount
            nodes {
              id
              createdAt
              body
              \(ConversationQuery.ownership)
              author { login avatarUrl }
            }
          }
          # The remarks on the diff, which `comments` is not: that one
          # counts the conversation tab, and a review can carry forty of
          # these while that number stays at nought. `first: 1` because
          # only the total is wanted -- the threads themselves are fetched
          # when the diff is opened, and not before.
          reviewThreads(first: 1) { totalCount }
          body
          labels(first: \(IssueQuery.detailLabelLimit)) { nodes { id name color } }
          mergeable
          # Whether each thing the pane can do is this person's to do.
          # Asked rather than worked out: see `PullRequestAbilities`.
          viewerCanUpdate
          viewerCanUpdateBranch
          viewerCanEnableAutoMerge
          viewerCanDisableAutoMerge
          repository { mergeCommitAllowed squashMergeAllowed rebaseMergeAllowed }
          commits(last: 1) {
            # The number beside the other numbers. One field in a request
            # already being made; the commits themselves are asked for
            # only when somebody opens the section.
            totalCount
            nodes {
              commit {
                statusCheckRollup {
                  contexts(first: 100) {
                    nodes {
                      ... on CheckRun { id name conclusion status detailsUrl title }
                      ... on StatusContext { id context state targetUrl description }
                    }
                  }
                }
              }
            }
          }
          latestReviews(first: 25) {
            nodes {
              state
              # Free: these nodes are already being fetched. The body is
              # what somebody wrote about the whole pull request when
              # they sent their review -- it hangs on no line, so without
              # this it is said in the app and read nowhere.
              body
              submittedAt
              author { login avatarUrl }
            }
          }
          reviewRequests(first: 25) {
            nodes {
              asCodeOwner
              requestedReviewer {
                ... on User { login avatarUrl }
                ... on Team { name }
              }
            }
          }
        }
      }
    }
    """

    public static func detail(from payload: [String: Any]) throws -> PullRequestDetail {
        guard let node = payload["node"] as? [String: Any] else {
            throw GitHubError.decoding("pull request not found")
        }

        return PullRequestDetail(
            headBranch: node["headRefName"] as? String ?? "",
            baseBranch: node["baseRefName"] as? String ?? "",
            additions: node["additions"] as? Int ?? 0,
            deletions: node["deletions"] as? Int ?? 0,
            changedFiles: node["changedFiles"] as? Int ?? 0,
            totalComments: (node["comments"] as? [String: Any])?["totalCount"] as? Int ?? 0,
            comments: IssueParser.comments(from: node),
            reviewConversations:
                (node["reviewThreads"] as? [String: Any])?["totalCount"] as? Int ?? 0,
            body: node["body"] as? String ?? "",
            mergeStatus: PullRequestParser.mergeStatus(node["mergeable"] as? String),
            checks: checks(from: node),
            reviewers: reviewers(from: node),
            summaries: summaries(from: node),
            labels: IssueParser.labels(from: node),
            commitCount: (node["commits"] as? [String: Any])?["totalCount"] as? Int ?? 0,
            abilities: PullRequestAbilities.read(from: node)
        )
    }

    // MARK: - Checks

    static func checks(from node: [String: Any]) -> [CheckRun] {
        guard
            let commits = node["commits"] as? [String: Any],
            let commitNodes = commits["nodes"] as? [[String: Any]],
            let commit = commitNodes.first?["commit"] as? [String: Any],
            let rollup = commit["statusCheckRollup"] as? [String: Any],
            let contexts = rollup["contexts"] as? [String: Any],
            let nodes = contexts["nodes"] as? [[String: Any]]
        else { return [] }

        return nodes.compactMap(check(from:))
            // Failures first: they are the reason to look at this list.
            .sorted { lhs, rhs in
                lhs.status == rhs.status
                    ? lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
                    : priority(lhs.status) < priority(rhs.status)
            }
            // Belt as well as braces: GitHub's ids are distinct, but an
            // answer that somehow repeats one must not reach a list that
            // keys on it.
            .uniquedByID()
    }

    private static func priority(_ status: ChecksStatus) -> Int {
        switch status {
        case .failure: 0
        case .pending: 1
        case .success: 2
        case .none: 3
        }
    }

    static func check(from node: [String: Any]) -> CheckRun? {
        // A CheckRun carries name/conclusion; a StatusContext context/state.
        if let name = node["name"] as? String {
            // A run still in flight has no conclusion yet.
            let status: ChecksStatus = if node["status"] as? String == "COMPLETED" {
                checkConclusion(node["conclusion"] as? String)
            } else {
                .pending
            }
            return CheckRun(
                id: node["id"] as? String, name: name, status: status,
                url: address(node["detailsUrl"]), note: node["title"] as? String,
                runID: node["id"] as? String
            )
        }
        if let context = node["context"] as? String {
            return CheckRun(
                id: node["id"] as? String,
                name: context,
                status: statusContextState(node["state"] as? String),
                url: address(node["targetUrl"]), note: node["description"] as? String
            )
        }
        return nil
    }

    /// A link a check may name, and only a web page: it is written by
    /// whatever posted the check, and it is opened with one click.
    private static func address(_ value: Any?) -> URL? {
        guard let url = (value as? String).flatMap(URL.init(string:)),
            url.scheme == "https" || url.scheme == "http"
        else { return nil }
        return url
    }

    static func checkConclusion(_ raw: String?) -> ChecksStatus {
        switch raw {
        case "SUCCESS": .success
        case "FAILURE", "TIMED_OUT", "STARTUP_FAILURE": .failure
        // Cancelled, skipped, neutral and action-required are not failures
        // and should not be reported as such.
        default: .none
        }
    }

    static func statusContextState(_ raw: String?) -> ChecksStatus {
        switch raw {
        case "SUCCESS": .success
        case "FAILURE", "ERROR": .failure
        case "PENDING": .pending
        default: .none
        }
    }

    // MARK: - Reviewers

    /// What reviewers wrote about the whole pull request, oldest first.
    ///
    /// Only the ones who wrote something: a review sent with no words is
    /// a verdict, and the reviewer list beside it already says what the
    /// verdict was.
    static func summaries(from node: [String: Any]) -> [ReviewSummary] {
        guard
            let reviews = node["latestReviews"] as? [String: Any],
            let nodes = reviews["nodes"] as? [[String: Any]]
        else { return [] }

        return nodes
            .compactMap { review -> ReviewSummary? in
                let author = review["author"] as? [String: Any]
                guard
                    let login = author?["login"] as? String,
                    let body = review["body"] as? String,
                    !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                else { return nil }
                return ReviewSummary(
                    author: login,
                    avatarURL: (author?["avatarUrl"] as? String).flatMap(URL.init(string:)),
                    state: ReviewState(apiValue: review["state"] as? String),
                    submittedAt: (review["submittedAt"] as? String).flatMap {
                        GitHubDate.date(from: $0)
                    },
                    body: body
                )
            }
            .sorted { ($0.submittedAt ?? .distantPast) < ($1.submittedAt ?? .distantPast) }
    }

    static func reviewers(from node: [String: Any]) -> [ReviewerStatus] {
        var result: [ReviewerStatus] = []
        var seen = Set<String>()

        if
            let reviews = node["latestReviews"] as? [String: Any],
            let nodes = reviews["nodes"] as? [[String: Any]]
        {
            for review in nodes {
                let author = review["author"] as? [String: Any]
                guard let login = author?["login"] as? String else { continue }
                let status = ReviewerStatus(
                    name: login,
                    avatarURL: (author?["avatarUrl"] as? String).flatMap(URL.init(string:)),
                    state: ReviewState(apiValue: review["state"] as? String),
                    isTeam: false
                )
                if seen.insert(status.id).inserted { result.append(status) }
            }
        }

        if
            let requests = node["reviewRequests"] as? [String: Any],
            let nodes = requests["nodes"] as? [[String: Any]]
        {
            for request in nodes {
                let isOwner = request["asCodeOwner"] as? Bool ?? false
                guard let reviewer = request["requestedReviewer"] as? [String: Any] else { continue }
                let status: ReviewerStatus
                if let login = reviewer["login"] as? String {
                    status = ReviewerStatus(
                        name: login,
                        avatarURL: (reviewer["avatarUrl"] as? String).flatMap(URL.init(string:)),
                        state: .pending,
                        isTeam: false,
                        isCodeOwner: isOwner
                    )
                } else if let team = reviewer["name"] as? String {
                    status = ReviewerStatus(
                        name: team, avatarURL: nil, state: .pending, isTeam: true, isCodeOwner: isOwner
                    )
                } else {
                    continue
                }
                // Someone who already reviewed and was asked again appears in
                // both lists; the review they left is the more useful state.
                if seen.insert(status.id).inserted {
                    result.append(status)
                } else if isOwner, let index = result.firstIndex(where: { $0.id == status.id }) {
                    result[index].isCodeOwner = true
                }
            }
        }

        return ReviewerStatus.ordered(result)
    }
}
