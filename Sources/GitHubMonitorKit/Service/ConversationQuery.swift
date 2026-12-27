import Foundation

/// Changing what was already said, and what is done to an issue.
public enum ConversationQuery {
    /// The two kinds of comment GitHub changes by different mutations.
    public enum Kind: Hashable, Sendable {
        /// In the conversation of an issue or a pull request.
        case conversation
        /// On a line of a diff.
        case review
    }

    /// The fields that say whether a comment is one's own to change. In
    /// every place comments are read with their authors.
    /// The reactions are read along with them.
    public static let ownership = "viewerDidAuthor viewerCanUpdate \(ReactionQuery.fields)"

    static func document(for kind: Kind) -> String {
        switch kind {
        case .conversation: """
            mutation($id: ID!, $body: String!) {
              updateIssueComment(input: { id: $id, body: $body }) { clientMutationId }
            }
            """
        case .review: """
            mutation($id: ID!, $body: String!) {
              updatePullRequestReviewComment(
                input: { pullRequestReviewCommentId: $id, body: $body }
              ) { clientMutationId }
            }
            """
        }
    }

    /// Why an issue is closed, as GitHub tells them apart.
    public enum Closing: String, Hashable, Sendable, CaseIterable {
        case completed = "COMPLETED"
        case notPlanned = "NOT_PLANNED"

        public var label: String {
            switch self {
            case .completed: "Close as Completed"
            case .notPlanned: "Close as Not Planned"
            }
        }
    }

    static let closeDocument = """
    mutation($id: ID!, $reason: IssueClosedStateReason!) {
      closeIssue(input: { issueId: $id, stateReason: $reason }) { clientMutationId }
    }
    """

    static let reopenDocument = """
    mutation($id: ID!) {
      reopenIssue(input: { issueId: $id }) { clientMutationId }
    }
    """

    static let assignDocument = """
    mutation($id: ID!, $users: [ID!]!) {
      addAssigneesToAssignable(input: { assignableId: $id, assigneeIds: $users }) {
        clientMutationId
      }
    }
    """

    static let unassignDocument = """
    mutation($id: ID!, $users: [ID!]!) {
      removeAssigneesFromAssignable(input: { assignableId: $id, assigneeIds: $users }) {
        clientMutationId
      }
    }
    """

    /// Who an issue may be given to: a wider circle than those who may be
    /// asked to review, and a connection of its own for it.
    static let assigneesDocument = """
    query($owner: String!, $name: String!, $query: String, $first: Int!) {
      repository(owner: $owner, name: $name) {
        assignableUsers(first: $first, query: $query) {
          totalCount
          nodes { id login name avatarUrl }
        }
      }
    }
    """
}

/// What this person may do to an issue, by GitHub's own account.
public struct IssueAbilities: Hashable, Sendable {
    public var canClose = false
    public var canReopen = false
    public var canAssign = false

    public init(canClose: Bool = false, canReopen: Bool = false, canAssign: Bool = false) {
        self.canClose = canClose
        self.canReopen = canReopen
        self.canAssign = canAssign
    }
}
