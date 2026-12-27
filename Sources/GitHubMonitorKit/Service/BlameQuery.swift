import Foundation

/// The commit a line of a file goes back to.
public struct LineOrigin: Hashable, Sendable {
    public struct PullRequest: Hashable, Sendable {
        public let number: Int
        public let title: String
        public let url: URL
    }

    public let lines: ClosedRange<Int>
    public let abbreviated: String
    public let headline: String
    public let author: String
    public let avatarURL: URL?
    public let date: Date
    public let url: URL?
    public let pullRequest: PullRequest?
}

/// A file as it stood at a commit.
public struct FileAtCommit: Hashable, Sendable {
    public let commit: String
    public let path: String

    public init(commit: String, path: String) {
        self.commit = commit
        self.path = path
    }
}

public enum LineOriginsState: Equatable, Sendable {
    case loading
    /// In the order of their lines.
    case loaded([LineOrigin])
    case failed(String)

    public func origin(of line: Int) -> LineOrigin? {
        guard case .loaded(let origins) = self else { return nil }
        // By halves: the column beside a diff asks for every line drawn.
        var low = 0, high = origins.count
        while low < high {
            let middle = (low + high) / 2
            if origins[middle].lines.upperBound < line { low = middle + 1 } else { high = middle }
        }
        return low < origins.count && origins[low].lines.contains(line) ? origins[low] : nil
    }
}

/// Who wrote which lines of a file. The whole file at once, which is how
/// GitHub answers and what the next question will be about.
public enum BlameQuery {
    public static let document = """
    query($owner: String!, $name: String!, $commit: GitObjectID!, $path: String!) {
      repository(owner: $owner, name: $name) {
        object(oid: $commit) {
          ... on Commit {
            blame(path: $path) {
              ranges {
                startingLine
                endingLine
                commit {
                  abbreviatedOid
                  messageHeadline
                  committedDate
                  commitUrl
                  author { name user { login avatarUrl } }
                  associatedPullRequests(first: 1) { nodes { number title url } }
                }
              }
            }
          }
        }
      }
    }
    """

    public static func origins(from payload: [String: Any]) throws -> [LineOrigin] {
        guard let object = (payload["repository"] as? [String: Any])?["object"] as? [String: Any],
            let ranges = (object["blame"] as? [String: Any])?["ranges"] as? [[String: Any]]
        else { throw GitHubError.decoding("GitHub has no history for this file") }
        return ranges.compactMap { range in
            guard let start = range["startingLine"] as? Int, let end = range["endingLine"] as? Int,
                start <= end, let commit = range["commit"] as? [String: Any]
            else { return nil }
            let author = commit["author"] as? [String: Any]
            let user = author?["user"] as? [String: Any]
            let pulls = (commit["associatedPullRequests"] as? [String: Any])?["nodes"] as? [[String: Any]]
            return LineOrigin(
                lines: start...end,
                abbreviated: commit["abbreviatedOid"] as? String ?? "",
                headline: commit["messageHeadline"] as? String ?? "",
                author: user?["login"] as? String ?? author?["name"] as? String ?? "",
                avatarURL: (user?["avatarUrl"] as? String).flatMap(URL.init(string:)),
                date: GitHubDate.date(from: commit["committedDate"] as? String),
                url: (commit["commitUrl"] as? String).flatMap(URL.init(string:)),
                pullRequest: pulls?.first.flatMap { pull in
                    guard let number = pull["number"] as? Int, let title = pull["title"] as? String,
                        let url = (pull["url"] as? String).flatMap(URL.init(string:))
                    else { return nil }
                    return LineOrigin.PullRequest(number: number, title: title, url: url)
                }
            )
        }
        .sorted { $0.lines.lowerBound < $1.lines.lowerBound }
    }
}
