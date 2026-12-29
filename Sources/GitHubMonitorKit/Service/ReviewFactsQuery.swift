import Foundation

/// What a review wants to know about the files of a pull request besides
/// their changes.
public struct ReviewFacts: Equatable, Sendable {
    public let commit: String
    /// The commit the diff's left side is, for what was there before.
    public var base: String?
    /// GitHub's word on which files a tool wrote.
    public var generated: [String: Bool]
    /// The files this person answers for, with the owner that makes it so.
    public var owned: [String: [String]]
    /// Why `owned` may be missing files, to be said rather than left to look
    /// like an answer.
    public var ownersProblem: String?

    public init(
        commit: String, base: String? = nil, generated: [String: Bool] = [:], owned: [String: [String]] = [:],
        ownersProblem: String? = nil
    ) {
        self.commit = commit
        self.base = base
        self.generated = generated
        self.owned = owned
        self.ownersProblem = ownersProblem
    }
}

public enum ReviewFactsQuery {
    /// How many files are asked about at once.
    static let batch = 100

    /// The base branch, and the file in it that says who owns what.
    public static let baseDocument: String = {
        let files = CodeOwners.places.enumerated().map {
            "o\($0.offset): file(path: \"\($0.element)\") { object { ... on Blob { text } } }"
        }.joined(separator: "\n              ")
        return """
        query($id: ID!) {
          node(id: $id) {
            ... on PullRequest {
              baseRefOid
              baseRef {
                target {
                  ... on Commit {
                    \(files)
                  }
                }
              }
            }
          }
        }
        """
    }()

    public static func base(from payload: [String: Any]) -> (commit: String?, owners: CodeOwners?) {
        let node = payload["node"] as? [String: Any]
        let target = (node?["baseRef"] as? [String: Any])?["target"] as? [String: Any]
        let text = CodeOwners.places.indices.lazy.compactMap { index in
            ((target?["o\(index)"] as? [String: Any])?["object"] as? [String: Any])?["text"] as? String
        }.first
        return (node?["baseRefOid"] as? String, text.map(CodeOwners.init))
    }

    /// The teams of an organisation somebody is in. Nothing for a repository
    /// that belongs to a person.
    ///
    /// With the teams above them: whoever is in a team below one that owns a
    /// file answers for it too.
    public static let teamsDocument = """
    query($owner: String!, $login: String!) {
      repositoryOwner(login: $owner) {
        ... on Organization {
          teams(first: 100, userLogins: [$login]) { nodes { combinedSlug ancestors(first: 20) { nodes { combinedSlug } } } }
        }
      }
    }
    """

    public static func teams(from payload: [String: Any]) -> [String] {
        let owner = payload["repositoryOwner"] as? [String: Any]
        let nodes = (owner?["teams"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
        let slugs = nodes.flatMap { team in
            let above = (team["ancestors"] as? [String: Any])?["nodes"] as? [[String: Any]] ?? []
            return ([team] + above).compactMap { $0["combinedSlug"] as? String }
        }
        return Set(slugs).sorted()
    }

    public static func generatedDocument(count: Int) -> String {
        let parameters = (0..<count).map { "$p\($0): String!" }.joined(separator: ", ")
        let files = (0..<count).map { "f\($0): file(path: $p\($0)) { isGenerated }" }
            .joined(separator: "\n          ")
        return """
        query($owner: String!, $name: String!, $commit: GitObjectID!, \(parameters)) {
          repository(owner: $owner, name: $name) {
            object(oid: $commit) {
              ... on Commit {
                \(files)
              }
            }
          }
        }
        """
    }

    public static func generated(from payload: [String: Any], asked paths: [String]) -> [String: Bool] {
        let object = (payload["repository"] as? [String: Any])?["object"] as? [String: Any]
        var found: [String: Bool] = [:]
        for (index, path) in paths.enumerated() {
            found[path] = (object?["f\(index)"] as? [String: Any])?["isGenerated"] as? Bool
        }
        return found
    }
}
