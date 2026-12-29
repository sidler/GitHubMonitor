import Foundation

/// Asks what the base branch wants of a pull request.
///
/// Apart from the detail: it reads rules an account may not be allowed to
/// see, and a refusal there must not take the pane with it.
public enum MergeRequirementsQuery {
    /// Every place CODEOWNERS can be. `ReviewFactsQuery.base` reads them.
    private static let ownerFiles = CodeOwners.places.enumerated().map {
        "o\($0.offset): file(path: \"\($0.element)\") { object { ... on Blob { text } } }"
    }.joined(separator: "\n                ")

    static let document = """
    query($id: ID!) {
      node(id: $id) {
        ... on PullRequest {
          mergeStateStatus
          baseRefName
          reviewDecision
          # Only from people who can write: nobody else's approval counts.
          latestOpinionatedReviews(first: 100, writersOnly: true) {
            nodes { state author { login } }
          }
          reviewThreads(first: 100) { nodes { isResolved } }
          commits(last: 1) {
            nodes {
              commit {
                statusCheckRollup {
                  contexts(first: 100) {
                    pageInfo { hasNextPage }
                    nodes {
                      ... on CheckRun { name status conclusion isRequired(pullRequestId: $id) }
                      ... on StatusContext { context state isRequired(pullRequestId: $id) }
                    }
                  }
                }
              }
            }
          }
          baseRef {
            # Branch protection, and rulesets. A branch can have both.
            refUpdateRule {
              requiredApprovingReviewCount
              requiredStatusCheckContexts
              requiresCodeOwnerReviews
              requiresConversationResolution
            }
            rules(first: 100) {
              nodes {
                parameters {
                  ... on PullRequestParameters {
                    requireCodeOwnerReview
                    requiredApprovingReviewCount
                    requiredReviewThreadResolution
                  }
                  ... on RequiredStatusChecksParameters { requiredStatusChecks { context } }
                }
              }
            }
            target {
              ... on Commit {
                \(ownerFiles)
              }
            }
          }
        }
      }
    }
    """

    /// Where a branch says which checks it insists on.
    ///
    /// `requiredStatusCheckContexts` above comes back empty on branches that
    /// do insist on some. A check that has reported is marked required
    /// either way; one that has not can only be missed by its name.
    static func branchURL(repository: String, branch: String) -> URL? {
        // A slash in the name of a branch is not one in the address.
        let plain = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789-._~")
        guard !branch.isEmpty, ChangedFilesQuery.repository(repository) != nil,
            let name = branch.addingPercentEncoding(withAllowedCharacters: plain)
        else { return nil }
        return URL(string: "https://api.github.com/repos/\(repository)/branches/\(name)")
    }

    static func requiredChecks(from data: Data) throws -> [String] {
        struct Branch: Decodable {
            struct Protection: Decodable {
                struct Checks: Decodable { let contexts: [String]? }
                let required_status_checks: Checks?
            }
            let protection: Protection?
        }
        return try JSONDecoder().decode(Branch.self, from: data).protection?.required_status_checks?.contexts ?? []
    }

    static func baseBranch(from answer: GraphQLAnswer) -> String {
        (answer.data["node"] as? [String: Any])?["baseRefName"] as? String ?? ""
    }

    /// Everything but the owners, which take the changed files to work out.
    /// - Parameter named: the checks the branch asks for by name, or nil
    ///   where it would not say.
    static func requirements(
        from answer: GraphQLAnswer, named: [String]? = []
    ) throws -> MergeRequirements {
        guard let node = answer.data["node"] as? [String: Any] else {
            throw GitHubError.decoding("pull request not found")
        }
        let base = node["baseRef"] as? [String: Any]
        let protection = base?["refUpdateRule"] as? [String: Any]
        let rules = nodes(base?["rules"]).compactMap { $0["parameters"] as? [String: Any] }

        let approvals = [protection?["requiredApprovingReviewCount"] as? Int]
            + rules.map { $0["requiredApprovingReviewCount"] as? Int }
        let wanted = (protection?["requiredStatusCheckContexts"] as? [Any] ?? []).compactMap { $0 as? String }
            + rules.flatMap { $0["requiredStatusChecks"] as? [[String: Any]] ?? [] }
                .compactMap { $0["context"] as? String }
            + (named ?? [])

        let read = checks(from: node, wanted: wanted)
        var gaps: [String] = []
        // CODEOWNERS is in one of its three places at most, and GitHub calls
        // the others an error.
        let refused = answer.failures.filter { !$0.isMissingFile }
        if !refused.isEmpty {
            gaps.append("Some of what GitHub requires could not be read: "
                + refused.map(\.message).joined(separator: " "))
        }
        if named == nil { gaps.append("Required checks that have not reported yet could not be read.") }
        if !read.isWhole { gaps.append("There are more than 100 checks. Only the first 100 were looked at.") }

        return MergeRequirements(
            verdict: verdict(node["mergeStateStatus"] as? String),
            decision: PullRequestParser.reviewDecision(node["reviewDecision"] as? String),
            approvers: nodes(node["latestOpinionatedReviews"])
                .filter { $0["state"] as? String == "APPROVED" }
                .compactMap { ($0["author"] as? [String: Any])?["login"] as? String },
            approvalsNeeded: approvals.compactMap { $0 }.max() ?? 0,
            needsCodeOwners: protection?["requiresCodeOwnerReviews"] as? Bool == true
                || rules.contains { $0["requireCodeOwnerReview"] as? Bool == true },
            needsSettledConversations: protection?["requiresConversationResolution"] as? Bool == true
                || rules.contains { $0["requiredReviewThreadResolution"] as? Bool == true },
            openConversations: nodes(node["reviewThreads"]).count { $0["isResolved"] as? Bool == false },
            checks: read.checks,
            gaps: gaps
        )
    }

    static func verdict(_ raw: String?) -> MergeRequirements.Verdict {
        switch raw {
        case "CLEAN", "HAS_HOOKS": .clean
        case "BEHIND": .behind
        case "BLOCKED": .blocked
        case "DIRTY": .conflicting
        case "UNSTABLE": .unstable
        default: .unknown
        }
    }

    private static func checks(
        from node: [String: Any], wanted: [String]
    ) -> (checks: [MergeRequirements.Check], isWhole: Bool) {
        let commit = nodes(node["commits"]).first?["commit"] as? [String: Any]
        let contexts = (commit?["statusCheckRollup"] as? [String: Any])?["contexts"] as? [String: Any]
        let isWhole = (contexts?["pageInfo"] as? [String: Any])?["hasNextPage"] as? Bool != true

        var found: [MergeRequirements.Check] = []
        var reported: Set<String> = []
        for context in nodes(contexts) {
            guard let name = context["name"] as? String ?? context["context"] as? String else { continue }
            reported.insert(name)
            guard context["isRequired"] as? Bool == true || wanted.contains(name) else { continue }
            let check = MergeRequirements.Check(name: name, standing: standing(of: context))
            // The legs of a matrix can share a name, and read alike here.
            if !found.contains(check) { found.append(check) }
        }
        // Not where some were left unread: it may be one of those.
        if isWhole {
            for name in wanted where reported.insert(name).inserted {
                found.append(.init(name: name, standing: .missing))
            }
        }
        return (found, isWhole)
    }

    /// Whether a check lets a merge through, which is another question than
    /// whether it failed: a skipped one does, and a cancelled one does not.
    static func standing(of context: [String: Any]) -> MergeRequirements.Check.Standing {
        if let state = context["state"] as? String {
            return switch state {
            case "SUCCESS": .passed
            case "PENDING", "EXPECTED": .running
            default: .failed
            }
        }
        guard context["status"] as? String == "COMPLETED" else { return .running }
        return switch context["conclusion"] as? String {
        case "SUCCESS", "NEUTRAL", "SKIPPED": .passed
        default: .failed
        }
    }

    // MARK: - Teams

    /// Who is in each team, those of the teams inside it included.
    static func teamsDocument(count: Int) -> String {
        let parameters = (0..<count).map { "$o\($0): String!, $s\($0): String!" }.joined(separator: ", ")
        let teams = (0..<count).map {
            """
            t\($0): organization(login: $o\($0)) {
                team(slug: $s\($0)) { members(first: 100) { totalCount nodes { login } } }
              }
            """
        }.joined(separator: "\n  ")
        return """
        query(\(parameters)) {
          \(teams)
        }
        """
    }

    static func teamVariables(_ teams: [String]) -> [String: Any] {
        var variables: [String: Any] = [:]
        for (index, team) in teams.enumerated() {
            let parts = team.split(separator: "/", maxSplits: 1).map(String.init)
            variables["o\(index)"] = parts.first ?? ""
            variables["s\(index)"] = parts.last ?? ""
        }
        return variables
    }

    /// Leaves out a team GitHub did not answer for.
    static func teams(from payload: [String: Any], asked teams: [String]) -> [String: CodeOwnerCoverage.Team] {
        var found: [String: CodeOwnerCoverage.Team] = [:]
        for (index, name) in teams.enumerated() {
            let team = (payload["t\(index)"] as? [String: Any])?["team"] as? [String: Any]
            guard let members = team?["members"] as? [String: Any] else { continue }
            let logins = nodes(members).compactMap { $0["login"] as? String }
            found[name] = .init(members: logins, isWhole: members["totalCount"] as? Int == logins.count)
        }
        return found
    }

    /// The nodes of a connection. GitHub puts null among them for what it
    /// will not show.
    private static func nodes(_ connection: Any?) -> [[String: Any]] {
        ((connection as? [String: Any])?["nodes"] as? [Any] ?? []).compactMap { $0 as? [String: Any] }
    }
}
