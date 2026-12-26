import Foundation

/// Something a check said about a line of the pull request.
public struct CheckAnnotation: Identifiable, Hashable, Sendable {
    /// The worst first.
    public enum Level: String, CaseIterable, Hashable, Sendable {
        case failure = "FAILURE"
        case warning = "WARNING"
        case notice = "NOTICE"
    }

    public let id: String
    public let check: String
    public let level: Level
    public let path: String
    /// The last line it is about, in the new file.
    public let line: Int
    public let title: String?
    public let message: String

    public init(
        id: String, check: String, level: Level, path: String, line: Int, title: String?, message: String
    ) {
        self.id = id
        self.check = check
        self.level = level
        self.path = path
        self.line = line
        self.title = title
        self.message = message
    }
}

/// What the checks of one commit said about its lines.
public struct CheckAnnotations: Equatable, Sendable {
    public let commit: String
    public let all: [CheckAnnotation]
    /// By file, then by line.
    public let byLine: [String: [Int: [CheckAnnotation]]]

    public init(commit: String, all: [CheckAnnotation]) {
        self.commit = commit
        self.all = all
        byLine = Dictionary(grouping: all, by: \.path).mapValues { Dictionary(grouping: $0, by: \.line) }
    }
}

/// Reading them for a whole pull request at once.
public enum AnnotationQuery {
    /// Per check. GitHub's most, and more than anybody reads.
    static let most = 100

    public static let document = """
    query($id: ID!) {
      node(id: $id) {
        ... on PullRequest {
          commits(last: 1) {
            nodes {
              commit {
                oid
                statusCheckRollup {
                  contexts(first: 100) {
                    nodes {
                      ... on CheckRun {
                        name
                        annotations(first: \(most)) {
                          nodes {
                            annotationLevel
                            title
                            message
                            path
                            location { end { line } }
                          }
                        }
                      }
                    }
                  }
                }
              }
            }
          }
        }
      }
    }
    """

    public static func annotations(from payload: [String: Any]) -> CheckAnnotations? {
        guard let node = payload["node"] as? [String: Any],
            let commit = ((node["commits"] as? [String: Any])?["nodes"] as? [[String: Any]])?
                .first?["commit"] as? [String: Any],
            let oid = commit["oid"] as? String
        else { return nil }
        let rollup = commit["statusCheckRollup"] as? [String: Any]
        let checks = (rollup?["contexts"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
        var seen: Set<String> = []
        var all: [CheckAnnotation] = []
        for check in checks {
            let nodes = (check["annotations"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
            for node in nodes {
                guard let path = node["path"] as? String, path != ".github",
                    let message = node["message"] as? String,
                    let line = ((node["location"] as? [String: Any])?["end"] as? [String: Any])?["line"] as? Int
                else { continue }
                let level = (node["annotationLevel"] as? String).flatMap(CheckAnnotation.Level.init) ?? .notice
                // The same complaint from five builds of a matrix is one.
                let id = "\(path)\u{1}\(line)\u{1}\(level.rawValue)\u{1}\(message)"
                guard seen.insert(id).inserted else { continue }
                all.append(CheckAnnotation(
                    id: id, check: check["name"] as? String ?? "", level: level, path: path, line: line,
                    title: (node["title"] as? String).flatMap { $0.isEmpty ? nil : $0 }, message: message
                ))
            }
        }
        return CheckAnnotations(commit: oid, all: all)
    }
}
