import Foundation

/// The jumps through a diff that go by what is left to do rather than by
/// what comes next.
public enum DiffJump: String, CaseIterable, Sendable {
    case nextConversation
    case previousConversation
    case nextUnviewed
    case viewedAndNext

    public var label: String {
        switch self {
        case .nextConversation: "Next Open Conversation"
        case .previousConversation: "Previous Open Conversation"
        case .nextUnviewed: "Next Unviewed File"
        case .viewedAndNext: "Mark as Viewed and Go to Next"
        }
    }
}

/// A conversation on the diff, as somewhere to go.
public struct ConversationStop: Hashable, Sendable {
    public let threadID: String
    public let isOpen: Bool
    public let hit: DiffHit
}

/// Where the jumps land.
///
/// They go round: unlike the pager, which walks a diff with a first file
/// and a last one, these look for something still open -- and one left
/// behind near the top is exactly what somebody at the end wants to hear
/// about.
public enum DiffJumps {
    /// The next open conversation, in reading order.
    ///
    /// - Parameters:
    ///   - last: the one the last jump went to. Counted from while its
    ///     file is still being read, settled since or not.
    ///   - path: the file being read, counted from otherwise.
    public static func conversation(
        _ step: Int, from last: String?, at path: String?,
        in stops: [ConversationStop], files: [ChangedFile]
    ) -> ConversationStop? {
        guard stops.contains(where: \.isOpen) else { return nil }
        let place = Dictionary(
            files.enumerated().map { ($1.path, $0) }, uniquingKeysWith: { first, _ in first }
        )
        let here = path.flatMap { place[$0] } ?? -1
        // The file above counts as well: a conversation near the top of its
        // file is shown with the end of that one over it, and it is the top
        // of the column that says which file is being read.
        if let last, let index = stops.firstIndex(where: { $0.threadID == last }),
            let file = place[stops[index].hit.path], file == here || file == here + 1
        {
            return first(around: index, step, in: stops)
        }
        // Between two stops otherwise: before the first of this file, in
        // both directions.
        let following = stops.firstIndex { (place[$0.hit.path] ?? 0) >= here } ?? stops.count
        return first(around: step > 0 ? following - 1 : following, step, in: stops)
    }

    private static func first(
        around index: Int, _ step: Int, in stops: [ConversationStop]
    ) -> ConversationStop? {
        let count = stops.count
        return (1...count).lazy
            .map { stops[((index + $0 * step.signum()) % count + count) % count] }
            .first(where: \.isOpen)
    }

    /// The next file that has not been ticked off, not counting this one.
    public static func unviewed(
        after path: String?, in files: [ChangedFile], isViewed: (String) -> Bool
    ) -> String? {
        let index = files.firstIndex { $0.path == path }
        let order = index.map { Array(files[($0 + 1)...] + files[..<$0]) } ?? files
        return order.first { !isViewed($0.path) }?.path
    }
}

extension Notification.Name {
    /// Asked for from the menu and addressed to one review, as
    /// `diffStepFile` is.
    public static let diffJump = Notification.Name("GitHubMonitor.diffJump")
}
