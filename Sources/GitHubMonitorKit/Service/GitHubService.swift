import Foundation

/// The signed-in user, resolved once per token.
public struct Viewer: Equatable, Sendable {
    public let login: String
    public let avatarURL: URL?
    public let scopes: TokenScopes
}

/// Result of a notifications poll.
public struct NotificationFetch: Sendable {
    /// Nil when GitHub answered 304 — nothing changed, keep what we have.
    public let items: [NotificationItem]?
    public let lastModified: String?
    /// GitHub's own minimum seconds between polls.
    public let pollInterval: TimeInterval?
    /// What is left of the REST allowance, which this request reports on
    /// every call including a 304.
    public let budget: RateBudget?
    /// Set where GitHub still had pages when the walk hit its cap, so a
    /// list that is short for a reason can say the reason.
    public var truncation: String?
}

/// Coordinates the API calls the app makes.
public struct GitHubService: Sendable {
    private let client: GitHubClient

    public init(
        token: String,
        session: URLSession = .shared,
        watch: (@Sendable (RequestRecord) -> Void)? = nil
    ) {
        client = GitHubClient(token: token, session: session, watch: watch)
    }

    /// Confirms the token works and reports who it belongs to and what it may
    /// do. The scope list comes from a response header, not the body, so it
    /// needs the raw response.
    public func viewer() async throws -> Viewer {
        let (data, response) = try await client.get(URL(string: "https://api.github.com/user")!)

        guard
            let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let login = object["login"] as? String
        else {
            throw GitHubError.decoding("could not read the user profile")
        }

        return Viewer(
            login: login,
            avatarURL: (object["avatar_url"] as? String).flatMap(URL.init(string:)),
            scopes: TokenScopes(header: response.value(forHTTPHeaderField: "X-OAuth-Scopes"))
        )
    }

    /// Every open pull request in one repository, summarised per author.
    /// Every open pull request in one repository, paged.
    ///
    /// The chart adds these up, so a page that never arrives is not a row
    /// nobody scrolled to -- it is a bar that is too short. Measured on the
    /// repository this was written for: 210 open, where one page is 100.
    public func repositoryPullRequests(
        _ repository: String
    ) async throws -> (
        entries: [(item: PullRequestItem, reviewers: [ReviewerStatus])],
        unread: Int,
        budget: RateBudget?
    ) {
        var entries: [(item: PullRequestItem, reviewers: [ReviewerStatus])] = []
        var cursor: String?
        var total = 0
        var budget: RateBudget?
        // Charged per page, and the chart's cost is all of them together.
        var spent = 0
        var stoppedEarly = false
        // A page that reports another page while yielding nothing parsable
        // would otherwise keep this going for ever: the row cap never trips
        // if no rows arrive.
        var pagesLeft = PullRequestQuery.dashboardLimit / PullRequestQuery.pageSize + 1

        repeat {
            pagesLeft -= 1
            let payload = try await client.graphQL(
                PullRequestQuery.repositoryDocument(repository, cursor: cursor)
            )
            let page = PullRequestParser.repositoryPage(from: payload)
            entries += page.entries
            if total == 0 { total = page.total }
            if let reading = ListParser.budget(from: payload) {
                spent += reading.cost
                budget = reading
            }

            if entries.count >= PullRequestQuery.dashboardLimit || pagesLeft <= 0 {
                stoppedEarly = page.cursor != nil
                cursor = nil
            } else {
                cursor = page.cursor
            }
        } while cursor != nil

        return (
            entries,
            PullRequestQuery.unread(
                total: total, read: entries.count, stoppedEarly: stoppedEarly
            ),
            budget?.costing(spent)
        )
    }

    /// One pull request, asked for by name. Nil where there is none, or
    /// none this account may see: GitHub does not say which.
    public func pullRequest(at address: PullRequestAddress) async throws -> PullRequestItem? {
        let parts = address.repository.split(separator: "/").map(String.init)
        guard parts.count == 2 else { return nil }
        let payload = try await client.graphQL(
            VisitQuery.document,
            variables: ["owner": parts[0], "name": parts[1], "number": address.number]
        )
        return VisitQuery.item(from: payload)
    }

    /// Whether a pull request is still open.
    public func isOpen(_ address: PullRequestAddress) async throws -> Bool {
        let parts = try Self.parts(address.repository)
        guard let url = URL(
            string: "https://api.github.com/repos/\(parts.owner)/\(parts.name)/pulls/\(address.number)"
        ) else { throw GitHubError.decoding("not a repository this app can read") }
        let (data, _) = try await client.get(url)
        struct Answer: Decodable { let state: String }
        return try JSONDecoder().decode(Answer.self, from: data).state == "open"
    }

    public func pullRequests(withIDs ids: [String]) async throws -> [PullRequestItem] {
        VisitQuery.items(
            from: try await client.graphQL(VisitQuery.againDocument, variables: ["ids": ids])
        )
    }

    /// The extra detail behind one pull request, fetched when its row is
    /// opened rather than for the whole list.
    public func pullRequestDetail(id: String) async throws -> PullRequestDetail {
        let payload = try await client.graphQL(
            PullRequestDetailQuery.document,
            variables: ["id": id]
        )
        return try PullRequestDetailQuery.detail(from: payload)
    }

    /// What a pull request still needs before its base branch takes it.
    /// Without `files`, whose review is missing cannot be worked out.
    public func mergeRequirements(
        id: String, repository: String, files: [ChangedFile]?
    ) async throws -> MergeRequirements {
        let answer = try await client.graphQLAnswer(MergeRequirementsQuery.document, variables: ["id": id])
        var named: [String]?
        if let url = MergeRequirementsQuery.branchURL(
            repository: repository, branch: MergeRequirementsQuery.baseBranch(from: answer)
        ), let (data, _) = try? await client.get(url) {
            named = try? MergeRequirementsQuery.requiredChecks(from: data)
        }
        var found = try MergeRequirementsQuery.requirements(from: answer, named: named)
        guard let owners = ReviewFactsQuery.base(from: answer.data).owners else { return found }
        guard let files else {
            if found.needsCodeOwners {
                found.gaps.append("The changed files could not be read, so neither could their code owners.")
            }
            return found
        }

        let paths = files.map(\.path)
        let teams = owners.teams(of: paths)
        var members: [String: CodeOwnerCoverage.Team] = [:]
        // Left empty where the token may not ask. The coverage then says
        // which teams it knows nothing of.
        if !teams.isEmpty, let answer = try? await client.graphQLAnswer(
            MergeRequirementsQuery.teamsDocument(count: teams.count),
            variables: MergeRequirementsQuery.teamVariables(teams)
        ) {
            members = MergeRequirementsQuery.teams(from: answer.data, asked: teams)
        }
        found.owners = CodeOwnerCoverage(
            owners: owners, paths: paths, approvers: found.approvers, teams: members
        )
        return found
    }

    /// Unread notification threads.
    ///
    /// GitHub asks clients to send back the previous `Last-Modified` value; a
    /// resulting 304 does not count against the rate limit, which matters at a
    /// one-minute poll interval. The response also carries `X-Poll-Interval`,
    /// the floor GitHub wants respected.
    /// Every unread thread, not merely the newest page of them.
    ///
    /// The stream is in time order and carries every reason mixed
    /// together, so the mentions somebody is watching for are scattered
    /// the length of it -- see `NotificationQuery`, which has the
    /// measurements. One page of it answers "what happened in the last few
    /// hours" and was being read as "what is waiting for me".
    ///
    /// An unchanged first page ends it. GitHub answers 304 when nothing in
    /// the stream has moved, and nothing having moved means the pages
    /// behind it have not moved either -- so the ordinary poll still costs
    /// one request, and the walk is paid for only when there is something
    /// new to walk.
    public func notifications(
        since lastModified: String?,
        participating: Bool = false
    ) async throws -> NotificationFetch {
        var headers: [String: String] = [:]
        if let lastModified {
            headers["If-Modified-Since"] = lastModified
        }

        let (data, response) = try await client.get(
            NotificationQuery.first(participating: participating), headers: headers
        )
        let pollInterval = (response.value(forHTTPHeaderField: "X-Poll-Interval"))
            .flatMap(TimeInterval.init)
        // The REST allowance is its own, and this is the request that spends
        // most of it -- it runs on every refresh, conditional or not.
        var budget = GitHubClient.budget(from: response)

        guard response.statusCode != 304 else {
            return NotificationFetch(
                items: nil,
                lastModified: lastModified,
                pollInterval: pollInterval,
                budget: budget
            )
        }

        var items = try NotificationParser.notifications(from: data)
        var next = NotificationQuery.next(from: response.value(forHTTPHeaderField: "Link"))
        var pages = 1
        var truncation: String?

        while let url = next {
            guard pages < NotificationQuery.pageCap else {
                truncation = NotificationQuery.truncationNote(pages: pages)
                break
            }
            // No `If-Modified-Since` past the first page: it is the first
            // page that says whether anything moved, and a 304 on a later
            // one would be a hole in the middle of the list rather than a
            // saving.
            let (page, answer) = try await client.get(url)
            pages += 1
            budget = GitHubClient.budget(from: answer) ?? budget
            items += try NotificationParser.notifications(from: page)
            next = NotificationQuery.next(from: answer.value(forHTTPHeaderField: "Link"))
        }

        return NotificationFetch(
            items: items,
            lastModified: response.value(forHTTPHeaderField: "Last-Modified") ?? lastModified,
            pollInterval: pollInterval,
            budget: budget,
            truncation: truncation
        )
    }

    /// The description and the end of the conversation behind a
    /// notification, for the pane that shows it.
    /// Where the pull request's head is right now.
    public func head(of pullRequestID: String) async throws -> ApprovalQuery.HeadState {
        let payload = try await client.graphQL(
            ApprovalQuery.headDocument, variables: ["id": pullRequestID]
        )
        return try ApprovalQuery.head(from: payload)
    }

    /// Which files of a pull request this person has already ticked off.
    ///
    /// Paged to the same ceiling the patches stop at, so the answer covers
    /// what the overlay can show and no more.
    public func viewedFiles(
        pullRequestID: String
    ) async throws -> (states: [String: FileViewedState], budget: RateBudget?) {
        var states: [String: FileViewedState] = [:]
        var budget: RateBudget?
        var spent = 0
        var cursor: String?
        // A page that reports another page while yielding nothing would
        // otherwise keep this going: the file cap counts files, not rounds.
        var pagesLeft = ViewedFilesQuery.maximumFiles / ViewedFilesQuery.pageSize + 1

        repeat {
            pagesLeft -= 1
            var variables: [String: Any] = ["id": pullRequestID]
            if let cursor { variables["after"] = cursor }
            let payload = try await client.graphQL(ViewedFilesQuery.document, variables: variables)
            let page = ViewedFilesQuery.page(from: payload)
            states.merge(page.states) { _, new in new }
            if let reading = ListParser.budget(from: payload) {
                spent += reading.cost
                budget = reading
            }
            cursor = (states.count >= ViewedFilesQuery.maximumFiles || pagesLeft <= 0)
                ? nil
                : page.cursor
        } while cursor != nil

        return (states, budget?.costing(spent))
    }

    /// The conversations hanging off a pull request's diff.
    ///
    /// Fetched when the diff is opened rather than with the file list: the
    /// query carries every comment body, which is not something to pay for
    /// each time somebody arrows down the list of pull requests.
    public func reviewThreads(
        pullRequestID: String
    ) async throws -> (threads: [ReviewThread], budget: RateBudget?) {
        var threads: [ReviewThread] = []
        var budget: RateBudget?
        var spent = 0
        var cursor: String?
        // A page that reports another page while yielding nothing would
        // otherwise keep this going: the cap counts threads, not rounds.
        var pagesLeft = ReviewThreadsQuery.maximumThreads / ReviewThreadsQuery.pageSize + 1

        repeat {
            pagesLeft -= 1
            var variables: [String: Any] = ["id": pullRequestID]
            if let cursor { variables["after"] = cursor }
            let payload = try await client.graphQL(
                ReviewThreadsQuery.document, variables: variables
            )
            let page = ReviewThreadsQuery.page(from: payload)
            threads += page.threads
            if let reading = ListParser.budget(from: payload) {
                spent += reading.cost
                budget = reading
            }
            cursor = (threads.count >= ReviewThreadsQuery.maximumThreads || pagesLeft <= 0)
                ? nil
                : page.cursor
        } while cursor != nil

        return (threads, budget?.costing(spent))
    }

    /// Ticks one file off, or takes the tick back.
    public func setViewed(
        _ viewed: Bool, pullRequestID: String, path: String
    ) async throws {
        _ = try await client.graphQL(
            ViewedFilesQuery.document(setting: viewed),
            variables: ["id": pullRequestID, "path": path]
        )
    }

    /// Looks up linked issues and pull requests by number.
    ///
    /// One request for the lot: this costs a point whatever it carries
    /// back, exactly as a search does, so asking for eight links one at a
    /// time would cost eight times what asking together does.
    public func linkedItems(
        _ references: [ItemReference], projects: Bool = false, columns: Bool = false
    ) async throws -> (summaries: [ItemReference: LinkedSummaryState], budget: RateBudget?) {
        guard let document = LinkedItemQuery.document(
            for: references, projects: projects, columns: columns
        )
        else { return ([:], nil) }
        let payload = try await client.graphQL(document)
        return (
            LinkedItemQuery.summaries(from: payload, asked: references),
            ListParser.budget(from: payload)
        )
    }

    /// Approves a pull request, bound to one commit.
    /// Sends a review: what it says about the whole, and whatever
    /// remarks were written against the lines.
    ///
    /// One request. The remarks go with it rather than being attached one
    /// at a time to a pending review, so this either happens or does not
    /// -- there is no half-built review left behind on GitHub if
    /// something goes wrong in the middle.
    public func submitReview(
        pullRequestID: String,
        commit: String,
        event: ApprovalQuery.Event,
        remarks: [DraftComment],
        body: String? = nil
    ) async throws {
        var variables: [String: Any] = [
            "id": pullRequestID,
            "commit": commit,
            "event": event.rawValue,
            "threads": ApprovalQuery.threads(from: remarks),
        ]
        if let body { variables["body"] = body }
        _ = try await client.graphQL(ApprovalQuery.submitDocument, variables: variables)
    }

    /// Says something in the conversation tab, which is not a review, and
    /// hands back the comment as GitHub made it.
    @discardableResult
    public func comment(on subjectID: String, body: String) async throws -> IssueComment? {
        let payload = try await client.graphQL(
            ApprovalQuery.commentDocument,
            variables: ["id": subjectID, "body": body]
        )
        let edge = (payload["addComment"] as? [String: Any])?["commentEdge"] as? [String: Any]
        return (edge?["node"] as? [String: Any]).flatMap(IssueParser.comment(from:))
    }

    /// Rewrites one of one's own comments.
    public func change(
        comment id: String, _ kind: ConversationQuery.Kind, to body: String
    ) async throws {
        _ = try await client.graphQL(
            ConversationQuery.document(for: kind), variables: ["id": id, "body": body]
        )
    }

    public func close(issue id: String, as reason: ConversationQuery.Closing) async throws {
        _ = try await client.graphQL(
            ConversationQuery.closeDocument, variables: ["id": id, "reason": reason.rawValue]
        )
    }

    public func reopen(issue id: String) async throws {
        _ = try await client.graphQL(ConversationQuery.reopenDocument, variables: ["id": id])
    }

    /// Gives an issue to somebody, or takes it from them.
    public func setAssigned(_ assigned: Bool, user: String, on issue: String) async throws {
        _ = try await client.graphQL(
            assigned ? ConversationQuery.assignDocument : ConversationQuery.unassignDocument,
            variables: ["id": issue, "users": [user]]
        )
    }

    /// Who an issue in this repository may be given to.
    public func assigneeCandidates(
        _ listing: ReviewerListing
    ) async throws -> ReviewerQuery.Catalogue {
        guard let variables = ReviewerQuery.variables(for: listing) else {
            throw GitHubError.decoding("not a repository this app can read")
        }
        let payload = try await client.graphQL(
            ConversationQuery.assigneesDocument, variables: variables
        )
        return try ReviewerQuery.catalogue(from: payload, in: "assignableUsers")
    }

    /// Sends a review that answers somebody, which takes three
    /// requests rather than one. See `ApprovalQuery.pendingDocument` for
    /// why, and for what it costs.
    public func submitReview(
        pullRequestID: String,
        commit: String,
        event: ApprovalQuery.Event,
        openings: [DraftComment],
        replies: [DraftComment],
        body: String? = nil
    ) async throws {
        let started = try await client.graphQL(
            ApprovalQuery.pendingDocument,
            variables: [
                "id": pullRequestID,
                "commit": commit,
                "threads": ApprovalQuery.threads(from: openings),
            ]
        )
        let review = try ApprovalQuery.pendingReviewID(from: started)

        for reply in replies {
            guard let thread = reply.replyTo else { continue }
            _ = try await client.graphQL(
                ApprovalQuery.replyDocument,
                variables: ["review": review, "thread": thread, "body": reply.body]
            )
        }

        var finish: [String: Any] = ["review": review, "event": event.rawValue]
        if let body { finish["body"] = body }
        _ = try await client.graphQL(ApprovalQuery.submitPendingDocument, variables: finish)
    }

    /// Settles a conversation on a diff, or unsettles it.
    public func setResolved(_ resolved: Bool, thread: String) async throws {
        _ = try await client.graphQL(
            resolved
                ? ResolveThreadQuery.resolveDocument
                : ResolveThreadQuery.unresolveDocument,
            variables: ["id": thread]
        )
    }

    /// What GitHub says about a pull request right before it is merged.
    public func mergeReadiness(of id: String) async throws -> MergeQuery.Readiness {
        try MergeQuery.readiness(
            from: try await client.graphQL(MergeQuery.readinessDocument, variables: ["id": id])
        )
    }

    /// Merges it, bound to the commit that was read.
    ///
    /// `expectedHeadOid` is the whole point of passing a commit: GitHub
    /// refuses the merge outright if the branch has moved, so a push
    /// arriving between the question and the answer cannot be merged by
    /// somebody who never saw it.
    public func merge(
        pullRequestID: String, method: MergeQuery.Method, expectedHead commit: String
    ) async throws {
        _ = try await client.graphQL(
            MergeQuery.mergeDocument,
            variables: ["id": pullRequestID, "commit": commit, "method": method.rawValue]
        )
    }

    /// Does one of the things a pull request's pane offers.
    public func perform(
        _ action: PullRequestAction, on pullRequestID: String, head: String?
    ) async throws {
        let request = action.request(pullRequestID: pullRequestID, head: head)
        _ = try await client.graphQL(request.document, variables: request.variables)
    }

    /// What a check complained about.
    public func problems(
        ofCheck id: String
    ) async throws -> (problems: [CheckProblem], summary: String?) {
        CheckQuery.problems(
            from: try await client.graphQL(CheckQuery.document, variables: ["id": id])
        )
    }

    /// Starts the failed jobs of a workflow run again, and what depends on
    /// them. REST, because GraphQL has no such thing.
    public func rerunFailedJobs(inRepository repository: String, run: Int) async throws {
        guard let url = CheckQuery.rerunURL(repository: repository, run: run) else {
            throw GitHubError.decoding("repository is not owner/name: \(repository)")
        }
        _ = try await client.post(url, body: [:])
    }

    /// One picture from a body, fetched with the account's token.
    ///
    /// `github.com/user-attachments/...` is not an API endpoint and is
    /// documented nowhere. On a public repository it needs nothing; on a
    /// private one it wants the account, and a classic token in the
    /// header is reported to be enough -- reported, not documented. So
    /// this is written to fail plainly: whoever asked gets an error and
    /// shows a link to the browser, where the session already is.
    public func image(at url: URL) async throws -> Data {
        try await client.image(url)
    }

    /// The labels a repository offers, narrowed by what has been typed.
    ///
    /// Asked of the repository rather than kept with the lists: labels
    /// belong to a repository and a queue spans many of them, so holding
    /// every catalogue would be a lot of somebody else's taxonomy in
    /// memory for a picker that is shut most of the time.
    public func labels(
        inRepository repository: String, matching query: String = ""
    ) async throws -> LabelQuery.Catalogue {
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            throw GitHubError.decoding("repository is not owner/name: \(repository)")
        }
        let payload = try await client.graphQL(
            LabelQuery.document,
            variables: [
                "owner": parts[0],
                "name": parts[1],
                // Null rather than an empty string: GitHub takes the
                // empty string as a search for nothing in particular and
                // answers with nothing in particular.
                "query": query.isEmpty ? NSNull() : query,
            ]
        )
        return try LabelQuery.catalogue(from: payload)
    }

    /// The commits behind one pull request, newest first.
    public func commits(ofPullRequest id: String) async throws -> [PullRequestCommit] {
        try CommitQuery.commits(
            from: try await client.graphQL(CommitQuery.document, variables: ["id": id])
        )
    }

    /// Who may be named with an `@` in this repository.
    /// The whole of some files, for the unchanged lines a patch leaves
    /// out.
    ///
    /// Several at once because they cost the same as one: a GraphQL
    /// query is a point whatever is in it.
    public func fileContents(
        inRepository repository: String, blobs: [String]
    ) async throws -> [String: FileContent] {
        guard !blobs.isEmpty else { return [:] }
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            throw GitHubError.decoding("repository is not owner/name: \(repository)")
        }
        let payload = try await client.graphQL(
            FileContentQuery.document(count: blobs.count),
            variables: FileContentQuery.variables(
                owner: parts[0], name: parts[1], blobs: blobs
            )
        )
        return FileContentQuery.contents(from: payload, blobs: blobs)
    }

    public func mentionableUsers(
        inRepository repository: String, matching query: String = ""
    ) async throws -> MentionQuery.Catalogue {
        let parts = repository.split(separator: "/", maxSplits: 1).map(String.init)
        guard parts.count == 2 else {
            throw GitHubError.decoding("repository is not owner/name: \(repository)")
        }
        let payload = try await client.graphQL(
            MentionQuery.document,
            variables: [
                "owner": parts[0],
                "name": parts[1],
                "query": query.isEmpty ? NSNull() : query,
            ]
        )
        return try MentionQuery.catalogue(from: payload)
    }

    /// Puts one label on an issue or a pull request, or takes it off.
    ///
    /// One at a time, which is how it is pressed. Sending the whole set
    /// instead would undo anything somebody else changed while this pane
    /// was open, and a label is not worth a lost-update problem.
    /// Who may be asked to review this repository's pull requests.
    public func reviewerCandidates(
        _ listing: ReviewerListing
    ) async throws -> ReviewerQuery.Catalogue {
        guard let variables = ReviewerQuery.variables(for: listing) else {
            throw GitHubError.decoding("not a repository this app can read")
        }
        let payload = try await client.graphQL(ReviewerQuery.document, variables: variables)
        return try ReviewerQuery.catalogue(from: payload)
    }

    /// Asks somebody for a review, leaving everybody already asked in
    /// place.
    public func requestReview(from userID: String, on pullRequestID: String) async throws {
        _ = try await client.graphQL(
            ReviewerQuery.requestDocument,
            variables: ["id": pullRequestID, "users": [userID]]
        )
    }

    /// Asks somebody again, by login.
    ///
    /// By login rather than by node id because that is what the pane
    /// has: the reviewers it lists came back as names, and reading their
    /// ids would mean asking for a field on every review of every pull
    /// request to serve a button that appears on one row of one pane.
    public func requestReview(
        from login: String, repository: String, number: Int
    ) async throws {
        guard let url = ReviewerQuery.requestedReviewersURL(
            repository: repository, number: number)
        else {
            throw GitHubError.decoding("not a repository this app can read")
        }
        let response = try await client.post(url, body: ["reviewers": [login]])
        guard (200..<300).contains(response.statusCode) else {
            throw GitHubError.http(
                status: response.statusCode,
                message: "the review could not be asked for again"
            )
        }
    }

    /// Takes one review request back, by login, and nobody else's.
    public func withdrawReviewRequest(
        from login: String, repository: String, number: Int
    ) async throws {
        guard let url = ReviewerQuery.requestedReviewersURL(repository: repository, number: number)
        else {
            throw GitHubError.decoding("not a repository this app can read")
        }
        let response = try await client.delete(url, body: ["reviewers": [login]])
        guard (200..<300).contains(response.statusCode) else {
            throw GitHubError.http(
                status: response.statusCode,
                message: "the review request could not be taken back"
            )
        }
    }

    public func setLabel(_ labelID: String, on itemID: String, to wanted: Bool) async throws {
        _ = try await client.graphQL(
            wanted ? LabelQuery.addDocument : LabelQuery.removeDocument,
            variables: ["id": itemID, "labels": [labelID]]
        )
    }

    /// Moves a board item to another column.
    ///
    /// Four ids and no names: GitHub's project mutations take nothing
    /// else, which is why the boards are read with their ids attached.
    public func setProjectStatus(
        option: String, field: String, item: String, project: String
    ) async throws {
        _ = try await client.graphQL(
            ProjectQuery.document,
            variables: ["project": project, "item": item, "field": field, "option": option]
        )
    }

    /// The files one pull request touches, with their patches.
    ///
    /// Paged: asking for one page of a hundred and stopping meant a pull
    /// request touching three hundred files showed a hundred of them, with
    /// the count above the list saying three hundred.
    public func changedFiles(repository: String, number: Int) async throws -> [ChangedFile] {
        guard let parts = ChangedFilesQuery.repository(repository) else {
            throw GitHubError.decoding("not a repository this app can read")
        }

        var files: [ChangedFile] = []
        var page = 1
        while files.count < ChangedFilesQuery.maximumFiles {
            guard let url = ChangedFilesQuery.url(
                owner: parts.owner, name: parts.name, number: number, page: page
            ) else {
                throw GitHubError.decoding("not a repository this app can read")
            }
            let (data, _) = try await client.get(url)
            let read = try ChangedFilesQuery.files(from: data)
            files += read
            // A short page is the last one. REST says so by giving back
            // fewer than asked for, which is also what stops this where a
            // page repeats itself or comes back empty.
            guard read.count == ChangedFilesQuery.pageSize else { break }
            page += 1
        }

        return ChangedFilesQuery.ordered(files)
    }

    // MARK: - Around a diff

    /// What the checks of a pull request's newest commit said about lines.
    public func annotations(pullRequestID: String) async throws -> CheckAnnotations? {
        AnnotationQuery.annotations(
            from: try await client.graphQL(AnnotationQuery.document, variables: ["id": pullRequestID])
        )
    }

    /// Who wrote the lines of a file, as it stood at a commit.
    public func origins(of file: FileAtCommit, inRepository repository: String) async throws -> [LineOrigin] {
        let parts = try Self.parts(repository)
        return try BlameQuery.origins(from: try await client.graphQL(
            BlameQuery.document,
            variables: ["owner": parts.owner, "name": parts.name, "commit": file.commit, "path": file.path]
        ))
    }

    /// Where the branch of a pull request left its base.
    public func mergeBase(inRepository repository: String, base: String, head: String) async throws -> String {
        guard let url = CompareQuery.mergeBaseURL(repository: repository, base: base, head: head) else {
            throw GitHubError.decoding("not a repository this app can read")
        }
        return try CompareQuery.mergeBase(from: try await client.get(url).0)
    }

    public func reviewBase(
        pullRequestID: String
    ) async throws -> (commit: String?, owners: CodeOwners?) {
        ReviewFactsQuery.base(from: try await client.graphQL(
            ReviewFactsQuery.baseDocument, variables: ["id": pullRequestID], missingFiles: true
        ))
    }

    public func teams(of login: String, inOrganizationOf repository: String) async throws -> [String] {
        ReviewFactsQuery.teams(from: try await client.graphQL(
            ReviewFactsQuery.teamsDocument,
            variables: ["owner": try Self.parts(repository).owner, "login": login]
        ))
    }

    public func generated(
        among paths: [String], at commit: String, inRepository repository: String
    ) async throws -> [String: Bool] {
        let parts = try Self.parts(repository)
        var found: [String: Bool] = [:]
        for start in stride(from: 0, to: paths.count, by: ReviewFactsQuery.batch) {
            let asked = Array(paths[start..<min(start + ReviewFactsQuery.batch, paths.count)])
            var variables: [String: Any] = ["owner": parts.owner, "name": parts.name, "commit": commit]
            for (index, path) in asked.enumerated() { variables["p\(index)"] = path }
            let payload = try await client.graphQL(
                ReviewFactsQuery.generatedDocument(count: asked.count), variables: variables,
                // A deleted file is not in the commit any more.
                missingFiles: true
            )
            found.merge(ReviewFactsQuery.generated(from: payload, asked: asked)) { $1 }
        }
        return found
    }

    /// The bytes of a picture in the repository.
    public func picture(_ source: DiffImageSource) async throws -> Data {
        guard let url = source.url else { throw GitHubError.decoding("not a repository this app can read") }
        return try await client.get(url, headers: ["Accept": "application/vnd.github.raw+json"]).0
    }

    private static func parts(_ repository: String) throws -> (owner: String, name: String) {
        guard let parts = ChangedFilesQuery.repository(repository) else {
            throw GitHubError.decoding("repository is not owner/name: \(repository)")
        }
        return parts
    }

    /// Leaves a reaction on a comment, or takes it back.
    public func setReaction(_ kind: Reaction.Kind, on commentID: String, to wanted: Bool) async throws {
        _ = try await client.graphQL(
            ReactionQuery.document(adding: wanted),
            variables: ["id": commentID, "content": kind.rawValue]
        )
    }

    /// Ticks several files off, or takes the ticks back.
    public func setViewed(_ viewed: Bool, pullRequestID: String, paths: [String]) async throws {
        for start in stride(from: 0, to: paths.count, by: ViewedFilesQuery.batch) {
            let asked = Array(paths[start..<min(start + ViewedFilesQuery.batch, paths.count)])
            var variables: [String: Any] = ["id": pullRequestID]
            for (index, path) in asked.enumerated() { variables["p\(index)"] = path }
            _ = try await client.graphQL(
                ViewedFilesQuery.document(setting: viewed, count: asked.count), variables: variables
            )
        }
    }

    /// What was pushed over a span, within the files of a pull request.
    /// Nil for every file it touches.
    public func changes(over span: ReviewSpan, within files: [ChangedFile]?) async throws -> SpanChanges {
        guard let url = CompareQuery.url(span) else {
            throw GitHubError.decoding("not a repository this app can read")
        }
        do {
            let (data, _) = try await client.get(url)
            return try CompareQuery.changes(from: data, within: files)
        } catch GitHubError.http(status: 404, message: _) {
            // The commit reviewed has been cleaned away, which only happens
            // to one no branch holds any more.
            return .rewritten
        }
    }

    public func thread(at subjectURL: URL) async throws -> IssueDetail {
        guard let subject = ThreadQuery.subject(from: subjectURL) else {
            throw GitHubError.decoding("not a conversation this app can read")
        }
        let payload = try await client.graphQL(
            ThreadQuery.document,
            variables: [
                "owner": subject.owner,
                "name": subject.name,
                "number": subject.number,
            ]
        )
        return try ThreadQuery.thread(from: payload)
    }

    /// The newest comment on a thread, fetched only when the user opens it.
    public func comment(at url: URL) async throws -> CommentPreview {
        let (data, _) = try await client.get(url)
        return NotificationParser.comment(from: data)
    }

    // MARK: - Trends

    /// Every merged pull request of one period, with the timestamps the
    /// trend charts measure.
    ///
    /// Paged to the end rather than sampled: a median of the first hundred
    /// would be a median of the first hundred, not of the period. The quota
    /// left is reported back so the caller can stop before it runs out.
    public func mergedTimings(
        repository: String,
        period: DateInterval
    ) async throws -> (timings: [PullRequestTiming], remainingQuota: Int?) {
        try await mergedTimings(
            matching: TrendQuery.mergedQuery(repository: repository, period: period)
        )
    }

    /// The same, for any search: the personal charts ask for one author's
    /// merges rather than a repository's.
    public func mergedTimings(
        matching query: String
    ) async throws -> (timings: [PullRequestTiming], remainingQuota: Int?) {
        var timings: [PullRequestTiming] = []
        var cursor: String?
        var remaining: Int?

        repeat {
            let payload = try await client.graphQL(
                TrendQuery.mergedDocument,
                variables: [
                    "query": query,
                    "cursor": cursor as Any,
                ]
            )
            let page = TrendQuery.mergedPage(from: payload)
            timings += page.items
            remaining = page.remainingQuota
            cursor = page.cursor
        } while cursor != nil

        return (timings, remaining)
    }

    /// Who reviewed what in a repository, and how long each answer took.
    ///
    /// Paged until GitHub runs out of pull requests or the hourly budget
    /// runs low, whichever comes first. The caller is told which, because
    /// a ranking worked out of half the repository is worth showing and
    /// worth labelling.
    /// One stretch of a repository's reviewing.
    ///
    /// One stretch rather than the whole window, because the caller wants
    /// to show each piece as it lands: a minute and a half of spinner is
    /// indistinguishable from a minute and a half of nothing working.
    public func reviewerStats(
        repository: String,
        range: DateInterval,
        quotaFloor: Int
    ) async throws -> (
        pullRequests: [ReviewedPullRequest], total: Int, capped: Bool,
        remainingQuota: Int?, ranOut: Bool
    ) {
        var found: [ReviewedPullRequest] = []
        var cursor: String?
        var total: Int?
        var remaining: Int?
        var ranOut = false

        repeat {
            let payload = try await client.graphQL(
                ReviewerStatsQuery.document,
                variables: [
                    "query": ReviewerStatsQuery.query(repository: repository, range: range),
                    "cursor": cursor as Any,
                ]
            )
            let page = ReviewerStatsQuery.page(from: payload)
            found += page.items
            total = total ?? ReviewerStatsQuery.total(from: payload)
            remaining = page.remainingQuota
            cursor = page.cursor

            if let remaining, remaining < quotaFloor, cursor != nil {
                ranOut = true
                break
            }
        } while cursor != nil

        return (
            found,
            total ?? found.count,
            (total ?? 0) > ReviewerStatsQuery.searchCap,
            remaining,
            ranOut
        )
    }

    /// The latest reviews somebody wrote that say something, newest first.
    ///
    /// Read until `wanted` of them have words in them or the pull requests
    /// run out. Silent approvals are read past rather than counted: they
    /// say nothing about how their author writes, and a reviewer who
    /// approves a lot would otherwise hand over a hundred and fifty
    /// reviews of which twenty could be read.
    ///
    /// shortcut: the pull requests come newest-touched first, so a review
    /// left long ago on a pull request that moved yesterday can stand in
    /// for a slightly newer one; good enough for learning a voice, exact
    /// ordering would mean reading every review ever written.
    public func writtenReviews(
        by login: String, wanted: Int,
        progress: @Sendable (Int) async -> Void = { _ in }
    ) async throws -> [WrittenReview] {
        var found: [WrittenReview] = []
        var cursor: String?
        var pages = 0

        repeat {
            let payload = try await client.graphQL(
                ReviewHistoryQuery.document,
                variables: [
                    "query": ReviewHistoryQuery.search(by: login),
                    "cursor": cursor as Any,
                    "login": login,
                ]
            )
            let page = ReviewHistoryQuery.page(from: payload)
            found += page.items.filter(\.hasText)
            cursor = page.cursor
            pages += 1
            await progress(min(found.count, wanted))
            // A bound on what one press can spend: forty pages is a
            // thousand pull requests, which a reviewer with a hundred and
            // fifty reviews worth reading has long since passed.
        } while cursor != nil && found.count < wanted && pages < Self.mostReviewPages

        return Array(found.sorted { $0.submittedAt > $1.submittedAt }.prefix(wanted))
    }

    static let mostReviewPages = 40

    /// How long one person took over the reviews they were asked for.
    public func reviewResponses(
        matching query: String, viewer: String
    ) async throws -> (responses: [ReviewResponse], remainingQuota: Int?) {
        var responses: [ReviewResponse] = []
        var cursor: String?
        var remaining: Int?

        repeat {
            let payload = try await client.graphQL(
                MyTrendQuery.responseDocument,
                variables: [
                    "query": query,
                    "cursor": cursor as Any,
                    "login": viewer,
                ]
            )
            let page = MyTrendQuery.responsePage(from: payload, viewer: viewer)
            responses += page.items
            remaining = page.remainingQuota
            cursor = page.cursor
        } while cursor != nil

        return (responses, remaining)
    }

    /// How many pull requests were opened in one period, and how many of
    /// those a person opened.
    public func openedCounts(
        repository: String,
        period: DateInterval
    ) async throws -> (byPeople: Int, byEveryone: Int, remainingQuota: Int?) {
        var total = 0
        var bots = 0
        var cursor: String?
        var remaining: Int?

        repeat {
            let payload = try await client.graphQL(
                TrendQuery.openedDocument,
                variables: [
                    "query": TrendQuery.openedQuery(repository: repository, period: period),
                    "cursor": cursor as Any,
                ]
            )
            let page = TrendQuery.openedPage(from: payload)
            total += page.items.count
            bots += page.items.count { $0 }
            remaining = page.remainingQuota
            cursor = page.cursor
        } while cursor != nil

        return (total - bots, total, remaining)
    }

    /// The pull requests that were open across one stretch, with the dates
    /// that say when they came, went and changed between draft and ready.
    ///
    /// Paged to the end: this is a count, and a count of the first hundred
    /// is not a count. It stays cheap because the search already leaves out
    /// everything that was created and closed inside the stretch -- which,
    /// in a busy repository, is most of it.
    public func backlog(
        matching query: String,
        quotaFloor: Int
    ) async throws -> (
        items: [BacklogPullRequest], total: Int, remainingQuota: Int?, ranOut: Bool
    ) {
        var found: [BacklogPullRequest] = []
        var cursor: String?
        var total: Int?
        var remaining: Int?
        var ranOut = false
        // GitHub answers nothing past its thousandth result, so a loop
        // that keeps asking is asking for pages that cannot come.
        let pageLimit = BacklogQuery.searchCap / BacklogQuery.pageSize
        var pages = 0

        repeat {
            let payload = try await client.graphQL(
                BacklogQuery.document,
                variables: ["query": query, "cursor": cursor as Any]
            )
            let page = BacklogQuery.page(from: payload)
            found += page.items
            total = total ?? BacklogQuery.total(from: payload)
            remaining = page.remainingQuota
            cursor = page.cursor
            pages += 1

            // A floor, like the reviewer figures beside it. This query is
            // the one read in the trends load that is not bounded by a
            // period -- it covers a repository's whole standing backlog --
            // so ten pages of it can run the hour's budget down while the
            // check between periods waits its turn.
            if pages >= pageLimit { break }
            if let remaining, remaining < quotaFloor, cursor != nil {
                ranOut = true
                break
            }
        } while cursor != nil

        return (found, total ?? found.count, remaining, ranOut)
    }

    /// One person's pull requests from one period, with what was said on
    /// them.
    public func myPullRequests(
        matching query: String
    ) async throws -> (facts: [MyPullRequestFacts], remainingQuota: Int?) {
        var facts: [MyPullRequestFacts] = []
        var cursor: String?
        var remaining: Int?

        repeat {
            let payload = try await client.graphQL(
                MyTrendQuery.document,
                variables: ["query": query, "cursor": cursor as Any]
            )
            let page = MyTrendQuery.page(from: payload)
            facts += page.items
            remaining = page.remainingQuota
            cursor = page.cursor
        } while cursor != nil

        return (facts, remaining)
    }

    /// Marks one thread read. This changes state on GitHub, including in the
    /// web inbox, so it only ever runs on an explicit action.
    public func markRead(threadID: String) async throws {
        guard let url = URL(string: "https://api.github.com/notifications/threads/\(threadID)") else {
            throw GitHubError.decoding("invalid thread id")
        }
        try await client.patch(url)
    }

    /// Files a thread away, as the web's inbox does with "Done".
    public func markDone(threadID: String) async throws {
        try await client.delete(try Self.thread(threadID))
    }

    /// Stops the news about a thread until this person writes in it or is
    /// named in it again.
    public func unsubscribe(threadID: String) async throws {
        try await client.delete(try Self.thread(threadID).appendingPathComponent("subscription"))
    }

    private static func thread(_ id: String) throws -> URL {
        guard let url = URL(string: "https://api.github.com/notifications/threads/\(id)") else {
            throw GitHubError.decoding("invalid thread id")
        }
        return url
    }

    /// Every list in one request: whatever searches the saved lists come to,
    /// each under its own alias.
    /// Every list's rows, paged until GitHub runs out or the cap is reached.
    ///
    /// The first request covers all the searches at once; only the ones with
    /// more to give are asked again, together, so a queue of a hundred and
    /// nine costs two requests rather than two per list.
    /// - Parameter onPage: Told after each round what has arrived so far,
    ///   for a caller that would rather show a part than nothing. The whole
    ///   answer still comes back at the end; this is the same rows, earlier.
    ///   Main-actor bound because the only thing worth doing with a part of
    ///   an answer is putting it on screen.
    /// - Parameter projects: Whether the token may read boards. Passed
    ///   through to the issue rows, which carry the board they sit on
    ///   only where it is true -- GitHub refuses a whole query over a
    ///   field the token cannot see.
    public func lists(
        _ searches: [ListSearch],
        viewer: String? = nil,
        projects: Bool = false,
        onPage: (@MainActor (ListResults) -> Void)? = nil
    ) async throws -> (
        results: ListResults,
        unread: [String: Int],
        budget: RateBudget?,
        failures: [String: String]
    ) {
        guard !searches.isEmpty else { return (ListResults(), [:], nil, [:]) }

        var results = ListResults()
        var budget: RateBudget?
        // Every round is charged separately, and the sentence in settings
        // is about what one refresh costs, not one request of it.
        var spent = 0
        /// Lists GitHub refused, kept out of the way of the ones it did not.
        var failures: [String: String] = [:]
        var round: [(search: ListSearch, cursor: String?)] = searches.map { ($0, nil) }
        var isFirstRound = true
        /// Lists that still had pages when the cap stopped them, which is
        /// the only case where anything can honestly be called missing.
        var stoppedAtCap: Set<String> = []
        // A page that reports another page while yielding no new rows would
        // otherwise keep this going; the cap counts rows, not requests.
        //
        // Counted rather than written down, because the first page is
        // smaller than the ones after it: one round for it, then as many
        // full pages as the cap still has room for.
        var roundsLeft = 1 + {
            let afterFirst = max(0, ListQuery.maximumItems - ListQuery.firstPageSize)
            return (afterFirst + ListQuery.pageSize - 1) / ListQuery.pageSize
        }()

        while !round.isEmpty, roundsLeft > 0 {
            roundsLeft -= 1
            let batch = round.map(\.search)
            var cursors: [Int: String] = [:]
            for (position, entry) in round.enumerated() where entry.cursor != nil {
                cursors[position] = entry.cursor
            }

            // The answer rather than only the data: one list written with
            // a qualifier GitHub will not take should not stop the others
            // from refreshing.
            let answer = try await client.graphQLAnswer(
                ListQuery.document(batch, cursors: cursors, projects: projects)
            )
            let payload = answer.data
            failures.merge(ListParser.failures(answer.failures, searches: batch)) { held, _ in held }
            // A complaint that names no list is about the request itself,
            // and there is nothing partial to salvage from that.
            //
            // Asked of this round's own complaints. Testing whether the
            // accumulated dictionary was empty meant one list that failed
            // on page one stood as the explanation for every complaint in
            // every round after it -- so a request-level error on a later
            // page was swallowed, the paging loop ran dry, and the lists
            // that still had pages to fetch were presented as complete.
            let unnamed = ListParser.unnamed(answer.failures, searches: batch)
            if !unnamed.isEmpty {
                throw GitHubError.graphQL(unnamed.map(\.message))
            }
            let page = ListParser.results(from: payload, searches: batch, viewer: viewer)
            if let reading = ListParser.budget(from: payload) {
                spent += reading.cost
                budget = reading
            }

            // Totals from the first round only: every page repeats them, and
            // only the first round covers every search.
            if isFirstRound { results.totals = page.totals }
            isFirstRound = false
            results.absorb(page)
            // Every round, not only the first: what has been absorbed only
            // grows, so each of these says more than the one before and
            // none of them takes anything back.
            if let onPage { await onPage(results) }

            let stops = ListParser.pages(from: payload, searches: batch)
            round = round.enumerated().compactMap { position, entry in
                guard let cursor = stops[position]?.cursor else { return nil }
                guard results.count(in: entry.search.listID) < ListQuery.maximumItems else {
                    stoppedAtCap.insert(entry.search.listID)
                    return nil
                }
                return (entry.search, cursor)
            }
        }

        // Anything still asking for pages when the rounds ran out was cut
        // short as surely as one that hit the row cap.
        for entry in round { stoppedAtCap.insert(entry.search.listID) }

        return (results, results.unread(stoppedAt: stoppedAtCap), budget?.costing(spent), failures)
    }

    /// The text and the end of the thread behind one issue, fetched when its
    /// row is opened rather than for the whole list.
    public func issueDetail(
        id: String, projects: Bool = false, columns: Bool = false
    ) async throws -> IssueDetail {
        let payload = try await client.graphQL(
            IssueQuery.detailDocument(projects: projects, columns: columns),
            variables: ["id": id]
        )
        return try IssueQuery.detail(from: payload)
    }
}
