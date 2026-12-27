import Foundation

/// A label on an issue, in the colour GitHub draws it.
public struct IssueLabel: Identifiable, Hashable, Sendable {
    /// GitHub's node id, which is what the mutations that set and clear
    /// labels take -- they will not take a name.
    ///
    /// Falls back to the name where none was given, which keeps a label
    /// built by hand identifiable and is the only thing a list built
    /// before this field existed could have used anyway. A label with no
    /// id can be shown; it cannot be taken off.
    public let id: String
    public let name: String
    /// Six hex digits, as GitHub reports them -- without a leading "#".
    public let color: String

    /// Whether GitHub would accept this one in a mutation.
    public var isReal: Bool { id != name }

    public init(id: String? = nil, name: String, color: String) {
        self.id = id ?? name
        self.name = name
        self.color = color
    }

    /// The colour as fractions of one, or nil for anything this does not
    /// understand -- a label whose colour cannot be read is still a label.
    public var components: (red: Double, green: Double, blue: Double)? {
        let hex = color
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
            .trimmingCharacters(in: .whitespaces)
        guard hex.count == 6, let value = Int(hex, radix: 16) else { return nil }
        return (
            Double((value >> 16) & 0xFF) / 255,
            Double((value >> 8) & 0xFF) / 255,
            Double(value & 0xFF) / 255
        )
    }

    /// Whether dark text reads better on this colour than white.
    ///
    /// GitHub's palette runs from near-black to near-white, so one fixed
    /// foreground colour makes half the labels unreadable. The weights are
    /// the usual luminance ones: the eye is far more sensitive to green than
    /// to blue.
    public var prefersDarkText: Bool {
        guard let components else { return true }
        let luminance =
            0.299 * components.red + 0.587 * components.green + 0.114 * components.blue
        return luminance > 0.6
    }
}

/// The colours GitHub offers for an issue type.
///
/// A fixed palette rather than a hex value, unlike labels: the organisation
/// picks one of these eight when it defines the type.
public enum IssueTypeColor: String, Hashable, Sendable, Codable, CaseIterable {
    case gray = "GRAY"
    case blue = "BLUE"
    case green = "GREEN"
    case yellow = "YELLOW"
    case orange = "ORANGE"
    case red = "RED"
    case pink = "PINK"
    case purple = "PURPLE"

    /// Anything GitHub adds later is drawn in the neutral colour rather than
    /// dropped: a type with no colour still has a name worth reading.
    public init(apiValue: String?) {
        self = IssueTypeColor(rawValue: apiValue ?? "") ?? .gray
    }
}

/// What kind of work an issue is: the organisation's own types, such as
/// Bug, Task, Feature or Epic.
///
/// Not a label. The type is one value per issue, set from a list the
/// organisation maintains, which is why it is worth its own place in a row
/// rather than being lost among however many labels an issue carries.
public struct IssueType: Hashable, Sendable {
    public let name: String
    public let color: IssueTypeColor

    public init(name: String, color: IssueTypeColor) {
        self.name = name
        self.color = color
    }
}

/// An issue assigned to the user.
///
/// Deliberately not a `PullRequestItem` with the pull request parts left
/// empty: an issue has no draft state, no checks and no reviewers, and a
/// shared type would carry four fields that are always zero here and make
/// every list read them.
public struct IssueItem: Identifiable, Hashable, Sendable, ListedItem {
    public let id: String
    public let number: Int
    public let title: String
    /// "owner/name"
    public let repository: String
    public let author: String
    public let authorAvatarURL: URL?
    public let url: URL
    public let createdAt: Date
    public let updatedAt: Date
    /// How much has been said on it -- the only signal in a row that
    /// something is moving.
    public let comments: Int
    public var labels: [IssueLabel]
    /// Nil when the issue is in no milestone, which most are.
    public let milestone: String?
    /// Nil where the organisation has no types, or none was set on this one.
    public let type: IssueType?
    /// The pull requests that answer this issue, as GitHub links them --
    /// including the closed and merged ones, because a merged pull request
    /// is usually the one being looked for.
    public let links: [ItemLink]
    /// How many pull requests GitHub links, of which at most five are in
    /// `links`.
    public let linkedTotal: Int
    /// How far through its children this one is, where it has any. Nil for
    /// the great majority that have none.
    ///
    /// On the row as well as in the pane because a list of epics is read
    /// to find out which are nearly done, and opening twenty of them one
    /// at a time to learn that is the thing the list is for.
    public let progress: SubIssueProgress?
    /// The board this issue sits on, for grouping a list by it. The first
    /// of them where there are several: a row belongs under one heading,
    /// and the pane lists every board an issue is on.
    ///
    /// Nil where it is on none, and nil for every issue where the token
    /// may not read boards at all -- the list does not ask then, because
    /// GitHub refuses the whole query over a field a token cannot see.
    public let project: String?

    public init(
        id: String,
        number: Int,
        title: String,
        repository: String,
        author: String,
        authorAvatarURL: URL?,
        url: URL,
        createdAt: Date? = nil,
        updatedAt: Date,
        comments: Int = 0,
        labels: [IssueLabel] = [],
        milestone: String? = nil,
        type: IssueType? = nil,
        links: [ItemLink] = [],
        linkedTotal: Int? = nil,
        progress: SubIssueProgress? = nil,
        project: String? = nil
    ) {
        self.id = id
        self.number = number
        self.title = title
        self.repository = repository
        self.author = author
        self.authorAvatarURL = authorAvatarURL
        self.url = url
        self.createdAt = createdAt ?? updatedAt
        self.updatedAt = updatedAt
        self.comments = comments
        self.labels = labels
        self.milestone = milestone
        self.type = type
        self.links = links
        self.linkedTotal = linkedTotal ?? links.count
        self.progress = progress
        self.project = project
    }

    /// The heading this issue sits under when the list is grouped by type,
    /// and the name the type filter knows it by.
    public var typeName: String { type?.name ?? Self.untyped }

    /// What an issue with no type is called, wherever one has to be named.
    public static let untyped = "No type"

    /// The heading this issue sits under when the list is grouped by board.
    public var projectName: String { project ?? Self.noProject }

    /// What an issue on no board is called. Also what every issue is
    /// called where the token may not read boards, which is why it reads
    /// as a statement about the issue rather than about the token.
    public static let noProject = "No project"

    /// The timestamp the list is ordered on, as the pull request lists do it:
    /// one switch in the toolbar orders every list, since they answer the
    /// same question about different things.
    public func date(for sort: PullRequestSort) -> Date {
        switch sort {
        case .updated: updatedAt
        case .created: createdAt
        }
    }
}

/// One comment on an issue, as the detail pane shows it.
public struct IssueComment: Identifiable, Hashable, Sendable {
    public let id: String
    public let author: String
    public let avatarURL: URL?
    public let createdAt: Date
    public internal(set) var body: String
    /// How it is changed, where it is one's own to change. Nil leaves it
    /// something to read, which is what everybody else's are.
    public var editing: ConversationQuery.Kind?
    public internal(set) var reactions: [Reaction]
    /// Whether this person may leave one. A locked conversation takes none.
    public var canReact: Bool

    public init(
        id: String, author: String, avatarURL: URL?, createdAt: Date, body: String,
        editing: ConversationQuery.Kind? = nil, reactions: [Reaction] = [], canReact: Bool = false
    ) {
        self.id = id
        self.author = author
        self.avatarURL = avatarURL
        self.createdAt = createdAt
        self.body = body
        self.editing = editing
        self.reactions = reactions
        self.canReact = canReact
    }
}

/// What the detail pane shows for one issue, fetched when its row is opened.
/// Putting a label on an item and taking it off again.
public enum LabelChange {
    /// What the item carries once this one is set or cleared.
    ///
    /// By id rather than by name: two labels can read alike across
    /// repositories, and the id is what GitHub is told. Sorted, because
    /// a label that appears where the eye is not expecting it reads as a
    /// different label.
    public static func after(
        _ current: [IssueLabel], setting label: IssueLabel, to wanted: Bool
    ) -> [IssueLabel] {
        var after = current.filter { $0.id != label.id }
        if wanted { after.append(label) }
        return after.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
}

extension IssueItem {
    /// The same issue with different labels, for showing a change before
    /// GitHub has agreed to it.
    ///
    /// The list carries its own copy of an issue's labels, and the pane
    /// falls back to it whenever the detail has none -- so a change
    /// written only into the detail is one the pane may go on not
    /// showing.
    public func withLabels(_ labels: [IssueLabel]) -> IssueItem {
        var copy = self
        copy.labels = labels
        return copy
    }
}

public struct IssueDetail: Hashable, Sendable {
    /// The issue's own text. Empty when it was opened with a title only.
    public let body: String
    /// Every label it carries, with the ids the mutations need.
    ///
    /// Here as well as on the row because the row's list is cut to what
    /// fits a line, and a pane that offers to change them has to be
    /// looking at all of them.
    public private(set) var labels: [IssueLabel]

    /// The same detail with a different set of labels, for showing a
    /// change before GitHub has confirmed it.
    public func withLabels(_ labels: [IssueLabel]) -> IssueDetail {
        var changed = self
        changed.labels = labels
        return changed
    }

    /// The same detail with the boards in different columns, for showing
    /// a move before GitHub has confirmed it.
    public func withProjects(_ projects: [LinkedProject]) -> IssueDetail {
        var changed = self
        changed.projects = projects
        return changed
    }

    /// The same detail given to these people.
    public func withAssignees(_ assignees: [String]) -> IssueDetail {
        var changed = self
        changed.assignees = assignees
        return changed
    }
    /// The newest comments, oldest of those first, so the thread reads
    /// downwards the way it does on GitHub.
    public internal(set) var comments: [IssueComment]
    /// Every comment, including the ones not fetched -- the pane says so
    /// rather than pretending the thread is as short as what it shows.
    public internal(set) var totalComments: Int
    /// The issues filed under this one, in the order GitHub lists them --
    /// which is the order somebody put them in, not any sort of ours.
    public let subIssues: [RelatedIssue]
    /// How many of them are done. Nil where there are none, which is most
    /// issues: the pane then shows nothing rather than an empty bar.
    public let progress: SubIssueProgress?
    /// The issue this one is filed under, where there is one.
    ///
    /// Worth as much room as the children, and more often: an issue is far
    /// more likely to be somebody's sub-task than to have sub-tasks of its
    /// own, and "what is this part of" is the question that otherwise
    /// sends you to the browser.
    public let parent: RelatedIssue?
    /// Where it stands. The lists it arrives in are mostly `is:open`, but
    /// not all of them, and an issue read from a link or a sub-issue row
    /// may be any state at all.
    public let state: LinkedSummary.State
    /// Who it is on, empty where nobody has been named.
    public private(set) var assignees: [String]
    /// The boards it sits on, where the token may read them.
    public private(set) var projects: [LinkedProject]
    /// The node a comment is written on. Known from the row for an issue in
    /// a list; a conversation reached through a notification has only this.
    public let subjectID: String?
    public let abilities: IssueAbilities

    public init(
        body: String,
        comments: [IssueComment],
        totalComments: Int,
        labels: [IssueLabel] = [],
        subIssues: [RelatedIssue] = [],
        progress: SubIssueProgress? = nil,
        parent: RelatedIssue? = nil,
        state: LinkedSummary.State = .open,
        assignees: [String] = [],
        projects: [LinkedProject] = [],
        subjectID: String? = nil,
        abilities: IssueAbilities = IssueAbilities()
    ) {
        self.subjectID = subjectID
        self.abilities = abilities
        self.body = body
        self.labels = labels
        self.comments = comments
        self.totalComments = totalComments
        self.subIssues = subIssues
        self.progress = progress
        self.parent = parent
        self.state = state
        self.assignees = assignees
        self.projects = projects
    }

    /// How many children GitHub counted beyond the ones listed, so a long
    /// list says it is cut rather than looking complete.
    public var unlistedSubIssues: Int {
        max(0, (progress?.total ?? 0) - subIssues.count)
    }

    /// How many comments came before the ones on screen.
    public var olderComments: Int { max(0, totalComments - comments.count) }
}

/// Lifecycle of a lazily fetched issue detail.
public enum IssueDetailState: Equatable, Sendable {
    case loading
    case loaded(IssueDetail)
    case failed(String)
}

/// One type present in the list, with how many issues carry it.
public struct IssueTypeTally: Identifiable, Hashable, Sendable {
    public var id: String { name }
    public let name: String
    /// Nil for the bucket of issues with no type at all.
    public let color: IssueTypeColor?
    public let count: Int

    public init(name: String, color: IssueTypeColor?, count: Int) {
        self.name = name
        self.color = color
        self.count = count
    }

    public var isUntyped: Bool { color == nil }
}

/// Narrows the issue list to the repositories and the types being watched.
public enum IssueFilter {
    /// Types are stored by the names that are *hidden*, so a type the
    /// organisation adds later shows up by itself rather than waiting to be
    /// switched on.
    public static func apply(
        _ items: [IssueItem],
        hiddenTypes: Set<String>,
        repositoryFilters: [String]
    ) -> [IssueItem] {
        let matching = PullRequestFilter.matchingRepositories(
            items,
            repositoryFilters: repositoryFilters
        )
        guard !hiddenTypes.isEmpty else { return matching }
        return matching.filter { !hiddenTypes.contains($0.typeName) }
    }

    /// The types present, most-used first is *not* what this returns: the
    /// filter menu is read by name, so the order is alphabetical with the
    /// untyped bucket last, and stays put as counts change.
    public static func tallies(of items: [IssueItem]) -> [IssueTypeTally] {
        var counts: [String: Int] = [:]
        var colors: [String: IssueTypeColor] = [:]

        for item in items {
            counts[item.typeName, default: 0] += 1
            if let type = item.type { colors[type.name] = type.color }
        }

        return counts
            .map { IssueTypeTally(name: $0.key, color: colors[$0.key], count: $0.value) }
            .sorted { lhs, rhs in
                if lhs.isUntyped != rhs.isUntyped { return rhs.isUntyped }
                return lhs.name.localizedStandardCompare(rhs.name) == .orderedAscending
            }
    }

    /// The order the list takes when it is sorted by type: by type name,
    /// untyped last, and within a type by the date the rows are showing.
    public static func sorted(_ items: [IssueItem], by sort: ListSort) -> [IssueItem] {
        items.sorted { lhs, rhs in
            if sort == .type, lhs.typeName != rhs.typeName {
                let left = lhs.type, right = rhs.type
                // An issue with no type sorts after every named one rather
                // than under "N" for "No type".
                if (left == nil) != (right == nil) { return right == nil }
                return lhs.typeName.localizedStandardCompare(rhs.typeName) == .orderedAscending
            }

            let left = lhs.date(for: sort.date)
            let right = rhs.date(for: sort.date)
            // Timestamps collide where a batch was opened at once; the id
            // keeps rows from swapping places on every refresh.
            return left == right ? lhs.id > rhs.id : left > right
        }
    }
}

/// Which repository's labels were asked for, and what was typed.
public struct LabelRequest: Hashable, Sendable {
    public let repository: String
    public let query: String

    public init(repository: String, query: String) {
        self.repository = repository
        self.query = query
    }
}

public enum LabelCatalogueState: Equatable, Sendable {
    case loading
    case loaded(LabelQuery.Catalogue)
    case failed(String)
}
