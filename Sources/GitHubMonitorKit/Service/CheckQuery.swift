import Foundation

/// One thing a check complained about, and where.
public struct CheckProblem: Identifiable, Hashable, Sendable {
    public let id: Int
    public let title: String?
    public let message: String
    /// "path:line", where it is about a file.
    public let place: String?

    public init(id: Int, title: String?, message: String, place: String?) {
        self.id = id
        self.title = title
        self.message = message
        self.place = place
    }
}

/// What a failed check had to say, once somebody has asked.
public enum CheckProblemsState: Equatable, Sendable {
    case loading
    /// The problems, and the check's own account where it wrote one.
    case loaded([CheckProblem], summary: String?)
    case failed(String)
}

/// Why a check failed, in the check's own words.
///
/// Asked for one check at a time, when somebody opens it: a pull request
/// can carry a hundred checks, and nearly all of them passed.
public enum CheckQuery {
    static let mostProblems = 20

    public static let document = """
    query($id: ID!) {
      node(id: $id) {
        ... on CheckRun {
          title
          summary
          annotations(first: \(mostProblems)) {
            nodes {
              annotationLevel
              title
              message
              path
              location { start { line } }
            }
          }
        }
      }
    }
    """

    public static func problems(
        from payload: [String: Any]
    ) -> (problems: [CheckProblem], summary: String?) {
        let node = payload["node"] as? [String: Any] ?? [:]
        let nodes = (node["annotations"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
        let read = nodes.enumerated().compactMap { index, node -> (level: String, problem: CheckProblem)? in
            guard let message = written(node["message"]) else { return nil }
            let line = ((node["location"] as? [String: Any])?["start"] as? [String: Any])?["line"] as? Int
            // GitHub's own runner files what is about no file under its own
            // folder, which is not a place in the repository.
            let path = written(node["path"]).flatMap { $0 == ".github" ? nil : $0 }
            return (
                node["annotationLevel"] as? String ?? "",
                CheckProblem(
                    id: index, title: written(node["title"]), message: message,
                    place: path.map { path in line.map { "\(path):\($0)" } ?? path }
                )
            )
        }
        // The failures where there are any. A build that broke also has
        // forty warnings about something else.
        let failures = read.filter { $0.level == "FAILURE" }
        return (
            (failures.isEmpty ? read : failures).map(\.problem),
            written(node["summary"]) ?? written(node["title"])
        )
    }

    private static func written(_ value: Any?) -> String? {
        guard let text = (value as? String)?.trimmingCharacters(in: .whitespacesAndNewlines),
            !text.isEmpty
        else { return nil }
        return text
    }

    /// The workflow run a check of GitHub Actions belongs to, read off the
    /// address of its log.
    ///
    /// Only for this very repository on github.com: the address comes from
    /// whoever posted the check, and what is made of it is a request in the
    /// reader's name.
    static func workflowRun(in url: URL?, repository: String) -> Int? {
        guard let url, url.scheme == "https", url.host?.lowercased() == "github.com" else {
            return nil
        }
        let parts = url.pathComponents.filter { $0 != "/" }
        guard parts.count >= 5,
            "\(parts[0])/\(parts[1])".caseInsensitiveCompare(repository) == .orderedSame,
            parts[2] == "actions", parts[3] == "runs"
        else { return nil }
        return Int(parts[4])
    }

    /// The runs behind the failed checks, each once.
    public static func failedRuns(of checks: [CheckRun], in repository: String) -> [Int] {
        Set(
            checks.filter { $0.status == .failure }
                .compactMap { workflowRun(in: $0.url, repository: repository) }
        ).sorted()
    }

    static func rerunURL(repository: String, run: Int) -> URL? {
        guard let parts = ChangedFilesQuery.repository(repository) else { return nil }
        return URL(
            string: "https://api.github.com/repos/\(parts.owner)/\(parts.name)"
                + "/actions/runs/\(run)/rerun-failed-jobs"
        )
    }
}
