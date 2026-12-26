import Foundation

/// A pull request somebody does not want to look at yet, and until when.
///
/// Kept here and not on GitHub: whoever asked for the review is still
/// waiting, and nothing about that has changed. It leaves the lists and
/// their counts, and comes back by itself.
public struct PutOff: Hashable, Codable, Sendable {
    /// When it was put off, so one that never comes back is let go of.
    public let since: Date
    /// It comes back at this time.
    public let until: Date?
    /// Or as soon as its last commit is another than this one.
    public let commit: String?

    public init(since: Date, until: Date? = nil, commit: String? = nil) {
        self.since = since
        self.until = until
        self.commit = commit
    }

    /// Whether the pull request is still to stay out of sight.
    public func hides(_ item: PullRequestItem, at now: Date = .now) -> Bool {
        if let until { return now < until }
        if let commit { return item.headCommit == nil || item.headCommit == commit }
        return false
    }

    /// Whether it can be forgotten without having been brought back.
    ///
    /// One waiting for a push may have been merged or closed instead, and
    /// nothing says so to a list it is no longer in.
    func isOver(at now: Date) -> Bool {
        if let until { return until <= now }
        return now.timeIntervalSince(since) > 90 * 24 * 60 * 60
    }

    /// The ways to put one off.
    public enum Choice: Hashable, Sendable, CaseIterable {
        case tomorrow
        case nextWeek
        case nextPush

        public var label: String {
            switch self {
            case .tomorrow: "Until Tomorrow"
            case .nextWeek: "Until Next Week"
            case .nextPush: "Until the Next Push"
            }
        }

        /// Nil where it cannot be done: without knowing the last commit
        /// there is no telling when another arrives.
        public func putOff(
            _ item: PullRequestItem, at now: Date = .now, calendar: Calendar = .current
        ) -> PutOff? {
            switch self {
            case .tomorrow:
                let day = calendar.date(byAdding: .day, value: 1, to: now)
                return day.flatMap {
                    calendar.date(bySettingHour: Self.morning, minute: 0, second: 0, of: $0)
                }
                .map { PutOff(since: now, until: $0) }
            case .nextWeek:
                // Monday, whatever the region calls the first of the week:
                // it is the day the work starts again.
                return calendar.nextDate(
                    after: now,
                    matching: DateComponents(hour: Self.morning, minute: 0, weekday: 2),
                    matchingPolicy: .nextTime
                )
                .map { PutOff(since: now, until: $0) }
            case .nextPush:
                return item.headCommit.map { PutOff(since: now, commit: $0) }
            }
        }

        /// The hour one comes back at: with the working day, not at
        /// midnight, when nobody would see it return.
        private static let morning = 9
    }
}

extension [String: PutOff] {
    /// Without those that have come back or never will.
    func pruned(knowing items: [PullRequestItem], at now: Date = .now) -> [String: PutOff] {
        let known = [String: PullRequestItem](
            items.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first }
        )
        return filter { id, putOff in
            guard !putOff.isOver(at: now) else { return false }
            return known[id].map { putOff.hides($0, at: now) } ?? true
        }
    }
}
