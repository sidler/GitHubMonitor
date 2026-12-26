import Foundation

/// The search and the fields behind the "My Issues" list.
///
/// Issues travel in the same request as the two pull request lists rather
/// than in one of their own: the menu bar counts them, so they have to be as
/// fresh as the rest, and a separate round trip would make every refresh
/// slower for data that is one more alias in a document already being sent.
public enum IssueQuery {
    /// Ten labels and no more: rows show what fits on one line, and the
    /// browser is a click away for an issue that carries more.
    public static let labelLimit = 10

    /// The fields the list reads, as a fragment the shared document can use
    /// under each of its issue aliases.
    ///
    /// Boards only where the token may read them. ProjectsV2 sits behind
    /// `read:project`, and GitHub refuses a whole query over a field the
    /// token cannot see -- asking anyway would cost every list its rows,
    /// not just the heading they would be grouped under.
    public static func fragment(projects: Bool) -> String {
        """
    fragment IssueResults on SearchResultItemConnection {
      nodes {
        ... on Issue {
          id
          number
          title
          createdAt
          updatedAt
          url
          repository { nameWithOwner }
          author { login avatarUrl }
          # A count, not the comments themselves: the bodies are fetched for
          # the one issue whose detail pane is open.
          comments { totalCount }
          milestone { title }
          # The organisation's own types -- Bug, Task, Feature, Epic. Null
          # where none is set, and where the organisation defines none.
          issueType { name color }
          labels(first: \(labelLimit)) { nodes { id name color } }
          # Two integers on nodes the list is already fetching: a row can
          # then say how far through its children an epic is without
          # anybody opening it.
          subIssuesSummary { total completed }
          # The pull requests that answer it. Closed and merged ones
          # included on purpose: GitHub leaves them out by default, and the
          # merged one is usually the one being looked for.
          \(projects ? boardField : "")
          closedByPullRequestsReferences(
            first: \(ItemLinkParser.limit), includeClosedPrs: true
          ) {
            totalCount
            nodes {
              number
              title
              url
              # Free: these nodes are already being fetched, and without
              # them the list can say a pull request answers the issue but
              # not whether anybody has merged it.
              state
              isDraft
              repository { nameWithOwner }
            }
          }
        }
      }
    }
    """
    }

    /// The one board a row is grouped under. One, because a row sits
    /// under a single heading and the pane is where every board an issue
    /// is on is listed.
    private static let boardField = """
    projectItems(first: 1, includeArchived: false) {
            nodes { project { title } }
          }
    """

    /// The detail pane's own request: the issue's text and the end of its
    /// thread, for one issue at a time.
    /// How many labels the pane asks for, against ten for a row.
    ///
    /// A row shows what fits on one line and says nothing about the rest;
    /// a pane that offers to change them cannot be looking at ten of
    /// twelve. Fifty is past what any issue sensibly carries, and this
    /// query is made once, when somebody opens the item.
    public static let detailLabelLimit = 50

    /// How many children the pane lists. Fifty is past what anybody
    /// breaks an issue into, and the count beside the list comes from
    /// GitHub's summary rather than from these rows -- so an issue with
    /// more than fifty still reports its progress correctly and says how
    /// many it is not showing.
    public static let subIssueLimit = 50

    /// Boards are asked for only where the token may read them, and their
    /// columns only where it may read the organisation too. Both are left
    /// out otherwise: GitHub refuses the whole query over a field a token
    /// cannot see, so asking anyway would cost the pane its text.
    public static func detailDocument(projects: Bool, columns: Bool) -> String {
        """
    query($id: ID!) {
      node(id: $id) {
        ... on Issue {
          body
          state
          # Closed as done and closed as not planned are different answers.
          stateReason
          assignees(first: 5) { nodes { login } }
          viewerCanClose
          viewerCanReopen
          viewerCanAssign
      \(projects ? LinkedItemQuery.projectFields(columns: columns) : "")
          labels(first: \(detailLabelLimit)) { nodes { id name color } }
          # The issues filed under this one. GitHub counts them for us,
          # which is the number the website shows and therefore the one
          # worth repeating.
          subIssuesSummary { total completed }
          # The issue this one sits under, where it sits under one. More of
          # them do than have children of their own.
          parent {
            number
            title
            url
            state
            stateReason
            repository { nameWithOwner }
            issueType { name color }
          }
          subIssues(first: \(subIssueLimit)) {
            nodes {
              number
              title
              url
              state
              # Closed as not planned is not the same as done, and the row
              # says which it was.
              stateReason
              repository { nameWithOwner }
              issueType { name color }
            }
          }
          comments(last: \(commentLimit)) {
            totalCount
            nodes {
              id
              createdAt
              body
              \(ConversationQuery.ownership)
              author { login avatarUrl }
            }
          }
        }
      }
    }
    """
    }

    /// How much of the thread the pane shows. The last ten: a long
    /// discussion is read on GitHub, and what was said most recently is what
    /// decides whether this issue needs attention now.
    public static let commentLimit = 10

    public static func detail(from payload: [String: Any]) throws -> IssueDetail {
        guard let node = payload["node"] as? [String: Any] else {
            throw GitHubError.decoding("issue not found")
        }

        let comments = node["comments"] as? [String: Any]
        let read = IssueParser.comments(from: node)

        return IssueDetail(
            body: node["body"] as? String ?? "",
            comments: read,
            totalComments: comments?["totalCount"] as? Int ?? read.count,
            labels: IssueParser.labels(from: node),
            subIssues: IssueParser.subIssues(from: node),
            progress: IssueParser.progress(from: node),
            parent: IssueParser.related(from: node["parent"] as? [String: Any]),
            state: LinkedItemQuery.state(from: node, isPullRequest: false),
            assignees: LinkedItemQuery.logins(in: node["assignees"]),
            projects: LinkedItemQuery.boards(in: node["projectItems"]),
            abilities: IssueAbilities(
                canClose: node["viewerCanClose"] as? Bool ?? false,
                canReopen: node["viewerCanReopen"] as? Bool ?? false,
                canAssign: node["viewerCanAssign"] as? Bool ?? false
            )
        )
    }

}

/// Reads one issue out of a search result.
public enum IssueParser {
    static func issue(from node: [String: Any]) -> IssueItem? {
        // Search hits that are not issues come back as empty objects.
        guard
            let id = node["id"] as? String,
            let number = node["number"] as? Int,
            let title = node["title"] as? String,
            let urlString = node["url"] as? String,
            let url = URL(string: urlString)
        else { return nil }

        let author = node["author"] as? [String: Any]
        let repository = (node["repository"] as? [String: Any])?["nameWithOwner"] as? String ?? "?"

        // Only what GitHub links. An issue title does not carry a pull
        // request number the way a pull request title carries an issue's,
        // so there is nothing to read off the front of it.
        let recorded = ItemLinkParser.links(
            from: node, key: "closedByPullRequestsReferences", fallbackRepository: repository
        )

        return IssueItem(
            id: id,
            number: number,
            title: title,
            repository: repository,
            author: author?["login"] as? String ?? "ghost",
            authorAvatarURL: (author?["avatarUrl"] as? String).flatMap(URL.init(string:)),
            url: url,
            createdAt: GitHubDate.date(from: node["createdAt"] as? String),
            updatedAt: GitHubDate.date(from: node["updatedAt"] as? String),
            comments: (node["comments"] as? [String: Any])?["totalCount"] as? Int ?? 0,
            labels: labels(from: node),
            milestone: (node["milestone"] as? [String: Any])?["title"] as? String,
            type: type(from: node),
            links: recorded.links,
            linkedTotal: recorded.total,
            progress: progress(from: node),
            project: board(from: node)
        )
    }

    /// The board a row is grouped under, where one was asked for and
    /// the issue is on one.
    static func board(from node: [String: Any]) -> String? {
        let nodes = (node["projectItems"] as? [String: Any])?["nodes"] as? [[String: Any]]
        return nodes?
            .lazy
            .compactMap { ($0["project"] as? [String: Any])?["title"] as? String }
            .first { !$0.isEmpty }
    }

    static func type(from node: [String: Any]) -> IssueType? {
        guard
            let type = node["issueType"] as? [String: Any],
            let name = type["name"] as? String
        else { return nil }
        return IssueType(name: name, color: IssueTypeColor(apiValue: type["color"] as? String))
    }

    /// The conversation hanging off an issue or a pull request.
    ///
    /// Shared, because the two panes ask GitHub the same question in the
    /// same words and the only thing that ever differed was which of
    /// them bothered to read the answer.
    static func comments(from node: [String: Any]) -> [IssueComment] {
        let container = node["comments"] as? [String: Any]
        let nodes = container?["nodes"] as? [[String: Any]] ?? []
        return nodes.compactMap(comment(from:))
    }

    static func comment(from node: [String: Any]) -> IssueComment? {
        comment(from: node, as: .conversation)
    }

    static func comment(
        from node: [String: Any], as kind: ConversationQuery.Kind
    ) -> IssueComment? {
        guard let id = node["id"] as? String else { return nil }
        // One's own and nobody else's: a maintainer may rewrite anybody's
        // comment on GitHub, and this app does not offer that.
        let isOwn = node["viewerDidAuthor"] as? Bool == true
            && node["viewerCanUpdate"] as? Bool == true
        let author = node["author"] as? [String: Any]
        return IssueComment(
            id: id,
            // A deleted account leaves the author null rather than absent.
            author: author?["login"] as? String ?? "ghost",
            avatarURL: (author?["avatarUrl"] as? String).flatMap(URL.init(string:)),
            createdAt: GitHubDate.date(from: node["createdAt"] as? String),
            body: node["body"] as? String ?? "",
            editing: isOwn ? kind : nil,
            reactions: ReactionQuery.reactions(from: node),
            canReact: node["viewerCanReact"] as? Bool ?? false
        )
    }

    /// The children GitHub lists under an issue.
    static func subIssues(from node: [String: Any]) -> [RelatedIssue] {
        let nodes = (node["subIssues"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
        return nodes.compactMap(related(from:))
    }

    /// One issue in another's family, read the same way whichever end it
    /// is: a parent and a child are the same six facts.
    static func related(from node: [String: Any]?) -> RelatedIssue? {
        guard
            let node,
            let number = node["number"] as? Int,
            let title = node["title"] as? String,
            let url = (node["url"] as? String).flatMap(URL.init(string:))
        else { return nil }

        return RelatedIssue(
            number: number,
            title: title,
            repository: (node["repository"] as? [String: Any])?["nameWithOwner"] as? String ?? "?",
            url: url,
            state: LinkedItemQuery.state(from: node, isPullRequest: false),
            type: type(from: node)
        )
    }

    /// How many of them are done, as GitHub counts it.
    ///
    /// Nil where the issue has no children at all -- which is most of
    /// them, and a progress bar at nought out of nought says nothing.
    static func progress(from node: [String: Any]) -> SubIssueProgress? {
        guard
            let summary = node["subIssuesSummary"] as? [String: Any],
            let total = summary["total"] as? Int,
            total > 0
        else { return nil }
        return SubIssueProgress(total: total, completed: summary["completed"] as? Int ?? 0)
    }

    static func labels(from node: [String: Any]) -> [IssueLabel] {
        let nodes = (node["labels"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
        return nodes.compactMap { entry in
            guard let name = entry["name"] as? String else { return nil }
            return IssueLabel(
                id: entry["id"] as? String,
                name: name,
                color: entry["color"] as? String ?? ""
            )
        }
    }
}
