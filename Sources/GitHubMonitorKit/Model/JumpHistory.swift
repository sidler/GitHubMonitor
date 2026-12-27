import Foundation

/// Somewhere a reader of a diff has been.
public struct DiffLanding: Hashable, Sendable {
    public let path: String
    /// The line they were at, where one is known. Nil is the top of the file.
    public let line: DiffSpot?
    /// Whether it was the whole file rather than its place in the diff.
    public let isWholeFile: Bool

    public init(path: String, line: DiffSpot? = nil, isWholeFile: Bool = false) {
        self.path = path
        self.line = line
        self.isWholeFile = isWholeFile
    }
}

/// Back and forward through a review, the way a browser has it.
///
/// Only jumps are kept. Scrolling is not a jump, and a history holding
/// every file that passed by would take as many presses to leave as it
/// took to read.
public struct JumpHistory: Equatable, Sendable {
    static let limit = 100

    public private(set) var past: [DiffLanding] = []
    public private(set) var future: [DiffLanding] = []

    public init() {}

    /// Notes the place a jump starts from. A new jump forgets the ones
    /// that had been taken back.
    public mutating func leave(_ place: DiffLanding) {
        future = []
        guard past.last != place else { return }
        past.append(place)
        if past.count > Self.limit { past.removeFirst() }
    }

    public mutating func back(from here: DiffLanding) -> DiffLanding? {
        Self.step(from: here, off: &past, onto: &future)
    }

    public mutating func forward(from here: DiffLanding) -> DiffLanding? {
        Self.step(from: here, off: &future, onto: &past)
    }

    private static func step(
        from here: DiffLanding, off: inout [DiffLanding], onto: inout [DiffLanding]
    ) -> DiffLanding? {
        // Where one already stands is no step.
        while off.last == here { off.removeLast() }
        guard let place = off.popLast() else { return nil }
        if onto.last != here { onto.append(here) }
        return place
    }
}
