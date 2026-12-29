import Foundation

/// What a branch asks of a pull request before it takes it, and how much
/// of that is there.
public struct MergeRequirements: Equatable, Sendable {
    /// GitHub's own verdict, which counts rules this app knows nothing of.
    public enum Verdict: String, Equatable, Sendable {
        case clean, behind, blocked, conflicting, unstable, unknown
    }

    /// A check the branch insists on.
    public struct Check: Equatable, Sendable {
        public enum Standing: Equatable, Sendable {
            case passed, running, failed
            /// Asked for by the branch, and nothing has reported it.
            case missing
        }

        public let name: String
        public let standing: Standing

        public init(name: String, standing: Standing) {
            self.name = name
            self.standing = standing
        }
    }

    public var verdict: Verdict
    public var decision: ReviewDecision
    /// Who has approved, counting only those whose word counts.
    public var approvers: [String]
    public var approvalsNeeded: Int
    public var needsCodeOwners: Bool
    public var needsSettledConversations: Bool
    public var openConversations: Int
    public var checks: [Check]
    /// Nil where the repository has no CODEOWNERS, or it was not looked at.
    public var owners: CodeOwnerCoverage?
    /// What could not be read. Said rather than passed over: a requirement
    /// that is quietly absent reads as one that is met.
    public var gaps: [String]

    public init(
        verdict: Verdict = .unknown, decision: ReviewDecision = .none, approvers: [String] = [],
        approvalsNeeded: Int = 0, needsCodeOwners: Bool = false,
        needsSettledConversations: Bool = false, openConversations: Int = 0,
        checks: [Check] = [], owners: CodeOwnerCoverage? = nil, gaps: [String] = []
    ) {
        self.verdict = verdict
        self.decision = decision
        self.approvers = approvers
        self.approvalsNeeded = approvalsNeeded
        self.needsCodeOwners = needsCodeOwners
        self.needsSettledConversations = needsSettledConversations
        self.openConversations = openConversations
        self.checks = checks
        self.owners = owners
        self.gaps = gaps
    }
}

/// Lifecycle of what a merge still needs.
public enum MergeRequirementsState: Equatable, Sendable {
    case loading
    case loaded(MergeRequirements)
    case failed(String)
}

/// Which code owners have approved the files of a pull request.
public struct CodeOwnerCoverage: Equatable, Sendable {
    /// Who is in a team, as far as GitHub said.
    public struct Team: Equatable, Sendable {
        public let members: Set<String>
        /// False where the team is larger than what was read of it.
        public let isWhole: Bool

        public init(members: some Sequence<String>, isWhole: Bool = true) {
            self.members = Set(members.map { $0.lowercased() })
            self.isWhole = isWhole
        }
    }

    /// Files waiting for one of the same owners.
    public struct Missing: Equatable, Sendable {
        public let owners: [String]
        public let files: [String]
        /// False where somebody has approved who may be one of them.
        public let isCertain: Bool

        public init(owners: [String], files: [String], isCertain: Bool = true) {
            self.owners = owners
            self.files = files
            self.isCertain = isCertain
        }
    }

    public var missing: [Missing]
    /// Everybody known to own one of the files, in lower case.
    public var people: Set<String>
    /// Teams that own files here and would not say who is in them.
    public var unreadTeams: [String]

    public init(missing: [Missing] = [], people: Set<String> = [], unreadTeams: [String] = []) {
        self.missing = missing
        self.people = people
        self.unreadTeams = unreadTeams
    }

    /// - Parameter teams: by name in lower case, without the `@`. A team
    ///   that is not in it could not be read.
    public init(owners: CodeOwners, paths: [String], approvers: [String], teams: [String: Team]) {
        let approved = Set(approvers.map { $0.lowercased() })
        var waiting: [[String]: (files: [String], isCertain: Bool)] = [:]
        var order: [[String]] = []
        var people: Set<String> = []
        var unread: [String] = []

        for path in paths {
            let names = owners.owners(of: path)
            guard !names.isEmpty else { continue }
            var isApproved = false
            var isCertain = true
            for name in names {
                switch CodeOwners.kind(of: name) {
                case .person(let login):
                    people.insert(login)
                    if approved.contains(login) { isApproved = true }
                case .team(let slug):
                    let team = teams[slug]
                    people.formUnion(team?.members ?? [])
                    if team?.isWhole != true {
                        if !unread.contains(name) { unread.append(name) }
                        if !approved.isEmpty { isCertain = false }
                    }
                    if !approved.isDisjoint(with: team?.members ?? []) { isApproved = true }
                case .address:
                    // GitHub knows whose address it is, and does not say.
                    if !approved.isEmpty { isCertain = false }
                }
            }
            guard !isApproved else { continue }
            if waiting[names] == nil { order.append(names) }
            waiting[names, default: ([], true)].files.append(path)
            if !isCertain { waiting[names]?.isCertain = false }
        }

        self.init(
            missing: order.compactMap { names in
                waiting[names].map { Missing(owners: names, files: $0.files, isCertain: $0.isCertain) }
            },
            people: people, unreadTeams: unread
        )
    }
}

extension CodeOwners {
    enum Kind: Equatable {
        case person(String), team(String), address
    }

    /// What a name in the file stands for: `@login`, `@org/team`, or the
    /// address of an account.
    static func kind(of name: String) -> Kind {
        guard name.hasPrefix("@") else { return .address }
        let bare = name.dropFirst().lowercased()
        return bare.contains("/") ? .team(bare) : .person(bare)
    }

    /// The teams that own any of these files, in lower case without `@`.
    func teams(of paths: [String]) -> [String] {
        var found: Set<String> = []
        for name in paths.flatMap(owners(of:)) {
            if case .team(let slug) = Self.kind(of: name) { found.insert(slug) }
        }
        return found.sorted()
    }
}

/// One thing between a pull request and its merge, in words.
public struct MergeHurdle: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// Somebody or something said no.
        case refused
        /// Has not happened yet.
        case waiting
        /// The app cannot tell.
        case unclear
    }

    public var id: String { text }
    public let kind: Kind
    public let text: String
    public let note: String?

    public init(_ kind: Kind, _ text: String, note: String? = nil) {
        self.kind = kind
        self.text = text
        self.note = note
    }

    /// Everything still in the way, refusals first.
    public static func all(
        for requirements: MergeRequirements, isDraft: Bool, detail: PullRequestDetail
    ) -> [MergeHurdle] {
        var found: [MergeHurdle] = []
        if isDraft { found.append(.init(.waiting, "Still a draft")) }
        if detail.mergeStatus == .conflicting || requirements.verdict == .conflicting {
            found.append(.init(.refused, "Conflicts with its base branch"))
        }
        found += reviews(requirements, detail)
        found += checks(requirements, detail)
        if requirements.needsSettledConversations, requirements.openConversations > 0 {
            let count = requirements.openConversations
            found.append(.init(
                .waiting, count == 1 ? "1 open conversation" : "\(count) open conversations",
                note: "This branch wants every conversation resolved."
            ))
        }
        if requirements.verdict == .behind {
            found.append(.init(
                .waiting, "Behind its base branch", note: "This branch only takes what is up to date with it."
            ))
        }
        // Where GitHub refuses and nothing above says why, that is said.
        if requirements.verdict == .blocked, found.isEmpty {
            found.append(.init(
                .unclear, "GitHub blocks the merge",
                note: "For a rule the app cannot name. The pull request on GitHub says which."
            ))
        }
        found += requirements.gaps.map { .init(.unclear, $0) }

        let order: [Kind] = [.refused, .waiting, .unclear]
        return order.flatMap { kind in found.filter { $0.kind == kind } }
    }

    private static func reviews(
        _ requirements: MergeRequirements, _ detail: PullRequestDetail
    ) -> [MergeHurdle] {
        var found: [MergeHurdle] = []
        if requirements.decision == .changesRequested {
            let names = detail.reviewers.filter { $0.state == .changesRequested }.map(\.name)
            found.append(.init(
                .refused, "Changes requested", note: names.isEmpty ? nil : "By " + names.joined(separator: ", ")
            ))
        }
        // GitHub's word that the reviews are in outranks our own reading of
        // CODEOWNERS.
        guard requirements.decision != .approved else { return found }

        if requirements.needsCodeOwners {
            for missing in requirements.owners?.missing ?? [] {
                let files = missing.files.count == 1
                    ? missing.files[0] : "\(missing.files.count) files"
                found.append(.init(
                    missing.isCertain ? .waiting : .unclear,
                    "Code owner review: " + missing.owners.joined(separator: " or "),
                    note: missing.isCertain
                        ? "For \(files)"
                        : "For \(files). Somebody has approved, and the app cannot tell whether they are one of them."
                ))
            }
        }
        let asked = detail.reviewers.filter { $0.isCodeOwner && $0.state == .pending }.map(\.name)
        if requirements.needsCodeOwners, !asked.isEmpty, !settles(requirements) {
            // GitHub asked them itself, whatever was made of the file.
            found.append(.init(
                .waiting, "Code owner review: " + asked.joined(separator: ", "),
                note: "GitHub has asked for it and has no answer yet."
            ))
        }
        let lacking = requirements.approvalsNeeded - requirements.approvers.count
        if lacking > 0 {
            found.append(.init(
                .waiting, lacking == 1 ? "1 more approval" : "\(lacking) more approvals",
                note: "\(requirements.approvers.count) of \(requirements.approvalsNeeded) are there."
            ))
        }
        if found.isEmpty, requirements.decision == .reviewRequired {
            found.append(.init(.waiting, "An approving review"))
        }
        return found
    }

    /// Whether CODEOWNERS was read well enough to say whose review is
    /// missing, so that a request nobody has to answer any more -- the
    /// second owner of a file the first one approved -- is left out.
    private static func settles(_ requirements: MergeRequirements) -> Bool {
        guard let owners = requirements.owners else { return false }
        return !owners.missing.isEmpty || (!requirements.approvers.isEmpty && owners.unreadTeams.isEmpty)
    }

    private static func checks(
        _ requirements: MergeRequirements, _ detail: PullRequestDetail
    ) -> [MergeHurdle] {
        var found = requirements.checks.compactMap { check -> MergeHurdle? in
            switch check.standing {
            case .passed: nil
            case .failed: .init(.refused, check.name, note: "A required check that did not pass")
            case .running: .init(.waiting, check.name, note: "A required check that is still running")
            case .missing: .init(.waiting, check.name, note: "A required check that has not reported yet")
            }
        }
        // The merge button here waits for every check, required or not.
        // Said, or the list would be empty above a button that is grey.
        let required = Set(requirements.checks.map(\.name))
        let failed = detail.failingChecks.filter { !required.contains($0.name) }.count
        let running = detail.runningChecks.filter { !required.contains($0.name) }.count
        let note = "Not required by GitHub, but Merge in this app waits for it."
        if failed > 0 {
            found.append(.init(
                .refused, failed == 1 ? "1 other check failed" : "\(failed) other checks failed", note: note
            ))
        }
        if running > 0 {
            found.append(.init(
                .waiting, running == 1 ? "1 other check is running" : "\(running) other checks are running",
                note: note
            ))
        }
        return found
    }
}
