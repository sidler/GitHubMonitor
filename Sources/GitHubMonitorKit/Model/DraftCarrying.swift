import Foundation

/// The code a remark was written about, as it read at the time.
///
/// A line number is only true of one commit. What the line said is true of
/// every commit that still has it, so this is what a remark is found again
/// by after somebody pushes.
public struct RemarkedCode: Hashable, Sendable, Codable {
    /// The lines themselves, first to last.
    public let lines: [String]
    /// The lines just above, nearest last.
    public let before: [String]
    /// The lines just below, nearest first.
    public let after: [String]

    /// How much of the surroundings is kept. Enough to tell one closing
    /// brace from the next, and no more than a patch always shows: git
    /// prints three unchanged lines around a change.
    static let surroundings = 3

    public init(lines: [String], before: [String] = [], after: [String] = []) {
        self.lines = lines
        self.before = before
        self.after = after
    }

    /// Whether the lines are too ordinary to be recognised on their own.
    ///
    /// A closing brace is everywhere. Found once in a patch it may still be
    /// another one than the remark was about, so it needs a neighbour to
    /// vouch for it.
    var isCommonplace: Bool {
        lines.reduce(0) { $0 + $1.filter { $0.isLetter || $0.isNumber }.count } < 8
    }
}

/// Finding the lines of a remark in a patch, by number and by what they say.
public enum RemarkAnchoring {
    private struct Row {
        let number: Int
        let text: String
    }

    /// One side of a patch: the numbered lines, without their markers.
    private static func rows(of patch: String, side: ReviewThread.Side) -> [Row] {
        let numbers = DiffLineNumbers.read(patch)
        return patch.components(separatedBy: "\n").enumerated().compactMap { index, line in
            guard index < numbers.count,
                let number = side == .new ? numbers[index].new : numbers[index].old
            else { return nil }
            return Row(number: number, text: String(line.dropFirst()))
        }
    }

    /// What the lines say, for a remark being written on them. Nil where
    /// the patch does not carry every one of them.
    public static func code(
        at lines: ClosedRange<Int>, side: ReviewThread.Side, in patch: String
    ) -> RemarkedCode? {
        let rows = rows(of: patch, side: side)
        guard let start = rows.firstIndex(where: { $0.number == lines.lowerBound }),
            start + lines.count <= rows.count,
            rows[start + lines.count - 1].number == lines.upperBound
        else { return nil }
        return code(from: start, count: lines.count, in: rows)
    }

    private static func code(from start: Int, count: Int, in rows: [Row]) -> RemarkedCode {
        let end = start + count
        // Only neighbours in the file, not in the patch: the row before the
        // first line of a hunk is from somewhere else entirely.
        var before: [String] = []
        for step in 1...RemarkedCode.surroundings {
            guard start - step >= 0, rows[start - step].number == rows[start].number - step
            else { break }
            before.insert(rows[start - step].text, at: 0)
        }
        var after: [String] = []
        for step in 0..<RemarkedCode.surroundings {
            guard end + step < rows.count, rows[end + step].number == rows[end - 1].number + step + 1
            else { break }
            after.append(rows[end + step].text)
        }
        return RemarkedCode(
            lines: rows[start..<end].map(\.text), before: before, after: after
        )
    }

    /// Where the same lines stand in a newer patch, or nil where that
    /// cannot be said for certain.
    ///
    /// Certain, because the answer goes out under somebody's name: a remark
    /// put on the wrong one of two equal lines is worse than one that asks
    /// to be looked at.
    public static func place(
        of code: RemarkedCode, last: Int, side: ReviewThread.Side, in patch: String
    ) -> (lines: ClosedRange<Int>, code: RemarkedCode)? {
        guard !code.lines.isEmpty else { return nil }
        let rows = rows(of: patch, side: side)
        let count = code.lines.count
        guard rows.count >= count else { return nil }

        var found: [(last: Int, score: Int, code: RemarkedCode)] = []
        for start in 0...(rows.count - count) {
            let end = start + count
            guard rows[end - 1].number - rows[start].number == count - 1,
                rows[start..<end].map(\.text) == code.lines
            else { continue }
            let here = self.code(from: start, count: count, in: rows)
            found.append((rows[end - 1].number, agreement(here, code), here))
        }

        let best = found.map(\.score).max() ?? 0
        let leaders = found.filter { $0.score == best }
        // Two that fit equally well are told apart by nothing but the old
        // number, which is good enough only where the line did not move.
        guard let chosen = leaders.count == 1
            ? leaders.first : leaders.first(where: { $0.last == last })
        else { return nil }
        if code.isCommonplace, best == 0 { return nil }
        return ((chosen.last - count + 1)...chosen.last, chosen.code)
    }

    /// How many neighbours in a row still stand where they stood.
    private static func agreement(_ here: RemarkedCode, _ there: RemarkedCode) -> Int {
        zip(here.before.reversed(), there.before.reversed()).prefix { $0 == $1 }.count
            + zip(here.after, there.after).prefix { $0 == $1 }.count
    }
}

extension ReviewDraft {
    /// The same review against a newer diff.
    ///
    /// Every remark whose lines are still there moves with them. The rest
    /// are set adrift rather than dropped or guessed at: their words stay,
    /// and somebody decides what becomes of them. A reply names its
    /// conversation and no line, so a push does not touch it.
    public func carried(to commit: String, files: [ChangedFile]) -> ReviewDraft {
        var draft = self
        draft.commit = commit
        draft.comments = comments.map { comment in
            guard !comment.isReply else { return comment }
            let file = files.first { $0.path == comment.path }
                ?? files.first { $0.previousPath == comment.path }
            guard let file, let patch = file.patch, let code = comment.code,
                let place = RemarkAnchoring.place(
                    of: code, last: comment.line, side: comment.side, in: patch
                )
            else { return comment.settingAdrift() }
            return comment.moved(to: place.lines, in: file.path, code: place.code)
        }
        return draft
    }

    /// The same review with the code filled in where it was never noted,
    /// for remarks written before the app kept it.
    public func rememberingCode(from files: [ChangedFile]) -> ReviewDraft {
        var draft = self
        draft.comments = comments.map { comment in
            guard !comment.isReply, !comment.isAdrift, comment.code == nil,
                let patch = files.first(where: { $0.path == comment.path })?.patch,
                let code = RemarkAnchoring.code(at: comment.lines, side: comment.side, in: patch)
            else { return comment }
            return comment.moved(to: comment.lines, in: comment.path, code: code)
        }
        return draft
    }

    /// The remarks that lost their lines to a push.
    public var adrift: [DraftComment] { comments.filter(\.isAdrift) }

    /// Turns a remark without a line into a comment for the conversation,
    /// saying where it was written.
    public mutating func makeNote(of id: UUID) {
        guard let index = comments.firstIndex(where: { $0.id == id }) else { return }
        let comment = comments.remove(at: index)
        let place = comment.startLine.map { "lines \($0)\u{2013}\(comment.line)" }
            ?? "line \(comment.line)"
        notes.append(
            DraftNote(
                body: "On `\(comment.path)`, \(place) before the last push:\n\n\(comment.body)",
                suggested: comment.isSuggested
            )
        )
    }
}
