import Foundation

/// Where a notification leads when it is clicked.
public enum NewsTarget: Hashable, Sendable {
    /// Straight into the review: somebody is waiting for one.
    case review(String)
    /// The pull request's own pane, for one's own work.
    case pullRequest(String)
    case issue(String)
    case mention(String)
    /// Several things at once: the window, and whatever it was showing.
    case window

    /// As a notification can carry it, and back.
    var stored: [String: String] {
        switch self {
        case .review(let id): ["kind": "review", "id": id]
        case .pullRequest(let id): ["kind": "pullRequest", "id": id]
        case .issue(let id): ["kind": "issue", "id": id]
        case .mention(let id): ["kind": "mention", "id": id]
        case .window: ["kind": "window", "id": ""]
        }
    }

    init?(stored: [AnyHashable: Any]) {
        guard let kind = stored["kind"] as? String, let id = stored["id"] as? String else {
            return nil
        }
        switch kind {
        case "review": self = .review(id)
        case "pullRequest": self = .pullRequest(id)
        case "issue": self = .issue(id)
        case "mention": self = .mention(id)
        case "window": self = .window
        default: return nil
        }
    }
}

/// One thing that happened between two refreshes and is worth saying.
public struct News: Identifiable, Hashable, Sendable {
    public let id: String
    public let title: String
    public let subtitle: String
    public let body: String
    public let target: NewsTarget

    public init(id: String, title: String, subtitle: String, body: String, target: NewsTarget) {
        self.id = id
        self.title = title
        self.subtitle = subtitle
        self.body = body
        self.target = target
    }
}

/// Tells what is new from what was already there.
///
/// Every list is followed whether or not it is one to speak up about, so
/// that switching it on says what happens from then on rather than reading
/// out everything in it. For the same reason nothing is said about the
/// first answer after a launch: it is what there is, not what is new.
public struct NewsWatch: Sendable {
    /// One list as a refresh left it.
    public struct Snapshot: Sendable {
        public let list: SavedList
        /// The rows on screen, after the filters the list applies itself.
        public let pullRequests: [PullRequestItem]
        public let issues: [IssueItem]
        /// Whether GitHub was asked for more than it would page through.
        /// What enters such a list may have been there all along.
        public let isCutShort: Bool

        public init(
            list: SavedList, pullRequests: [PullRequestItem] = [], issues: [IssueItem] = [],
            isCutShort: Bool = false
        ) {
            self.list = list
            self.pullRequests = pullRequests
            self.issues = issues
            self.isCutShort = isCutShort
        }
    }

    /// What decides which rows a list holds. A list asked something else
    /// answers with other rows, and none of them are news.
    private struct Question: Hashable, Sendable {
        let query: String
        let hiddenTypes: Set<String>
        let includeDrafts: Bool
        let filters: [String]
    }

    private struct Known: Sendable {
        var question: Question
        /// When each row was last seen in the list.
        var seen: [String: Date]
    }

    /// How long a row has to have been away to be news when it returns.
    ///
    /// GitHub's search lags and flickers: a row can drop out of one answer
    /// and be back in the next. A review asked for a second time comes back
    /// after somebody has worked on it, which takes longer than that.
    static let absence: TimeInterval = 900

    /// At most this many are said one by one. Beyond that they are said in
    /// one: ten banners in a row are ten banners nobody reads.
    static let mostAtOnce = 4

    private var lists: [String: Known] = [:]
    private var pullRequests: [String: PullRequestItem] = [:]
    private var mentions: [String: Date]?
    private var lastLook: Date?

    public init() {}

    /// Notes rows the reader has put back themselves, so their return is
    /// not announced to the person who brought it about.
    public mutating func expect(_ id: String, at now: Date = .now) {
        for key in lists.keys { lists[key]?.seen[id] = now }
    }

    /// What happened since the last look.
    ///
    /// Lists that GitHub refused this time are to be left out rather than
    /// handed over empty: an empty list would make news of every row when
    /// it answers again.
    public mutating func look(
        at snapshots: [Snapshot], mentions current: [NotificationItem], filters: [String] = [],
        watched: Set<String>, at now: Date = .now
    ) -> [News] {
        var news: [News] = []
        var said = Set<String>()
        func add(_ item: News) {
            if said.insert(item.id).inserted { news.append(item) }
        }

        for snapshot in snapshots {
            let isWatched = watched.contains(snapshot.list.id)
            for id in arrivals(in: snapshot, filters: filters, at: now) where isWatched {
                if let item = snapshot.pullRequests.first(where: { $0.id == id }) {
                    // Opening one yourself is not news to you.
                    guard !item.viewerDidAuthor else { continue }
                    add(Self.arrival(of: item, in: snapshot.list))
                } else if let item = snapshot.issues.first(where: { $0.id == id }) {
                    add(Self.arrival(of: item, in: snapshot.list))
                }
            }
            guard isWatched else { continue }
            for item in snapshot.pullRequests where item.viewerDidAuthor {
                guard let before = pullRequests[item.id] else { continue }
                for change in Self.changes(from: before, to: item) { add(change) }
            }
        }
        for snapshot in snapshots {
            for item in snapshot.pullRequests { pullRequests[item.id] = item }
        }

        if let before = mentions, watched.contains(ListVisibility.mentionsKey) {
            for item in current where before[item.id].map({ $0 < item.updatedAt }) ?? true {
                add(Self.mention(item))
            }
        }
        // Kept beyond the thread being read: it comes back under the same
        // name when somebody writes in it again.
        mentions = (mentions ?? [:]).merging(
            current.map { ($0.id, $0.updatedAt) }, uniquingKeysWith: max
        )
        lastLook = now

        return Self.gathered(news)
    }

    private mutating func arrivals(
        in snapshot: Snapshot, filters: [String], at now: Date
    ) -> [String] {
        let question = Question(
            query: snapshot.list.query, hiddenTypes: snapshot.list.hiddenTypes,
            includeDrafts: snapshot.list.includeDrafts, filters: filters
        )
        let ids = snapshot.pullRequests.map(\.id) + snapshot.issues.map(\.id)
        let here = Dictionary(ids.map { ($0, now) }, uniquingKeysWith: { first, _ in first })
        guard let known = lists[snapshot.list.id], known.question == question else {
            lists[snapshot.list.id] = Known(question: question, seen: here)
            return []
        }
        lists[snapshot.list.id]?.seen.merge(here) { _, new in new }

        let created = Dictionary(
            snapshot.pullRequests.map { ($0.id, $0.createdAt) }
                + snapshot.issues.map { ($0.id, $0.createdAt) },
            uniquingKeysWith: { first, _ in first }
        )
        return ids.filter { id in
            if let last = known.seen[id] { return now.timeIntervalSince(last) > Self.absence }
            guard snapshot.isCutShort, let lastLook else { return true }
            return (created[id] ?? .distantPast) > lastLook
        }
    }

    // MARK: - Words

    private static func arrival(of item: PullRequestItem, in list: SavedList) -> News {
        News(
            id: "new.\(item.id)", title: list.title,
            subtitle: "\(item.repository) #\(item.number)",
            body: "\(item.title) \u{2014} \(item.author)", target: .review(item.id)
        )
    }

    private static func arrival(of item: IssueItem, in list: SavedList) -> News {
        News(
            id: "new.\(item.id)", title: list.title,
            subtitle: "\(item.repository) #\(item.number)",
            body: "\(item.title) \u{2014} \(item.author)", target: .issue(item.id)
        )
    }

    private static func mention(_ item: NotificationItem) -> News {
        News(
            id: "mention.\(item.id)", title: item.reason.label,
            subtitle: item.repository, body: item.title, target: .mention(item.id)
        )
    }

    /// What happened to one's own pull request.
    ///
    /// By the reviewers' tally rather than GitHub's verdict: a repository
    /// that requires no review has no verdict, and somebody approving there
    /// is worth hearing about all the same.
    static func changes(from before: PullRequestItem, to now: PullRequestItem) -> [News] {
        func news(_ kind: String, _ title: String) -> News {
            News(
                id: "\(kind).\(now.id)", title: title,
                subtitle: "\(now.repository) #\(now.number)", body: now.title,
                target: .pullRequest(now.id)
            )
        }
        var changes: [News] = []
        if now.reviews.declined > before.reviews.declined {
            changes.append(news("changes", "Changes requested"))
        }
        if now.reviews.accepted > before.reviews.accepted {
            changes.append(news("approved", "Approved"))
        }
        // Failing again after a push is news again, even where no refresh
        // happened to see the checks running in between.
        if now.checks == .failure,
            before.checks != .failure || before.headCommit != now.headCommit {
            changes.append(news("checks", "Checks failed"))
        }
        return changes
    }

    static func gathered(_ news: [News]) -> [News] {
        guard news.count > mostAtOnce else { return news }
        let first = news.prefix(3).map { "\($0.title): \($0.body)" }
        return [News(
            id: "several", title: "\(news.count) new things on GitHub", subtitle: "",
            body: (first + ["and \(news.count - 3) more"]).joined(separator: "\n"),
            target: .window
        )]
    }
}
