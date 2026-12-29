import Foundation

/// Made-up content: what the app shows when it is launched with `--sample`
/// and nobody has a token, and what tests reach for when they need a row
/// that looks like a real one rather than four invented fields.
///
/// Everything here is fiction. The repositories and people do not exist,
/// which is the point: the app is developed against private repositories,
/// and screenshots and fixtures made from those would carry work that is
/// not ours to publish.
public enum SampleData {
    public static let viewer = "avery"

    public enum Repository {
        public static let platform = "octo/platform"
        public static let server = "octo/server"
        public static let toolkit = "octo/toolkit"
        public static let website = "octo/website"
    }

    /// Drawn faces, see `SampleAvatars`: nobody's photograph, and there
    /// without a token or a network.
    static func avatar(_ id: Int) -> URL? { SampleAvatars.url(id) }

    static func url(_ repository: String, _ number: Int) -> URL {
        URL(string: "https://github.com/\(repository)/pull/\(number)")!
    }

    static func ago(hours: Double) -> Date { .now.addingTimeInterval(-3600 * hours) }
    static func ago(days: Double) -> Date { .now.addingTimeInterval(-86400 * days) }
    static func ago(minutes: Double) -> Date { .now.addingTimeInterval(-60 * minutes) }

    // MARK: - Pull requests

    /// The queue of reviews asked of this person: one of everything a row
    /// can say, so no state of the row is only ever seen against the real
    /// API.
    public static func reviewsRequested() -> [PullRequestItem] {
        [
            PullRequestItem(
                id: "pr-482", number: 482,
                title: "Fix race condition in session handler",
                repository: Repository.server, author: "mira", authorAvatarURL: avatar(1),
                url: url(Repository.server, 482), isDraft: false,
                createdAt: ago(days: 11), updatedAt: ago(hours: 1),
                reviewDecision: .reviewRequired, checks: .success,
                mergeStatus: .conflicting,
                headCommit: headOf482,
                // Pushed to since, which is what the line over the diff is for.
                viewerReview: ViewerReview(
                    state: .commented, submittedAt: ago(hours: 2), commit: reviewedAt482
                ),
                isAutoMergeArmed: true,
                // Long enough to be called overdue under any sane threshold.
                reviewRequestedAt: ago(days: 9),
                reviews: ReviewTally(accepted: 0, declined: 0, pending: 2),
                links: [
                    ItemLink(
                        reference: ItemReference(repository: Repository.server, number: 318),
                        kind: .closes,
                        title: "Session table migration order is ambiguous",
                        url: url(Repository.server, 318)
                    ),
                ],
                linkedTotal: 2,
                size: PullRequestSize(additions: 202, deletions: 87, files: 8)
            ),
            PullRequestItem(
                id: "pr-77", number: 77,
                title: "Add a formatting ruleset to CI",
                repository: Repository.toolkit, author: "arun", authorAvatarURL: avatar(2),
                url: url(Repository.toolkit, 77), isDraft: true,
                createdAt: ago(days: 4), updatedAt: ago(days: 3),
                reviewDecision: .changesRequested, checks: .failure,
                mergeStatus: .mergeable,
                reviews: ReviewTally(accepted: 0, declined: 1, pending: 1),
                size: PullRequestSize(additions: 38, deletions: 4, files: 3)
            ),
            PullRequestItem(
                id: "pr-1204", number: 1204,
                title: "Bump dependencies for the new runtime",
                repository: Repository.toolkit, author: "dara", authorAvatarURL: avatar(3),
                url: url(Repository.toolkit, 1204), isDraft: false,
                createdAt: ago(days: 1), updatedAt: ago(hours: 0.2),
                reviewDecision: .reviewRequired, checks: .pending,
                mergeStatus: .mergeable,
                reviewRequestedAt: ago(days: 4),
                reviews: ReviewTally(accepted: 1, declined: 0, pending: 1),
                size: PullRequestSize(additions: 312, deletions: 298, files: 6)
            ),
            PullRequestItem(
                id: "pr-903", number: 903,
                title: "#611 Cache the rendered navigation between requests",
                repository: Repository.platform, author: "noor", authorAvatarURL: avatar(4),
                url: url(Repository.platform, 903), isDraft: false,
                createdAt: ago(days: 6), updatedAt: ago(hours: 5),
                reviewDecision: .approved, checks: .success,
                mergeStatus: .mergeable,
                reviewRequestedAt: ago(days: 2),
                reviews: ReviewTally(accepted: 2, declined: 0, pending: 0),
                links: [
                    ItemLink(
                        reference: ItemReference(repository: Repository.platform, number: 611),
                        kind: .closes,
                        title: "Navigation is rebuilt on every request",
                        url: url(Repository.platform, 611)
                    ),
                ],
                size: PullRequestSize(additions: 121, deletions: 46, files: 9)
            ),
            PullRequestItem(
                id: "pr-905", number: 905,
                title: "Drop the legacy importer",
                repository: Repository.platform, author: "mira", authorAvatarURL: avatar(1),
                url: url(Repository.platform, 905), isDraft: false,
                createdAt: ago(days: 2), updatedAt: ago(hours: 20),
                reviewDecision: .none, checks: .none,
                mergeStatus: .mergeable,
                reviewRequestedAt: ago(hours: 20),
                reviews: ReviewTally(accepted: 0, declined: 0, pending: 3),
                size: PullRequestSize(additions: 12, deletions: 1840, files: 27)
            ),
            PullRequestItem(
                id: "pr-118", number: 118,
                title: "Document the release checklist",
                repository: Repository.website, author: "arun", authorAvatarURL: avatar(2),
                url: url(Repository.website, 118), isDraft: false,
                createdAt: ago(days: 18), updatedAt: ago(days: 8),
                reviewDecision: .reviewRequired, checks: .success,
                mergeStatus: .mergeable,
                reviewRequestedAt: ago(days: 5),
                reviews: ReviewTally(accepted: 0, declined: 0, pending: 1),
                size: PullRequestSize(additions: 64, deletions: 8, files: 2)
            ),
        ]
    }

    /// This person's own work, so the pane that refuses to approve has
    /// something to refuse.
    public static func myPullRequests() -> [PullRequestItem] {
        [
            PullRequestItem(
                id: "pr-909", number: 909,
                title: "#615 Split the settings pane into tabs",
                repository: Repository.platform, author: viewer, authorAvatarURL: avatar(5),
                url: url(Repository.platform, 909), isDraft: false,
                createdAt: ago(days: 3), updatedAt: ago(hours: 3),
                reviewDecision: .reviewRequired, checks: .success,
                mergeStatus: .mergeable,
                viewerDidAuthor: true,
                reviews: ReviewTally(accepted: 1, declined: 0, pending: 2),
                links: [
                    ItemLink(
                        reference: ItemReference(repository: Repository.platform, number: 615),
                        kind: .closes,
                        title: "Settings has outgrown one pane",
                        url: url(Repository.platform, 615)
                    ),
                ],
                size: PullRequestSize(additions: 540, deletions: 212, files: 14)
            ),
            PullRequestItem(
                id: "pr-912", number: 912,
                title: "Retire the old chart colours",
                repository: Repository.platform, author: viewer, authorAvatarURL: avatar(5),
                url: url(Repository.platform, 912), isDraft: true,
                createdAt: ago(days: 1), updatedAt: ago(hours: 9),
                reviewDecision: .none, checks: .pending,
                mergeStatus: .mergeable,
                viewerDidAuthor: true,
                size: PullRequestSize(additions: 18, deletions: 73, files: 5)
            ),
        ]
    }

    // MARK: - Issues

    public static func issues() -> [IssueItem] {
        [
            IssueItem(
                id: "i-318", number: 318,
                title: "Session table migration order is ambiguous",
                repository: Repository.server, author: "mira", authorAvatarURL: avatar(1),
                url: url(Repository.server, 318),
                createdAt: ago(days: 9), updatedAt: ago(hours: 1.5),
                comments: 7,
                labels: [
                    IssueLabel(name: "bug", color: "d73a4a"),
                    IssueLabel(name: "needs decision", color: "fbca04"),
                ],
                milestone: "8.3",
                type: IssueType(name: "Bug", color: .red),
                links: [
                    ItemLink(
                        reference: ItemReference(repository: Repository.server, number: 482),
                        kind: .closes,
                        title: "Fix race condition in session handler",
                        url: url(Repository.server, 482),
                        state: .open
                    ),
                ],
                project: "Platform Board"
            ),
            IssueItem(
                id: "i-611", number: 611,
                title: "Navigation is rebuilt on every request",
                repository: Repository.platform, author: "noor", authorAvatarURL: avatar(4),
                url: url(Repository.platform, 611),
                createdAt: ago(days: 21), updatedAt: ago(hours: 6),
                comments: 3,
                labels: [IssueLabel(name: "performance", color: "0e8a16")],
                type: IssueType(name: "Task", color: .blue),
                links: [
                    ItemLink(
                        reference: ItemReference(repository: Repository.platform, number: 903),
                        kind: .closes,
                        title: "#611 Cache the rendered navigation between requests",
                        url: url(Repository.platform, 903),
                        state: .open
                    ),
                ],
                project: "Platform Board"
            ),
            IssueItem(
                id: "i-615", number: 615,
                title: "Settings has outgrown one pane",
                repository: Repository.platform, author: viewer, authorAvatarURL: avatar(5),
                url: url(Repository.platform, 615),
                createdAt: ago(days: 30), updatedAt: ago(days: 3),
                comments: 1,
                labels: [IssueLabel(name: "design", color: "c5def5")],
                type: IssueType(name: "Feature", color: .purple),
                // The one epic in the sample, so a list of them can be
                // read for who is nearly done without opening any.
                progress: SubIssueProgress(total: 11, completed: 6),
                project: "Roadmap"
            ),
            IssueItem(
                id: "i-91", number: 91,
                title: "Write down how a release is cut",
                repository: Repository.website, author: "arun", authorAvatarURL: avatar(2),
                url: url(Repository.website, 91),
                createdAt: ago(days: 30), updatedAt: ago(days: 2),
                labels: [IssueLabel(name: "documentation", color: "0075ca")]
            ),
            IssueItem(
                id: "i-94", number: 94,
                title: "Search returns nothing for hyphenated terms",
                repository: Repository.website, author: "dara", authorAvatarURL: avatar(3),
                url: url(Repository.website, 94),
                createdAt: ago(days: 5), updatedAt: ago(hours: 30),
                comments: 12,
                labels: [
                    IssueLabel(name: "bug", color: "d73a4a"),
                    IssueLabel(name: "good first issue", color: "7057ff"),
                ],
                type: IssueType(name: "Bug", color: .red),
                links: [
                    ItemLink(
                        reference: ItemReference(repository: Repository.website, number: 88),
                        kind: .closes,
                        title: "Normalise hyphens before indexing",
                        url: url(Repository.website, 88),
                        state: .merged
                    ),
                ]
            ),
        ]
    }

    // MARK: - What one issue is made of

    /// The epic: an issue with children under it, and a bar saying how far
    /// through them it is.
    ///
    /// Eleven children with eight of them listed, because that is the shape
    /// the pane has to cope with -- GitHub's count is of all of them and
    /// the rows stop at a limit, so the pane says how many it is not
    /// showing rather than letting the list look complete.
    public static func epicDetail() -> IssueDetail {
        IssueDetail(
            body: """
                Settings started as one pane and now answers five different
                questions. Each of these is a piece of pulling it apart; the
                last of them is the one that can only be done once the rest
                are in.
                """,
            comments: [
                IssueComment(
                    id: "ic1", author: "noor", avatarURL: avatar(4),
                    createdAt: ago(days: 4),
                    body: "The token tab is the one people actually look for. Put it first?"
                ),
            ],
            totalComments: 1,
            labels: [IssueLabel(name: "design", color: "c5def5")],
            subIssues: [
                child(616, "Split the account settings out", .closed),
                child(617, "Lists get a pane of their own", .closed),
                child(618, "Drag to reorder the lists", .closed),
                child(619, "Write the lists to a file and read them back", .closed),
                child(620, "Move the repository filter beside the mentions", .closed),
                child(621, "Say what the last refresh cost", .closed),
                child(622, "A tab for the requests, with what came back", .open),
                child(623, "Remember which tab was last open", .open),
            ],
            progress: SubIssueProgress(total: 11, completed: 6),
            assignees: ["noor"],
            projects: [board(status: "In Progress")]
        )
    }

    /// A board with the ids a column change needs, so the sample can be
    /// moved about like the real thing.
    /// The columns a sample board has, in GitHub's own colours.
    static let columns = [
        ProjectStatus(id: "opt_todo", name: "Todo", color: .gray),
        ProjectStatus(id: "opt_progress", name: "In Progress", color: .yellow),
        ProjectStatus(id: "opt_review", name: "Code Review", color: .purple),
        ProjectStatus(id: "opt_done", name: "Done", color: .green),
    ]

    static func board(
        title: String = "Platform Board",
        status: String? = "In Progress",
        item: String = "PVTI_sample_platform"
    ) -> LinkedProject {
        LinkedProject(
            title: title,
            status: status,
            projectID: "PVT_sample",
            itemID: item,
            statusFieldID: "PVTSSF_sample_status",
            statusOptionID: columns.first { $0.name == status }?.id,
            statuses: columns
        )
    }

    /// A child: the far more common case, where what matters is what the
    /// issue is part of rather than what is under it.
    public static func childDetail() -> IssueDetail {
        IssueDetail(
            body: """
                The navigation is rendered from scratch on every request,
                including the parts that cannot have changed since the last
                deploy.
                """,
            comments: [],
            totalComments: 3,
            labels: [IssueLabel(name: "performance", color: "0e8a16")],
            parent: RelatedIssue(
                number: 604,
                title: "Make a cold page load under 200 ms",
                repository: Repository.platform,
                url: url(Repository.platform, 604),
                state: .open,
                type: IssueType(name: "Epic", color: .purple)
            ),
            state: .closed,
            assignees: ["arun", "mira"],
            // Two of them, which is the case the chips have to survive: a
            // ticket sits on the team's board and on the roadmap at once.
            // The roadmap keeps its missing column, which is the other
            // case worth having in the sample.
            projects: [
                board(title: "Roadmap", status: nil, item: "PVTI_sample_roadmap"),
                board(status: "Code Review", item: "PVTI_sample_611"),
            ]
        )
    }

    private static func child(
        _ number: Int, _ title: String, _ state: LinkedSummary.State
    ) -> RelatedIssue {
        RelatedIssue(
            number: number,
            title: title,
            repository: Repository.platform,
            url: url(Repository.platform, number),
            state: state,
            type: IssueType(name: "Task", color: .blue)
        )
    }

    // MARK: - What is known around the diff

    static let headOf482 = "22da5a177503201b9cbbe78802da6353299f74df"
    static let baseOf482 = "9f1c3b5d7e90a2b4c6d8e0f1a3b5c7d9e1f30527"
    /// The commit the sample's own review was given on.
    static let reviewedAt482 = "7b20e4d8a9c0b1d2e3f405162738495a6b7c8d9e"

    static func mergeRequirements() -> MergeRequirements {
        MergeRequirements(
            verdict: .conflicting, decision: .reviewRequired, approvalsNeeded: 1, needsCodeOwners: true,
            checks: [
                .init(name: "unit tests", standing: .passed),
                .init(name: "static analysis", standing: .passed),
                .init(name: "migrations", standing: .missing),
            ],
            owners: CodeOwnerCoverage(
                missing: [.init(
                    owners: ["@octo/sessions"],
                    files: ["src/Session/SessionHandler.php", "src/Session/migrations.yml"]
                )],
                people: ["arun"]
            )
        )
    }

    static func reviewFacts() -> ReviewFacts {
        ReviewFacts(
            commit: headOf482, base: baseOf482,
            generated: ["composer.lock": true],
            owned: [
                "src/Session/SessionHandler.php": ["@octo/sessions"],
                "src/Session/migrations.yml": ["@octo/sessions"],
            ]
        )
    }

    /// What was pushed after that review: one file of the eight.
    static func changesSinceReview() -> [ReviewSpan: SpanChanges] {
        let span = ReviewSpan(repository: Repository.server, from: reviewedAt482, to: headOf482)
        return [span: .files(changedFiles().filter { $0.path == "src/Filter/UserFilter.php" })]
    }

    static func checkAnnotations() -> CheckAnnotations {
        CheckAnnotations(commit: headOf482, all: [
            CheckAnnotation(
                id: "a1", check: "static analysis", level: .warning,
                path: "src/Filter/UserFilter.php", line: 13, title: nil,
                message: "Property UserFilter::$login is never empty here. Drop the default or allow null."
            ),
            CheckAnnotation(
                id: "a2", check: "static analysis", level: .warning,
                path: "src/Filter/SessionFilter.php", line: 14, title: nil,
                message: "Property SessionFilter::$clock is never written, only read."
            ),
        ])
    }

    /// Who wrote the lines of the two filters, before this pull request
    /// and in it.
    static func lineOrigins() -> [FileAtCommit: LineOriginsState] {
        func origin(
            _ lines: ClosedRange<Int>, _ commit: String, _ headline: String, _ author: String,
            _ avatarID: Int, _ date: Date, _ pull: (Int, String)
        ) -> LineOrigin {
            LineOrigin(
                lines: lines, abbreviated: commit, headline: headline, author: author,
                avatarURL: avatar(avatarID), date: date,
                url: URL(string: "https://github.com/\(Repository.server)/commit/\(commit)"),
                pullRequest: .init(
                    number: pull.0, title: pull.1, url: url(Repository.server, pull.0)
                )
            )
        }
        let race = (482, "Fix race condition in session handler")
        let teams = (377, "Match a review asked of a team")
        let filters = (96, "Filters for the session list")
        func lock(_ lines: ClosedRange<Int>) -> LineOrigin {
            origin(lines, "a3f91c2", "Take the lock before reading the session row", "mira", 1, ago(hours: 3), race)
        }
        func review(_ lines: ClosedRange<Int>) -> LineOrigin {
            origin(lines, "1c8dd90", "Review: use array_key_exists for the null id", "arun", 2, ago(hours: 1), race)
        }
        func first(_ lines: ClosedRange<Int>) -> LineOrigin {
            origin(lines, "e04b7d1", "Filters for the session list", "dara", 3, ago(days: 640), filters)
        }
        func team(_ lines: ClosedRange<Int>) -> LineOrigin {
            origin(lines, "58c2fa9", "Match a review asked of a team", "noor", 4, ago(days: 121), teams)
        }
        func new(_ path: String) -> FileAtCommit { FileAtCommit(commit: headOf482, path: path) }
        func old(_ path: String) -> FileAtCommit { FileAtCommit(commit: baseOf482, path: path) }
        let user = "src/Filter/UserFilter.php"
        let session = "src/Filter/SessionFilter.php"
        return [
            new(user): .loaded([first(1...7), lock(8...8), review(9...12), lock(13...21), review(22...31), team(32...39)]),
            old(user): .loaded([first(1...8), team(9...9), first(10...14), team(15...22)]),
            new(session): .loaded([first(1...11), lock(12...17), review(18...26), lock(27...36), first(37...41)]),
            old(session): .loaded([first(1...16), team(17...17), first(18...23)]),
        ]
    }

    // MARK: - What one pull request is made of

    /// The description behind `pr-482`, written the way real ones are: a
    /// heading, a table, a checklist and numbers in prose, so the Markdown
    /// and the link reading are both exercised.
    public static let description = """
    ## What this fixes

    Two requests arriving together both wrote a session row, and
    the unique index added in 8.3 turned the second one into a
    fatal error.

    | Case | Before | After |
    | --- | --- | --- |
    | New session | insert | insert |
    | Known session | insert, fails | update |

    - [x] Covered by `SessionHandlerTest`
    - [ ] Needs the migration to have run
    - Ticked and plain in one list, which is what GitHub does

    A small picture stays small — a badge blown up to the width of the
    pane is not a bigger badge:

    ![a small one](https://avatars.example/6?s=48)

    The tag GitHub writes when a file is dragged into the box:

    <img width="1295" alt="Image" src="https://avatars.example/6?s=400" />

    And one nothing can fetch, which becomes a way to the browser:

    ![a picture nobody can reach](https://github.com/user-attachments/assets/00000000-0000-0000-0000-000000000000)

    Related to #4712, and blocked by #9999 until that is decided.
    """

    /// What the sample's pull request stands on, newest first -- the
    /// order the pane shows them in.
    public static func commits() -> [PullRequestCommit] {
        [
            PullRequestCommit(
                oid: "22da5a177503201b9cbbe78802da6353299f74df",
                abbreviated: "22da5a1",
                headline: "Merge branch 'main' into fix/session-handler-race",
                author: "mira", avatarURL: avatar(1),
                committedAt: ago(minutes: 57), checks: .success,
                url: URL(string: "https://github.com/octo/server/commit/22da5a1")
            ),
            PullRequestCommit(
                oid: "1c8dd904f1b2c3d4e5f60718293a4b5c6d7e8f90",
                abbreviated: "1c8dd90",
                headline: "Review: use array_key_exists for the null id",
                author: "arun", avatarURL: avatar(2),
                committedAt: ago(hours: 1), checks: .pending,
                url: URL(string: "https://github.com/octo/server/commit/1c8dd90")
            ),
            PullRequestCommit(
                oid: "7b20e4d8a9c0b1d2e3f405162738495a6b7c8d9e",
                abbreviated: "7b20e4d",
                headline: "Add a regression test for two writers",
                author: "mira", avatarURL: avatar(1),
                committedAt: ago(hours: 2), checks: .success,
                url: URL(string: "https://github.com/octo/server/commit/7b20e4d")
            ),
            PullRequestCommit(
                oid: "a3f91c20b1d2e3f405162738495a6b7c8d9e0f12",
                abbreviated: "a3f91c2",
                headline: "Take the lock before reading the session row",
                author: "mira", avatarURL: avatar(1),
                committedAt: ago(hours: 3), checks: .failure,
                url: URL(string: "https://github.com/octo/server/commit/a3f91c2")
            ),
        ]
    }

    public static func detail() -> PullRequestDetail {
        PullRequestDetail(
            headBranch: "fix/session-handler-race",
            baseBranch: "main",
            additions: 202, deletions: 87, changedFiles: 8,
            totalComments: 4,
            // The conversation tab, which the pane counted long before it
            // could show it.
            comments: [
                IssueComment(
                    id: "pr-comment-1", author: "arun", avatarURL: avatar(2),
                    createdAt: ago(hours: 5),
                    body: "Is the lock held for the whole write, or only for the "
                        + "`insert`? The migration note in #318 reads as though it "
                        + "has to cover both.",
                    reactions: [Reaction(kind: .eyes, count: 1, isMine: false)],
                    canReact: true
                ),
                IssueComment(
                    id: "pr-comment-2", author: "mira", avatarURL: avatar(1),
                    createdAt: ago(hours: 4),
                    body: "Both now. I moved the `begin` up — see "
                        + "`SessionHandler::write`.",
                    reactions: [
                        Reaction(kind: .thumbsUp, count: 2, isMine: true),
                        Reaction(kind: .rocket, count: 1, isMine: false),
                    ],
                    canReact: true
                ),
            ],
            // What the sample's review threads add up to, so the pane and
            // the diff beside it agree -- which they did not when the pane
            // counted only the conversation tab.
            reviewConversations: 4,
            body: description,
            mergeStatus: .conflicting,
            checks: [
                CheckRun(name: "unit tests", status: .success),
                CheckRun(name: "static analysis", status: .success),
            ],
            reviewers: [
                ReviewerStatus(
                    name: "arun", avatarURL: avatar(2), state: .pending, isTeam: false, isCodeOwner: true
                ),
                // One review GitHub set aside, so the way back from a
                // dismissed one has somewhere to be drawn.
                ReviewerStatus(name: "dara", avatarURL: avatar(3), state: .dismissed, isTeam: false),
            ],
            // What somebody wrote when they sent their review. It hangs
            // on no line, so the conversation page is the only place in
            // the app it can be read.
            summaries: [
                ReviewSummary(
                    author: "dara",
                    avatarURL: avatar(3),
                    state: .changesRequested,
                    submittedAt: ago(hours: 20),
                    body: "The locking reads right now. I would still rather the "
                        + "migration registry landed first \u{2014} see #318. Happy to "
                        + "look again once that is in."
                ),
            ],
            // Ids as GitHub gives them, not names: the mutations that set
            // and clear labels will not take a name, and a sample whose
            // labels could never be taken off would be the wrong shape to
            // build the picker against.
            labels: [
                IssueLabel(id: "LA_1", name: "bug", color: "d73a4a"),
                IssueLabel(id: "LA_2", name: "session", color: "0e8a16"),
                IssueLabel(id: "LA_3", name: "needs decision", color: "fbca04"),
            ],
            commitCount: 4
        )
    }

    /// A review somebody has started and not sent.
    ///
    /// Here because it is a state of the app with no other way to reach
    /// it: a remark written into the diff is invisible until somebody
    /// writes one, and the whole point of it is what it looks like
    /// sitting there unsent.
    public static func reviewDraft() -> ReviewDraft {
        ReviewDraft(
            pullRequestID: "pr-482",
            commit: headOf482,
            comments: [
                DraftComment(
                    path: "src/Filter/UserFilter.php",
                    line: 18,
                    side: .new,
                    body: "`strcasecmp` only folds ASCII. Fine for logins, but a test would pin it down."
                )
            ],
            // The two texts the conversation page holds, so that page
            // opens showing what a half-written review already says
            // about the whole rather than two empty boxes.
            body: "Two small things on the filter; the locking itself reads right.",
            conversation: "Rebasing this on main once #318 is in."
        )
    }

    /// What a repository offers, for the label picker.
    ///
    /// More than the pull request carries, and more than fit the list, so
    /// both of the things the picker has to get right -- ticking the ones
    /// already on, and saying when it is showing only part of the set --
    /// can be seen without an account.
    /// The people the sample's repository can be told about.
    ///
    /// The authors and reviewers the rest of the sample already names,
    /// so a mention typed into a sample diff completes to somebody who
    /// appears in it -- plus enough others to make the list a list.
    public static func mentionCatalogue() -> MentionQuery.Catalogue {
        let people: [(String, String?)] = [
            ("mira", "Mira Hollanda"),
            ("noor", "Noor Siddiqui"),
            ("arun", "Arun Patel"),
            ("dara", "Dara Olusegun"),
            ("annika", "Annika Roth"),
            ("tomasz", "Tomasz Nowak"),
            ("susanne", nil),
            ("roman", "Roman Vogel"),
        ]
        return MentionQuery.Catalogue(
            users: people.map { MentionableUser(login: $0.0, name: $0.1) },
            total: people.count
        )
    }

    public static func labelCatalogue() -> LabelQuery.Catalogue {
        // Named ones first, so the ticks and the colours can be looked
        // at; then enough filler to overrun the list, because a real
        // repository answers with sixty of a hundred and seventy and the
        // picker has to stand up to that. Six of them never did.
        let named = [
            IssueLabel(id: "LA_1", name: "bug", color: "d73a4a"),
            IssueLabel(id: "LA_4", name: "documentation", color: "0075ca"),
            IssueLabel(id: "LA_3", name: "needs decision", color: "fbca04"),
            IssueLabel(id: "LA_5", name: "performance", color: "0e8a16"),
            IssueLabel(id: "LA_2", name: "session", color: "0e8a16"),
            IssueLabel(id: "LA_6", name: "wontfix", color: "ffffff"),
        ]
        let colours = ["5319e7", "1d76db", "b60205", "0e8a16", "fbca04", "c5def5"]
        let more = (1...54).map { index in
            IssueLabel(
                id: "LA_F\(index)",
                name: "area: module \(index)",
                color: colours[index % colours.count]
            )
        }
        return LabelQuery.Catalogue(labels: named + more, total: 174)
    }

    /// One small patch, one large enough to stay folded, and a tree deep
    /// enough for the file index to have something to collapse.
    /// Assembles a patch long enough to outrun the column it is read in.
    ///
    /// Written as lists of lines rather than one long string literal: a
    /// forty-line patch inside a Swift string is unreadable in the one place
    /// it has to be maintained.
    private static func longPatch(
        header: String, removed: [String], added: [String], context: [String]
    ) -> String {
        ([header]
            + removed.map { "-" + $0 }
            + added.map { "+" + $0 }
            + context.map { " " + $0 }
        ).joined(separator: "\n")
    }

    public static func changedFiles() -> [ChangedFile] {
        [
            ChangedFile(
                path: "src/Session/SessionHandler.php",
                additions: 6, deletions: 2, change: .modified,
                patch: """
                @@ -118,8 +118,12 @@ class SessionHandler implements SessionHandlerInterface
                     public function write(string $id, string $data): bool
                     {
                -        $this->connection->insert(self::TABLE, ['id' => $id]);
                -        return true;
                +        // The unique index fails on rows written before 8.3.
                +        if ($this->connection->has(self::TABLE, $id)) {
                +            return $this->connection->update(self::TABLE, ['data' => $data]);
                +        }
                +
                +        return $this->connection->insert(self::TABLE, ['id' => $id, 'data' => $data]);
                     }
                """,
                blob: handlerBlob
            ),
            ChangedFile(
                path: "src/Session/migrations.yml",
                additions: 2, deletions: 0, change: .modified,
                patch: "@@ -4,2 +4,4 @@\n order:\n   - Migration20260901120000\n+  - Migration20260901123000\n+  # runs after the column exists\n",
                blob: migrationsBlob
            ),
            // Two long patches in a row, deliberately. A file taller than
            // the column is the only way to be reading the middle of one,
            // and two of them in sequence is what it takes to see where the
            // scroll lands when the first is folded away.
            ChangedFile(
                path: "src/Filter/SessionFilter.php",
                additions: 25, deletions: 7, change: .modified,
                patch: longPatch(
                    header: "@@ -12,24 +12,46 @@ class SessionFilter",
                    removed: [
                        "    public $id;",
                        "    public $data;",
                        "",
                        "    public function matches($row)",
                        "    {",
                        "        return $row['id'] == $this->id;",
                        "    }",
                    ],
                    added: [
                        "    public string $id = '';",
                        "    public string $data = '';",
                        "    private ?Clock $clock = null;",
                        "",
                        "    public function matches(array $row): bool",
                        "    {",
                        "        if (!isset($row['id'])) {",
                        "            return false;",
                        "        }",
                        "",
                        "        // Compare as strings: the column is a char(36)",
                        "        // and PHP would otherwise read '0e123' as a float.",
                        "        if ((string) $row['id'] !== $this->id) {",
                        "            return false;",
                        "        }",
                        "",
                        "        return $this->notExpired($row);",
                        "    }",
                        "",
                        "    private function notExpired(array $row): bool",
                        "    {",
                        "        $clock = $this->clock ?? new SystemClock();",
                        "",
                        "        return $row['expires_at'] > $clock->now();",
                        "    }",
                    ],
                    context: [
                        "    public function describe(): string",
                        "    {",
                        "        return sprintf('session %s', $this->id);",
                        "    }",
                        "}",
                    ]
                )
            ),
            ChangedFile(
                path: "src/Filter/UserFilter.php",
                additions: 24, deletions: 7, change: .modified,
                patch: longPatch(
                    header: "@@ -8,18 +8,38 @@ class UserFilter",
                    removed: [
                        "#[ModuleId('_system_module_id_')]",
                        "    public $login;",
                        "",
                        "    public function matches($row)",
                        "    {",
                        "        return $row['login'] == $this->login;",
                        "    }",
                    ],
                    added: [
                        "#[ModuleId(_system_module_id_)]",
                        // A docblock whose prose is made of words that are
                        // also PHP keywords. It is here to be looked at:
                        // fed to the highlighter a line at a time, every
                        // line after the first used to come out as code.
                        "    /**",
                        "     * The login this filter matches, and the teams it falls back",
                        "     * to for a review asked of a team rather than of a person.",
                        "     */",
                        "    public string $login = '';",
                        "    private array $teams = [];",
                        "",
                        "    public function matches(array $row): bool",
                        "    {",
                        "        if (strcasecmp($row['login'], $this->login) === 0) {",
                        "            return true;",
                        "        }",
                        "",
                        "        // A review asked of a team names the team, not",
                        "        // the person, so the teams have to be checked too.",
                        "        foreach ($this->teams as $team) {",
                        "            if (in_array($row['login'], $team->members(), true)) {",
                        "                return true;",
                        "            }",
                        "        }",
                        "",
                        "        return false;",
                        "    }",
                    ],
                    context: [
                        "    public function withTeams(array $teams): self",
                        "    {",
                        "        $copy = clone $this;",
                        "        $copy->teams = $teams;",
                        "",
                        "        return $copy;",
                        "    }",
                        "}",
                    ]
                )
            ),
            // A file this pull request moved, carrying a conversation on
            // one of its removed lines. GitHub files such a remark under
            // the name the file had before the move, so this is the one
            // case where a thread's path is not the path the diff draws.
            ChangedFile(
                path: "src/Filter/SessionIdFilter.php",
                additions: 1, deletions: 9, change: .renamed,
                // The method it loses is the one `SessionFilter` gains, so
                // there is a move for the diff to find.
                patch: """
                @@ -14,13 +14,5 @@ class SessionIdFilter
                     public function matches(array $row): bool
                     {
                -        #[Deprecated]
                -        return (int) $row['id'] === $this->id;
                +        return $row['id'] === $this->id;
                     }
                -
                -    private function notExpired(array $row): bool
                -    {
                -        $clock = $this->clock ?? new SystemClock();
                -
                -        return $row['expires_at'] > $clock->now();
                -    }
                 }
                """,
                previousPath: "src/Session/LegacySessionFilter.php"
            ),
            ChangedFile(
                path: "README.md",
                additions: 2, deletions: 0, change: .modified,
                patch: "@@ -1,2 +1,4 @@\n # Platform\n+\n+Requires the 8.4 runtime.\n"
            ),
            // Written by a tool, so it starts folded.
            ChangedFile(
                path: "composer.lock",
                additions: 2, deletions: 2, change: .modified,
                patch: """
                @@ -211,8 +211,8 @@
                         {
                             "name": "octo/clock",
                -            "version": "1.3.0",
                -            "reference": "5e1b0c7a",
                +            "version": "1.4.0",
                +            "reference": "c92f4d10",
                             "type": "library"
                         },
                """
            ),
            ChangedFile(
                path: "tests/Session/SessionHandlerTest.php",
                additions: 140, deletions: 60, change: .modified,
                patch: "@@ -1,200 +1,280 @@\n"
                    + Array(repeating: "+        $this->assertTrue(true);", count: 40)
                        .joined(separator: "\n")
            ),
        ]
    }

    /// One file ticked off, one changed since it was ticked, and the rest
    /// untouched -- all three states the diff has to draw.
    /// The file the patch above is a patch of, so the rows that fetch the
    /// code around a hunk have somewhere to fetch from without a token.
    ///
    /// Long enough on both sides of the hunk that the gaps are worth
    /// opening: GitHub sends lines 118 to 129 and says nothing about the
    /// hundred and seventeen above or the thirty below.
    public static let handlerBlob = "sample-handler-blob"

    public static func handlerFile() -> FileContent {
        var lines: [String] = [
            "<?php",
            "",
            "namespace Octo\\Server\\Session;",
            "",
            "use Octo\\Server\\Database\\Connection;",
            "",
            "/**",
            " * Keeps a session in the database rather than on disk, so any",
            " * machine behind the balancer can answer any request.",
            " */",
            "class SessionHandler implements SessionHandlerInterface",
            "{",
            "    private const TABLE = 'sessions';",
            "",
            "    public function __construct(private Connection $connection)",
            "    {",
            "    }",
            "",
        ]
        // Filler, so the gaps are long enough to be worth opening.
        while lines.count < 117 {
            let n = lines.count
            lines.append("    // line \(n + 1) of the file, left out of the patch")
        }
        lines += [
            "    public function write(string $id, string $data): bool",
            "    {",
            "        // The unique index fails on rows written before 8.3.",
            "        if ($this->connection->has(self::TABLE, $id)) {",
            "            return $this->connection->update(self::TABLE, ['data' => $data]);",
            "        }",
            "",
            "        return $this->connection->insert(self::TABLE, ['id' => $id, 'data' => $data]);",
            "    }",
            "",
            "    public function destroy(string $id): bool",
            "    {",
            "        return $this->connection->delete(self::TABLE, $id);",
            "    }",
            "",
            "    public function gc(int $lifetime): int",
            "    {",
            "        return $this->connection->purge(self::TABLE, $lifetime);",
            "    }",
            "}",
        ]
        return .text(FileText(lines.joined(separator: "\n")))
    }

    /// A blob the sample can hand back a whole file for, so the rows
    /// that fetch the code around a hunk can be worked without a token.
    public static let migrationsBlob = "sample-migrations-blob"

    /// What that file looks like in full. The patch above accounts for
    /// lines four and five; everything else here is what the gaps hold.
    public static func migrationsFile() -> FileContent {
        .text(FileText("""
        # Applied in the order below. Do not reorder by hand: the
        # numbers are timestamps and the runner trusts them.
        schema: 3

        order:
          - Migration20260901120000
          - Migration20260901123000
          # runs after the column exists
          - Migration20260902090000
          - Migration20260902143000
          - Migration20260903101500

        # Anything under this line has already run everywhere and is
        # kept so a fresh database can be built from nothing.
        applied:
          - Migration20260814090000
          - Migration20260815113000
          - Migration20260816154500
        """))
    }

    public static func viewedFiles() -> [String: FileViewedState] {
        [
            "src/Session/migrations.yml": .viewed,
            "src/Filter/UserFilter.php": .dismissed,
        ]
    }

    /// Conversations on the diff, covering the three kinds the overlay has
    /// to draw: one still open, one resolved and therefore folded away, and
    /// one GitHub can no longer place because the code it was about has
    /// since been rewritten.
    public static func reviewThreads() -> [ReviewThread] {
        [
            ReviewThread(
                id: "thread-1",
                path: "src/Filter/UserFilter.php",
                line: 14,
                side: .new,
                isResolved: false,
                isOutdated: false,
                comments: [
                    IssueComment(
                        id: "comment-1",
                        author: "arun",
                        avatarURL: avatar(2),
                        createdAt: Date().addingTimeInterval(-3 * 3600),
                        body: "`strcasecmp` on a login is right, but this will "
                            + "also match an account that was renamed. Worth a "
                            + "lookup by id instead?"
                    ),
                    IssueComment(
                        id: "comment-2",
                        author: viewer,
                        avatarURL: avatar(5),
                        createdAt: Date().addingTimeInterval(-2 * 3600),
                        body: "The id is not in the row here \u{2014} it comes from "
                            + "the search API, which only gives the login."
                    ),
                ]
            ),
            ReviewThread(
                id: "thread-2",
                path: "src/Session/SessionHandler.php",
                line: 120,
                side: .new,
                isResolved: true,
                isOutdated: false,
                comments: [
                    IssueComment(
                        id: "comment-3",
                        author: "noor",
                        avatarURL: avatar(3),
                        createdAt: Date().addingTimeInterval(-26 * 3600),
                        body: "Does the unique index cover `data` as well?"
                    ),
                    IssueComment(
                        id: "comment-4",
                        author: "mira",
                        avatarURL: avatar(1),
                        createdAt: Date().addingTimeInterval(-25 * 3600),
                        body: "Only `id`. That is the whole bug."
                    ),
                ]
            ),
            ReviewThread(
                id: "thread-3",
                path: "src/Filter/SessionFilter.php",
                line: nil,
                side: .new,
                isResolved: false,
                isOutdated: true,
                comments: [
                    IssueComment(
                        id: "comment-5",
                        author: "dara",
                        avatarURL: avatar(4),
                        createdAt: Date().addingTimeInterval(-4 * 24 * 3600),
                        body: "This compared the ids as numbers, which made "
                            + "`0e123` equal to zero. Please keep them strings."
                    )
                ],
                // The ordinary shape of an answered remark: the code was
                // changed to settle it, which is exactly what makes
                // GitHub drop the line and leave only the one it was
                // written against -- and the stored hunk, which is what
                // the diff now draws in its place.
                originalLine: 20,
                hunk: "@@ -28,7 +28,7 @@ final class SessionFilter\n"
                    + "     public function matches(array $row): bool\n"
                    + "     {\n"
                    + "-        return $row['session_id'] == $this->id;"
            ),
            // On a removed line of a file the pull request renamed, and
            // so filed under the name that file no longer has. It is the
            // one thread here whose path matches no file in the diff
            // until the rename is followed.
            ReviewThread(
                id: "thread-4",
                path: "src/Session/LegacySessionFilter.php",
                line: 17,
                side: .old,
                isResolved: false,
                isOutdated: false,
                comments: [
                    IssueComment(
                        id: "comment-6",
                        author: "mira",
                        avatarURL: avatar(1),
                        createdAt: Date().addingTimeInterval(-5 * 3600),
                        body: "Why do these two go? The cast was load-bearing "
                            + "for the legacy rows."
                    )
                ]
            ),
        ]
    }

    /// A review the size of a real refactoring: forty-three files and a
    /// couple of thousand changed lines.
    ///
    /// Here rather than only in the tests because the thing it is for --
    /// whether the diff still scrolls smoothly -- cannot be measured
    /// anywhere but in the running window. `--big` opens the overlay on
    /// it.
    /// One file of the size that made the diff judder: two thousand
    /// lines of patch with a thousand changed lines in them.
    ///
    /// The rest of the large sample is forty-three files of about a
    /// hundred lines each, which is the shape of a refactoring and says
    /// nothing about a single enormous file. Both are worth having.
    public static func hugeFile() -> ChangedFile {
        var lines = ["@@ -1,2000 +1,2000 @@ class GeneratedReportBuilder"]
        for i in 0..<1000 {
            lines.append("-        $this->row[\(i)] = $old->value(\(i), self::LEGACY);")
            lines.append("+        $this->row[\(i)] = $new->total(\(i), self::CURRENT);")
        }
        return ChangedFile(
            path: "core/module_reports/src/Builder/GeneratedReportBuilder.php",
            additions: 1000, deletions: 1000, change: .modified,
            patch: lines.joined(separator: "\n")
        )
    }

    public static func largeDiff() -> [ChangedFile] {
        // Paths as deep as a real module gets. Three levels was the shape
        // of the first version of this, and at three levels the list looks
        // fine however it is indented -- which is exactly why it hid the
        // problem it was supposed to show.
        let areas = [
            "src/Controller/Module/Action",
            "src/Controller/Module",
            "src/View/FormGenerator",
            "src/Service",
            "src/Repository",
            "src/Model",
            "tests/Unit/Controller/Module/Action",
            "tests/Unit/Service",
            "resources/js",
            "config",
        ]
        let modules = ["module_integrated_bia_pra", "module_infosec", "module_bcm"]
        return (0..<43).map { index in
            let area = areas[index % areas.count]
            var lines: [String] = []
            // Several hunks per file, which is what a refactoring looks
            // like and what multiplies the scrolling columns two layouts
            // need. One hunk per file hid that entirely.
            for hunk in 0..<(3 + index % 4) {
                let at = 40 + hunk * 120
                lines.append("@@ -\(at),\(6 + index % 5) +\(at),\(14 + index % 9) @@ class Handler\(index)")
                lines.append("     public function case\(hunk)(): void")
                lines.append("     {")
                for i in 0..<(4 + index % 5) {
                    lines.append("-        $this->assertSame($old[\(i)], $actual->value(\(i)));")
                }
                for i in 0..<(10 + index % 9) {
                    lines.append(
                        "+        $this->assertSame($expected[\(i)], "
                            + "$actual->total(\(i)), 'row \(i) of handler \(index)');"
                    )
                }
                lines.append("     }")
            }
            // Names as long as the ones a module of this shape actually
            // carries: a short name fits however deep it sits, which is
            // the other way the first version of this hid the problem.
            let names = [
                "EditIntegratedBiaProcessAction", "IntegratedBiaRecordResolver",
                "BiaProcessClusterRepository", "AutoCreatedRecordsRightsHandler",
                "BaseDescriptorFormGenerator", "EmergencyPlanLifeCycle",
            ]
            return ChangedFile(
                path: "core/\(modules[index % modules.count])/\(area)/"
                    + "\(names[index % names.count])\(index).php",
                additions: 40 + index % 9,
                deletions: 4 + index % 5,
                change: .modified,
                patch: lines.joined(separator: "\n")
            )
        } + [hugeFile()]
    }

    // MARK: - Linked items

    /// Two looked-up links and one number that turned out to be nothing, so
    /// both sides of the panel are exercised: what a summary looks like,
    /// and that a wrong guess draws nothing at all.
    public static func linkedSummaries() -> [String: LinkedSummaryState] {
        [
            "\(Repository.server)#318": .loaded(
                LinkedSummary(
                    reference: ItemReference(repository: Repository.server, number: 318),
                    kind: .issue,
                    state: .open,
                    title: "Session table migration order is ambiguous",
                    author: "mira",
                    authorAvatarURL: avatar(1),
                    assignees: ["mira"],
                    projects: [
                        board(status: "Code Review", item: "PVTI_sample_318"),
                    ],
                    url: url(Repository.server, 318),
                    createdAt: ago(days: 9),
                    updatedAt: ago(hours: 1.5),
                    body: """
                    The two migrations can run in either order, and one of them
                    assumes the other has already added the column.

                    We need to decide whether the order is declared or derived.
                    """,
                    comments: 7,
                    labels: [
                        IssueLabel(name: "bug", color: "d73a4a"),
                        IssueLabel(name: "needs decision", color: "fbca04"),
                    ]
                )
            ),
            "\(Repository.server)#4712": .loaded(
                LinkedSummary(
                    reference: ItemReference(repository: Repository.server, number: 4712),
                    kind: .pullRequest,
                    state: .merged,
                    title: "Introduce the migration registry",
                    author: "arun",
                    authorAvatarURL: avatar(2),
                    url: url(Repository.server, 4712),
                    createdAt: ago(days: 40),
                    updatedAt: ago(days: 20),
                    body: "Groundwork this one builds on.",
                    comments: 2,
                    checks: .success,
                    reviewDecision: .approved,
                    changedFiles: 14, additions: 220, deletions: 31
                )
            ),
            "\(Repository.server)#9999": .missing,
        ]
    }

    /// Reviewing over a stretch of months, for the two rankings.
    ///
    /// Made rather than measured, but made to the shape a real repository
    /// has: a couple of people carrying most of the reading, a long tail
    /// who look at one or two, and the speed ranking in a different order
    /// from the volume one -- which is the whole reason there are two.
    public static func reviewerStats() -> ReviewerStatsData {
        let hour: TimeInterval = 3600
        let day: TimeInterval = 86_400

        func person(
            _ name: String, prs: Int, reviews: Int,
            median: TimeInterval?, mean: TimeInterval?, p90: TimeInterval?,
            answered: Int, ignored: Int, pending: Int
        ) -> ReviewerStats {
            ReviewerStats(
                reviewer: name, pullRequests: prs, reviews: reviews,
                median: median, mean: mean, p90: p90,
                answered: answered, ignored: ignored, pending: pending
            )
        }

        return ReviewerStatsData(
            repository: "octo/platform",
            period: .quarter,
            since: Date().addingTimeInterval(-90 * day),
            stats: [
                person("mira", prs: 148, reviews: 203, median: 2.2 * hour,
                       mean: 28 * hour, p90: 2.9 * day, answered: 188, ignored: 6, pending: 12),
                person("arun", prs: 131, reviews: 190, median: 3.1 * hour,
                       mean: 30 * hour, p90: 3.2 * day, answered: 173, ignored: 9, pending: 7),
                person("noor", prs: 96, reviews: 118, median: 1.3 * hour,
                       mean: 19 * hour, p90: 2.7 * day, answered: 110, ignored: 1, pending: 4),
                person("dara", prs: 54, reviews: 71, median: 16.2 * hour,
                       mean: 2.1 * day, p90: 5.1 * day, answered: 63, ignored: 5, pending: 3),
                person("avery", prs: 38, reviews: 44, median: 6.6 * hour,
                       mean: 39.4 * hour, p90: 3.4 * day, answered: 41, ignored: 0, pending: 2),
                person("kit", prs: 12, reviews: 14, median: 19.6 * hour,
                       mean: 3.9 * day, p90: 8.9 * day, answered: 10, ignored: 4, pending: 1),
                person("robin", prs: 3, reviews: 3, median: 0.6 * hour,
                       mean: 0.6 * hour, p90: 1.9 * hour, answered: 3, ignored: 0, pending: 0),
                // Reviews, but never asked: nothing to rank on speed.
                person("sam", prs: 2, reviews: 2, median: nil,
                       mean: nil, p90: nil, answered: 0, ignored: 0, pending: 0),
            ],
            pullRequests: 412
        )
    }

    /// The open pull requests of one repository, per author and per
    /// reviewer, so the two older workload tables have something to draw
    /// without a token.
    public static func workload() -> DashboardData {
        let items = reviewsRequested() + myPullRequests()
        let names = ["mira", "arun", "noor", "dara", "avery"]
        let entries = items.enumerated().map { index, item in
            (
                item: item,
                reviewers: [
                    ReviewerStatus(
                        name: names[index % names.count],
                        avatarURL: nil,
                        state: index.isMultiple(of: 3) ? .approved : .pending,
                        isTeam: false
                    ),
                    ReviewerStatus(
                        name: names[(index + 2) % names.count],
                        avatarURL: nil,
                        state: .pending,
                        isTeam: false
                    ),
                ]
            )
        }
        return DashboardData.summarise(entries, repository: "octo/platform")
    }

    // MARK: - A full review that has already run

    /// One finished run, so `--sample` can show what the button says when
    /// it is over: the steps with their times, what it read, what it cost.
    ///
    /// Written with fixed offsets rather than live dates, so the durations
    /// a screenshot shows are the same every time.
    public static func fullReview() -> FullReviewRun {
        var run = FullReviewRun()
        let start = Date(timeIntervalSinceNow: -142)
        run.begin(.cloning, at: start)
        run.begin(.fetching, at: start.addingTimeInterval(38))
        run.begin(.checkingOut, at: start.addingTimeInterval(44))
        run.begin(.reading, at: start.addingTimeInterval(47))
        for file in [
            "src/Session/SessionHandler.php",
            "src/Session/SessionHandlerInterface.php",
            "tests/Session/SessionHandlerTest.php",
            "src/Filter/UserFilter.php",
            "src/Filter/SessionFilter.php",
            "src/Session/migrations.yml",
            "CLAUDE.md",
        ] {
            run.saw(.reading(file))
        }
        run.saw(.searching("connection->insert"))
        run.saw(.listing("tests/**/Session*"))
        run.saw(.reading("src/Session/SessionHandler.php"))
        run.end(
            .done(remarks: 4, notes: 2, cost: 0.21, commit: headOf482),
            at: start.addingTimeInterval(142)
        )
        return run
    }
}
