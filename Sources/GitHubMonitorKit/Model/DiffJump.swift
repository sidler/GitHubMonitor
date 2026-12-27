import Foundation

/// The ways of getting about a diff that have a key of their own.
public enum DiffJump: String, CaseIterable, Sendable {
    case nextConversation
    case previousConversation
    case nextUnviewed
    case viewedAndNext
    case nextChange
    case previousChange
    case back
    case forward
    case quickOpen
    case definition
    case lastChange
    case blame
    case openInEditor

    public var label: String {
        switch self {
        case .nextConversation: "Next Open Conversation"
        case .previousConversation: "Previous Open Conversation"
        case .nextUnviewed: "Next Unviewed File"
        case .viewedAndNext: "Mark as Viewed and Go to Next"
        case .nextChange: "Next Change"
        case .previousChange: "Previous Change"
        case .back: "Go Back"
        case .forward: "Go Forward"
        case .quickOpen: "Open File Quickly\u{2026}"
        case .definition: "Definition and Usages"
        case .lastChange: "Who Last Changed This Line"
        case .blame: "Show or Hide Who Wrote Each Line"
        case .openInEditor: "Open in Editor"
        }
    }

    /// Whether its key means something in a text being written, and has to
    /// be left to it there.
    public var yieldsToTyping: Bool { self == .nextChange || self == .previousChange }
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

    /// The first line of every run of changed lines, in reading order.
    ///
    /// Unlike the other jumps these do not go round: they are how a diff is
    /// read from top to bottom, and the end of it is worth noticing.
    ///
    /// - Parameters:
    ///   - from: where the reader is, as closely as is known.
    ///   - path: the file being read, whose top counts where `from` is in
    ///     no file or has no line.
    public static func change(
        _ step: Int, from: DiffLanding?, at path: String?, in files: [ChangedFile]
    ) -> DiffLanding? {
        let here = from ?? path.map { DiffLanding(path: $0) }
        let file = here.flatMap { here in files.firstIndex { $0.path == here.path } }
        if let file, let line = here?.line, let patch = files[file].patch {
            let numbers = DiffLineNumbers.read(patch)
            let row = numbers.firstIndex { line.side == .new ? $0.new == line.number : $0.old == line.number }
            if let row {
                let starts = changeStarts(in: numbers)
                let found = step > 0 ? starts.first { $0 > row } : starts.last { $0 < row }
                if let found { return landing(numbers[found], in: files[file].path) }
            }
        } else if let file, step > 0, let first = edge(of: files[file], first: true) {
            return first
        }
        let others = step > 0
            ? Array(files[((file ?? -1) + 1)...]) : Array(files[..<(file ?? files.count)].reversed())
        return others.lazy.compactMap { edge(of: $0, first: step > 0) }.first
    }

    /// Where a file starts to change.
    public static func firstChange(of file: ChangedFile) -> DiffSpot? {
        edge(of: file, first: true)?.line
    }

    private static func edge(of file: ChangedFile, first: Bool) -> DiffLanding? {
        guard let patch = file.patch else { return nil }
        let numbers = DiffLineNumbers.read(patch)
        let starts = changeStarts(in: numbers)
        return (first ? starts.first : starts.last).flatMap { landing(numbers[$0], in: file.path) }
    }

    private static func landing(_ number: DiffLineNumber, in path: String) -> DiffLanding? {
        DiffSearch.line(number).map { DiffLanding(path: path, line: $0) }
    }

    /// Rows where changed lines begin. A changed line is in one file only.
    private static func changeStarts(in numbers: [DiffLineNumber]) -> [Int] {
        func isChange(_ number: DiffLineNumber) -> Bool { (number.old == nil) != (number.new == nil) }
        return numbers.indices.filter { index in
            isChange(numbers[index]) && (index == 0 || !isChange(numbers[index - 1]))
        }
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
