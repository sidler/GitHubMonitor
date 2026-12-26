import Foundation

/// One kind of reaction on a comment, and how many left it.
public struct Reaction: Hashable, Sendable {
    /// The eight GitHub has, in its own order.
    public enum Kind: String, CaseIterable, Hashable, Sendable {
        case thumbsUp = "THUMBS_UP"
        case thumbsDown = "THUMBS_DOWN"
        case laugh = "LAUGH"
        case hooray = "HOORAY"
        case confused = "CONFUSED"
        case heart = "HEART"
        case rocket = "ROCKET"
        case eyes = "EYES"

        public var emoji: String {
            switch self {
            case .thumbsUp: "\u{1F44D}"
            case .thumbsDown: "\u{1F44E}"
            case .laugh: "\u{1F604}"
            case .hooray: "\u{1F389}"
            case .confused: "\u{1F615}"
            case .heart: "\u{2764}\u{FE0F}"
            case .rocket: "\u{1F680}"
            case .eyes: "\u{1F440}"
            }
        }

        public var label: String {
            switch self {
            case .thumbsUp: "Thumbs up"
            case .thumbsDown: "Thumbs down"
            case .laugh: "Laugh"
            case .hooray: "Hooray"
            case .confused: "Confused"
            case .heart: "Heart"
            case .rocket: "Rocket"
            case .eyes: "Eyes"
            }
        }
    }

    public let kind: Kind
    public let count: Int
    public let isMine: Bool

    public init(kind: Kind, count: Int, isMine: Bool) {
        self.kind = kind
        self.count = count
        self.isMine = isMine
    }

    /// The reactions once this person has added one or taken it back.
    public static func after(_ reactions: [Reaction], setting kind: Kind, to wanted: Bool) -> [Reaction] {
        let before = reactions.first { $0.kind == kind }
        guard (before?.isMine ?? false) != wanted else { return reactions }
        let count = (before?.count ?? 0) + (wanted ? 1 : -1)
        let rest = reactions.filter { $0.kind != kind }
            + (count > 0 ? [Reaction(kind: kind, count: count, isMine: wanted)] : [])
        return Kind.allCases.compactMap { kind in rest.first { $0.kind == kind } }
    }
}
