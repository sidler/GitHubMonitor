import Foundation

/// Lines of a diff that were taken out in one place and put in at another.
public struct MovedLines: Equatable, Sendable {
    /// The other end of a move.
    public struct End: Hashable, Sendable {
        public let path: String
        public let line: DiffSpot
        /// Whether this is the first line of its block, which is the one
        /// that says where the block went.
        public let opens: Bool
    }

    /// By file, then by the line in it.
    public let ends: [String: [DiffSpot: End]]

    public static let none = MovedLines(ends: [:])

    public init(ends: [String: [DiffSpot: End]]) { self.ends = ends }

    public func end(of line: DiffSpot?, in path: String) -> End? {
        line.flatMap { ends[path]?[$0] }
    }
}

/// Finds them.
public enum MovedCode {
    /// Fewer lines than this are a coincidence: every language closes three
    /// brackets in a row somewhere.
    static let fewestLines = 3
    /// And this much has to be in them besides brackets.
    static let fewestLetters = 40
    /// Past this the diff is a rewrite and nobody reads it for its moves.
    static let mostLines = 40_000

    private struct Line {
        let path: String
        let spot: DiffSpot
        let text: String
        /// Which run of neighbouring lines of one kind this belongs to.
        let run: Int
    }

    public static func find(in files: [ChangedFile]) -> MovedLines {
        var removed: [Line] = []
        var added: [Line] = []
        var run = 0
        for file in files {
            guard let patch = file.patch else { continue }
            let numbers = DiffLineNumbers.read(patch)
            var kind = 0
            run += 1
            for (index, line) in patch.components(separatedBy: "\n").enumerated() {
                let number = numbers[index]
                let now = number.new == nil ? (number.old == nil ? 0 : 1) : (number.old == nil ? 2 : 0)
                if now != kind { run += 1 }
                kind = now
                guard now != 0 else { continue }
                let text = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if now == 1, let old = number.old {
                    removed.append(Line(
                        path: file.path, spot: DiffSpot(side: .old, number: old), text: text, run: run
                    ))
                } else if let new = number.new {
                    added.append(Line(
                        path: file.path, spot: DiffSpot(side: .new, number: new), text: text, run: run
                    ))
                }
            }
            guard removed.count + added.count <= mostLines else { return .none }
        }

        var places: [String: [Int]] = [:]
        for (index, line) in removed.enumerated() where !line.text.isEmpty {
            places[line.text, default: []].append(index)
        }

        var ends: [String: [DiffSpot: MovedLines.End]] = [:]
        var taken: Set<Int> = []
        var at = 0
        while at < added.count {
            var best: (start: Int, length: Int) = (0, 0)
            // A line found in hundreds of places is a bracket, and trying
            // each of them is what would make this slow.
            let candidates = places[added[at].text] ?? []
            if candidates.count <= 200 {
                for start in candidates where !taken.contains(start) {
                    let length = shared(added, at, removed, start, taken: taken)
                    if length > best.length { best = (start, length) }
                }
            }
            guard best.length >= fewestLines,
                added[at..<(at + best.length)].reduce(0, {
                    $0 + $1.text.count { $0.isLetter || $0.isNumber }
                }) >= fewestLetters
            else {
                at += 1
                continue
            }
            for step in 0..<best.length {
                let new = added[at + step]
                let old = removed[best.start + step]
                taken.insert(best.start + step)
                ends[new.path, default: [:]][new.spot] = .init(
                    path: old.path, line: old.spot, opens: step == 0
                )
                ends[old.path, default: [:]][old.spot] = .init(
                    path: new.path, line: new.spot, opens: step == 0
                )
            }
            at += best.length
        }
        return MovedLines(ends: ends)
    }

    /// How many lines agree from here on, within one run on both sides.
    private static func shared(
        _ added: [Line], _ at: Int, _ removed: [Line], _ start: Int, taken: Set<Int>
    ) -> Int {
        var length = 0
        while at + length < added.count, start + length < removed.count,
            !taken.contains(start + length),
            added[at + length].run == added[at].run,
            removed[start + length].run == removed[start].run,
            added[at + length].text == removed[start + length].text
        { length += 1 }
        return length
    }
}
