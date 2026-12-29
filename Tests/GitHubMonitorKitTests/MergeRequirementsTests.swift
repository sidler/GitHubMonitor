import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Which code owners are still missing")
struct CodeOwnerCoverageTests {
    private let owners = CodeOwners("""
    /src/   @mira @Octo/Core
    /docs/  @noa
    /mail/  post@example.com
    """)

    private func coverage(
        _ paths: [String], approvers: [String] = [], teams: [String: CodeOwnerCoverage.Team] = [:]
    ) -> CodeOwnerCoverage {
        CodeOwnerCoverage(owners: owners, paths: paths, approvers: approvers, teams: teams)
    }

    @Test("Files are gathered by who may approve them, and unowned ones need nobody")
    func grouped() {
        let found = coverage(["src/a", "docs/x", "src/b", "README.md"], teams: ["octo/core": .init(members: [])])
        #expect(found.missing == [
            .init(owners: ["@mira", "@Octo/Core"], files: ["src/a", "src/b"]),
            .init(owners: ["@noa"], files: ["docs/x"]),
        ])
    }

    @Test("One owner is enough, by name or through a team")
    func approved() {
        #expect(coverage(["src/a"], approvers: ["Mira"]).missing.isEmpty)
        let team = ["octo/core": CodeOwnerCoverage.Team(members: ["Arun"])]
        #expect(coverage(["src/a"], approvers: ["arun"], teams: team).missing.isEmpty)
        #expect(coverage(["src/a"], approvers: ["noa"], teams: team).missing.first?.isCertain == true)
        #expect(coverage(["src/a"], teams: team).people == ["mira", "arun"])
    }

    @Test("What a team would not say is not made into a certainty")
    func unread() {
        #expect(coverage(["src/a"]).missing.first?.isCertain == true)
        let found = coverage(["src/a"], approvers: ["arun"])
        #expect(found.missing.first?.isCertain == false)
        #expect(found.unreadTeams == ["@Octo/Core"])
        let part = ["octo/core": CodeOwnerCoverage.Team(members: ["noa"], isWhole: false)]
        #expect(coverage(["src/a"], approvers: ["arun"], teams: part).missing.first?.isCertain == false)
        #expect(coverage(["mail/a"], approvers: ["arun"]).missing.first?.isCertain == false)
    }
}

@Suite("Reading what a branch requires")
struct MergeRequirementsQueryTests {
    private func read(
        _ node: [String: Any], failures: [GraphQLAnswer.Failure] = []
    ) throws -> MergeRequirements {
        try MergeRequirementsQuery.requirements(from: GraphQLAnswer(data: ["node": node], failures: failures))
    }

    private func checks(_ contexts: [[String: Any]], more: Bool = false) -> [String: Any] {
        ["nodes": [["commit": ["statusCheckRollup": ["contexts": [
            "pageInfo": ["hasNextPage": more], "nodes": contexts,
        ]]]]]]
    }

    @Test("Protection and rulesets add up, the stricter one counting")
    func rules() throws {
        let found = try read([
            "mergeStateStatus": "BLOCKED", "reviewDecision": "REVIEW_REQUIRED",
            "latestOpinionatedReviews": ["nodes": [
                ["state": "APPROVED", "author": ["login": "mira"]],
                ["state": "CHANGES_REQUESTED", "author": ["login": "noa"]],
            ]],
            "reviewThreads": ["nodes": [["isResolved": false], ["isResolved": true]]],
            "commits": checks([]),
            "baseRef": [
                "refUpdateRule": [
                    "requiredApprovingReviewCount": 1, "requiredStatusCheckContexts": ["build"],
                    "requiresCodeOwnerReviews": false, "requiresConversationResolution": true,
                ],
                "rules": ["nodes": [
                    ["parameters": ["requireCodeOwnerReview": true, "requiredApprovingReviewCount": 2]],
                    ["parameters": ["requiredStatusChecks": [["context": "lint"], ["context": "build"]]]],
                    ["parameters": NSNull()],
                ]],
            ],
        ])
        #expect(found.verdict == .blocked)
        #expect(found.approvers == ["mira"])
        #expect(found.approvalsNeeded == 2)
        #expect(found.needsCodeOwners)
        #expect(found.needsSettledConversations)
        #expect(found.openConversations == 1)
        #expect(found.checks == [
            .init(name: "build", standing: .missing), .init(name: "lint", standing: .missing),
        ])
        #expect(found.gaps.isEmpty)
    }

    @Test("A skipped check lets a merge through, a cancelled one does not")
    func standings() throws {
        let found = try read(["commits": checks([
            ["name": "a", "status": "COMPLETED", "conclusion": "SKIPPED", "isRequired": true],
            ["name": "b", "status": "COMPLETED", "conclusion": "CANCELLED", "isRequired": true],
            ["name": "c", "status": "IN_PROGRESS", "isRequired": true],
            ["context": "d", "state": "EXPECTED", "isRequired": true],
            ["name": "e", "status": "COMPLETED", "conclusion": "FAILURE", "isRequired": false],
        ])])
        #expect(found.checks.map(\.standing) == [.passed, .failed, .running, .running])
    }

    @Test("No check is called missing while some were not read")
    func paged() throws {
        let found = try read([
            "commits": checks([], more: true),
            "baseRef": ["refUpdateRule": ["requiredStatusCheckContexts": ["build"]]],
        ])
        #expect(found.checks.isEmpty)
        #expect(found.gaps.count == 1)
    }

    /// GitHub leaves `requiredStatusCheckContexts` empty where the branch
    /// itself names some.
    @Test("A check only the branch names is missed as well")
    func namedByBranch() throws {
        let branch = Data(#"{"protection":{"required_status_checks":{"contexts":["build","lint"]}}}"#.utf8)
        let named = try MergeRequirementsQuery.requiredChecks(from: branch)
        let answer = GraphQLAnswer(data: ["node": ["commits": checks([
            ["name": "build", "status": "COMPLETED", "conclusion": "SUCCESS", "isRequired": true],
        ])]], failures: [])
        #expect(try MergeRequirementsQuery.requirements(from: answer, named: named).checks == [
            .init(name: "build", standing: .passed), .init(name: "lint", standing: .missing),
        ])
        #expect(try MergeRequirementsQuery.requirements(from: answer, named: nil).gaps.count == 1)
        #expect(try MergeRequirementsQuery.requiredChecks(from: Data("{}".utf8)).isEmpty)
        #expect(MergeRequirementsQuery.branchURL(repository: "octo/server", branch: "release/8.2")?
            .absoluteString == "https://api.github.com/repos/octo/server/branches/release%2F8.2")
    }

    @Test("What GitHub refused is said, and a CODEOWNERS that is elsewhere is not")
    func refused() throws {
        #expect(try read([:], failures: [.init(message: "No.", path: ["node", "baseRef", "rules"])]).gaps.count == 1)
        #expect(try read([:], failures: [
            .init(
                message: "Could not resolve file for path 'CODEOWNERS'.",
                path: ["node", "baseRef", "target", "o1"], type: "NOT_FOUND"
            ),
        ]).gaps.isEmpty)
        #expect(throws: GitHubError.self) {
            try MergeRequirementsQuery.requirements(from: GraphQLAnswer(data: ["node": NSNull()], failures: []))
        }
    }

    @Test("A team is read whole, in part, or not at all")
    func teams() {
        let asked = ["octo/core", "octo/web", "octo/secret"]
        let found = MergeRequirementsQuery.teams(from: [
            "t0": ["team": ["members": ["totalCount": 1, "nodes": [["login": "Mira"]]]]],
            "t1": ["team": ["members": ["totalCount": 300, "nodes": [["login": "noa"]]]]],
            "t2": ["team": NSNull()],
        ], asked: asked)
        #expect(found == [
            "octo/core": .init(members: ["mira"]), "octo/web": .init(members: ["noa"], isWhole: false),
        ])
        #expect(MergeRequirementsQuery.teamVariables(asked)["s1"] as? String == "web")
    }
}

@Suite("What stands between a pull request and its merge")
struct MergeHurdleTests {
    private func detail(
        checks: [CheckRun] = [], reviewers: [ReviewerStatus] = [], merge: MergeStatus = .mergeable
    ) -> PullRequestDetail {
        PullRequestDetail(
            headBranch: "a", baseBranch: "main", additions: 1, deletions: 0, changedFiles: 1,
            totalComments: 0, mergeStatus: merge, checks: checks, reviewers: reviewers
        )
    }

    private func texts(_ requirements: MergeRequirements, _ detail: PullRequestDetail) -> [String] {
        MergeHurdle.all(for: requirements, isDraft: false, detail: detail).map(\.text)
    }

    private let mira = ReviewerStatus(
        name: "mira", avatarURL: nil, state: .pending, isTeam: false, isCodeOwner: true
    )

    @Test("Nothing in the way is an empty list")
    func clean() {
        #expect(texts(MergeRequirements(verdict: .clean, decision: .approved), detail()).isEmpty)
    }

    @Test("Refusals come before what is waited for")
    func order() {
        let requirements = MergeRequirements(
            verdict: .blocked, decision: .reviewRequired, approvers: ["noa"], approvalsNeeded: 2,
            needsCodeOwners: true,
            checks: [.init(name: "build", standing: .failed), .init(name: "lint", standing: .missing)],
            owners: CodeOwnerCoverage(missing: [.init(owners: ["@mira", "@octo/core"], files: ["src/a"])])
        )
        #expect(texts(requirements, detail(reviewers: [mira])) == [
            "build", "Code owner review: @mira or @octo/core", "1 more approval", "lint",
        ])
    }

    /// CODEOWNERS may be unreadable, or read wrongly. A request GitHub made
    /// itself is still there to go by.
    @Test("An owner GitHub asked is named without the file")
    func asked() {
        var requirements = MergeRequirements(decision: .reviewRequired, needsCodeOwners: true)
        #expect(texts(requirements, detail(reviewers: [mira])) == ["Code owner review: mira"])
        requirements.owners = CodeOwnerCoverage()
        #expect(texts(requirements, detail(reviewers: [mira])) == ["Code owner review: mira"])
        // Another owner has approved, and that is known: mira need not.
        requirements.approvers = ["noa"]
        #expect(texts(requirements, detail(reviewers: [mira])) == ["An approving review"])
        requirements.decision = .approved
        #expect(texts(requirements, detail(reviewers: [mira])).isEmpty)
    }

    @Test("A block nobody explains, and a check only the app waits for, are both said")
    func unexplained() {
        #expect(texts(MergeRequirements(verdict: .blocked), detail()) == ["GitHub blocks the merge"])
        let failing = detail(checks: [CheckRun(name: "extra", status: .failure)])
        #expect(texts(MergeRequirements(verdict: .unstable), failing) == ["1 other check failed"])
    }

    @Test("Owners are marked, and come first among those still asked")
    func marking() {
        let arun = ReviewerStatus(name: "Arun", avatarURL: nil, state: .pending, isTeam: false)
        let noa = ReviewerStatus(name: "noa", avatarURL: nil, state: .approved, isTeam: false)
        let marked = ReviewerStatus.marking([arun, mira, noa], owners: ["noa"])
        #expect(marked.map(\.name) == ["mira", "Arun", "noa"])
        #expect(marked.map(\.isCodeOwner) == [true, false, true])
    }

    @Test("GitHub's word on who was asked as an owner is read, reviewed already or not")
    func parsed() {
        let found = PullRequestDetailQuery.reviewers(from: [
            "latestReviews": ["nodes": [["state": "COMMENTED", "author": ["login": "mira"]]]],
            "reviewRequests": ["nodes": [
                ["asCodeOwner": true, "requestedReviewer": ["login": "mira"]],
                ["asCodeOwner": true, "requestedReviewer": ["name": "Core"]],
                ["asCodeOwner": false, "requestedReviewer": ["login": "noa"]],
            ]],
        ])
        #expect(found.map(\.name) == ["Core", "noa", "mira"])
        #expect(found.map(\.isCodeOwner) == [true, false, true])
    }
}
