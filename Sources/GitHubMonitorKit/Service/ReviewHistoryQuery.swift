import Foundation

/// One review somebody wrote, with what they said at the lines.
public struct WrittenReview: Hashable, Sendable {
    public let repository: String
    public let submittedAt: Date
    /// What the review said about the whole pull request.
    public let body: String
    /// What it said at the lines, replies in a conversation included.
    public let comments: [String]

    /// Whether there is anything in it to learn a voice from. An approval
    /// with no words says nothing about how its author writes.
    public var hasText: Bool {
        !body.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || comments.contains { !$0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    }
}

/// The reviews one person has written, newest pull requests first.
///
/// Read through the pull requests they reviewed, because GitHub has no
/// search for reviews themselves: each page is pull requests, each one
/// carrying the reviews this person left on it and the comments those
/// reviews made at the lines.
enum ReviewHistoryQuery {
    static let pageSize = 25

    /// The pull requests somebody reviewed, the most recently touched
    /// first -- which is as near to "their latest reviews" as a search
    /// gets. A review is dated by itself afterwards; this only decides
    /// which pull requests are read.
    static func search(by login: String) -> String {
        "is:pr reviewed-by:\(login) sort:updated-desc"
    }

    /// Twenty reviews and fifty comments a pull request: past what one
    /// person leaves on a pull request here, and where one goes beyond,
    /// what is missed is the tail of one review, not a review.
    static let document = """
    query($query: String!, $cursor: String, $login: String!) {
      rateLimit { remaining cost }
      search(query: $query, type: ISSUE, first: \(pageSize), after: $cursor) {
        pageInfo { hasNextPage endCursor }
        nodes {
          ... on PullRequest {
            repository { nameWithOwner }
            reviews(last: 20, author: $login) {
              nodes {
                submittedAt
                body
                comments(first: 50) { nodes { body } }
              }
            }
          }
        }
      }
    }
    """

    static func page(from payload: [String: Any]) -> TrendQuery.Page<WrittenReview> {
        let search = payload["search"] as? [String: Any]
        let nodes = search?["nodes"] as? [[String: Any]] ?? []
        return TrendQuery.Page(
            items: nodes.flatMap(reviews(from:)),
            cursor: TrendQuery.cursor(from: search),
            remainingQuota: TrendQuery.remainingQuota(from: payload)
        )
    }

    static func reviews(from node: [String: Any]) -> [WrittenReview] {
        let repository = (node["repository"] as? [String: Any])?["nameWithOwner"] as? String ?? ""
        let reviews = (node["reviews"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
        return reviews.compactMap { review in
            // A pending review has no date: it was never sent, so it is
            // not something anybody read.
            guard let submittedAt = TrendQuery.date(review["submittedAt"]) else { return nil }
            let comments = ((review["comments"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? [])
                .compactMap { $0["body"] as? String }
            return WrittenReview(
                repository: repository,
                submittedAt: submittedAt,
                body: review["body"] as? String ?? "",
                comments: comments
            )
        }
    }
}
