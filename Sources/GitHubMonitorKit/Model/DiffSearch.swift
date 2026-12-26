import Foundation

/// One match of the search over a diff.
public struct DiffHit: Hashable, Sendable {
    public enum Place: Hashable, Sendable {
        /// A line of the patch, by the number it has in the file its side
        /// names -- the same pair a remark is anchored by, which both
        /// layouts can answer for a row.
        case line(DiffSpot)
        /// A comment of a conversation, or an unsent remark, by its id.
        case comment(String)
    }

    public let path: String
    public let place: Place
    /// Where in the line's code (without the diff's marker) or in the
    /// comment's source the match is, in characters.
    public let range: ChangedRange
    /// The line to scroll to: the match's own, or the one the comment
    /// hangs under. Nil for a comment the patch cannot place, which is
    /// gathered at the top of its file.
    public let anchor: DiffSpot?
}

/// What one file offers the search.
public struct DiffSearchFile: Sendable {
    public let path: String
    public let patch: String?
    public let threads: [ReviewThread]
    public let drafts: [DraftComment]

    public init(path: String, patch: String?, threads: [ReviewThread], drafts: [DraftComment]) {
        self.path = path
        self.patch = patch
        self.threads = threads
        self.drafts = drafts
    }
}

/// Text search across every file of a diff.
///
/// The same rule as the filter boxes -- anywhere, in any case -- so the
/// app has one idea of what a match is.
public enum DiffSearch {
    /// Whether `typed` is anywhere in `text`, by the same rule.
    static func contains(_ typed: String, in text: String) -> Bool {
        guard let wanted = TextFilter.query(typed) else { return false }
        return text.range(of: wanted, options: .caseInsensitive, locale: .current) != nil
    }

    /// The matches in lines git found, one per occurrence, as a line of
    /// the new file -- which is what a file of the commit is.
    ///
    /// A line git found and this does not -- git folds case its own way --
    /// is left out rather than counted with no mark to step to.
    public static func hits(of typed: String, in matches: [RepositoryClones.Match]) -> [DiffHit] {
        matches.flatMap { match in
            let spot = DiffSpot(side: .new, number: match.line)
            return ranges(of: typed, in: match.text).map {
                DiffHit(path: match.path, place: .line(spot), range: $0, anchor: spot)
            }
        }
    }

    /// Every match of `typed` in `text`, in characters, without overlaps.
    public static func ranges(of typed: String, in text: String) -> [ChangedRange] {
        guard let wanted = TextFilter.query(typed) else { return [] }
        var found: [ChangedRange] = []
        var from = text.startIndex
        var offset = 0
        while let hit = text.range(
            of: wanted, options: .caseInsensitive, range: from..<text.endIndex, locale: .current
        ) {
            offset += text.distance(from: from, to: hit.lowerBound)
            let length = text.distance(from: hit.lowerBound, to: hit.upperBound)
            found.append(ChangedRange(location: offset, length: length))
            offset += length
            from = hit.upperBound
            guard from < text.endIndex else { break }
        }
        return found
    }

    /// Every match in the files, in the order they are read: file by
    /// file, and inside a file line by line, each conversation after the
    /// line it hangs on and the ones the patch cannot place first.
    @MainActor
    public static func hits(of typed: String, in files: [DiffSearchFile]) -> [DiffHit] {
        guard TextFilter.query(typed) != nil else { return [] }
        return files.flatMap { hits(of: typed, in: $0) }
    }

    @MainActor
    private static func hits(of typed: String, in file: DiffSearchFile) -> [DiffHit] {
        // Sorted on (patch line, what kind, order found): Swift's sort is
        // not stable, so the order found is spelt out.
        var keyed: [(line: Int, kind: Int, order: Int, hit: DiffHit)] = []
        func add(_ hit: DiffHit, line: Int, kind: Int) {
            keyed.append((line, kind, keyed.count, hit))
        }

        // From the cache the rows themselves read, so typing does not count
        // every patch out again.
        let numbers = file.patch.map { DiffCache.shared.numbers(of: $0) } ?? []
        // Asked of the whole patch once before line by line: most files
        // of a large review do not hold the word at all, and for those
        // one scan is all the search costs.
        if let patch = file.patch, contains(typed, in: patch) {
            for (index, text) in patch.components(separatedBy: "\n").enumerated() {
                // Hunk headers and git's notes are in neither file.
                guard index < numbers.count, let place = line(numbers[index]) else { continue }
                for range in ranges(of: typed, in: DiffWords.split(text).body) {
                    add(DiffHit(path: file.path, place: .line(place), range: range, anchor: place),
                        line: index, kind: 0)
                }
            }
        }

        // Where each conversation is drawn: under a line, or at the top.
        let under = places(of: file, numbers: numbers)
        func anchor(_ index: Int?) -> DiffSpot? {
            index.flatMap { $0 < numbers.count ? line(numbers[$0]) : nil }
        }

        for thread in file.threads where thread.path == file.path {
            let index = under[thread.id]
            let comments = thread.comments.map { ($0.id, $0.body) }
                + file.drafts.filter { $0.replyTo == thread.id }
                    .sorted { $0.writtenAt < $1.writtenAt }
                    .map { ($0.id.uuidString, $0.body) }
            for (id, body) in comments {
                for range in ranges(of: typed, in: body) {
                    add(DiffHit(path: file.path, place: .comment(id), range: range, anchor: anchor(index)),
                        line: index ?? -1, kind: 1)
                }
            }
        }

        // A remark of your own is drawn under the line it names, and
        // nowhere when the patch does not carry that line.
        for remark in file.drafts where !remark.isReply {
            guard let index = numbers.firstIndex(where: {
                remark.side == .new ? $0.new == remark.line : $0.old == remark.line
            }) else { continue }
            for range in ranges(of: typed, in: remark.body) {
                add(DiffHit(path: file.path, place: .comment(remark.id.uuidString),
                            range: range, anchor: anchor(index)),
                    line: index, kind: 2)
            }
        }

        return keyed
            .sorted { ($0.line, $0.kind, $0.order) < ($1.line, $1.kind, $1.order) }
            .map(\.hit)
    }

    /// Which line of the patch each conversation is drawn under. The ones
    /// it cannot place are left out.
    @MainActor
    private static func places(
        of file: DiffSearchFile, numbers: [DiffLineNumber]
    ) -> [String: Int] {
        guard let patch = file.patch else { return [:] }
        var under: [String: Int] = [:]
        let placed = ReviewThreadPlacement.placed(file.threads, in: file.path, patch: patch)
        for (index, here) in ReviewThreadAnchors.unified(numbers: numbers, threads: placed) {
            for thread in here { under[thread.id] = index }
        }
        return under
    }

    /// Every conversation on the files, in the order they are read.
    @MainActor
    public static func conversations(in files: [DiffSearchFile]) -> [ConversationStop] {
        files.flatMap { file -> [ConversationStop] in
            let threads = file.threads.filter { $0.path == file.path }
            guard !threads.isEmpty else { return [] }
            let numbers = file.patch.map { DiffCache.shared.numbers(of: $0) } ?? []
            let under = places(of: file, numbers: numbers)
            return threads.enumerated()
                .map { (line: under[$1.id] ?? -1, order: $0, thread: $1) }
                .sorted { ($0.line, $0.order) < ($1.line, $1.order) }
                .map { line, _, thread in
                    ConversationStop(
                        threadID: thread.id, isOpen: !thread.isResolved,
                        hit: DiffHit(
                            path: file.path,
                            place: .comment(thread.comments.first?.id ?? thread.id),
                            range: ChangedRange(location: 0, length: 0),
                            anchor: numbers.indices.contains(line) ? Self.line(numbers[line]) : nil
                        )
                    )
                }
        }
    }

    /// The pair a remark on this line would name: the new file wherever
    /// there is one. Nil for a line in neither file.
    public static func line(_ number: DiffLineNumber) -> DiffSpot? {
        if let new = number.new { return DiffSpot(side: .new, number: new) }
        if let old = number.old { return DiffSpot(side: .old, number: old) }
        return nil
    }

    /// The id a row of the diff carries, so a match can be scrolled to.
    public static func target(_ path: String, _ line: DiffSpot) -> String {
        "\(path)\u{1}\(line.side.rawValue)\u{1}\(line.number)"
    }

    /// Which line names a row of two columns: the right-hand one wherever
    /// it has one, the same rule a remark follows.
    public static func line(left: DiffCell?, right: DiffCell?) -> DiffSpot? {
        if let number = right?.number { return DiffSpot(side: .new, number: number) }
        if let number = left?.number { return DiffSpot(side: .old, number: number) }
        return nil
    }

    /// The line naming the row of two columns that shows `line`. A
    /// removal sits beside the addition answering it, and that row is
    /// named after the addition.
    public static func row(showing line: DiffSpot, in rows: [DiffSideRow]) -> DiffSpot? {
        for row in rows {
            guard case .pair(let left, let right) = row else { continue }
            let cell = line.side == .new ? right : left
            if cell?.number == line.number { return self.line(left: left, right: right) }
        }
        return nil
    }
}

/// A line of one side of a diff, by its number in that side's file.
public struct DiffSpot: Hashable, Sendable {
    public let side: ReviewThread.Side
    public let number: Int

    public init(side: ReviewThread.Side, number: Int) {
        self.side = side
        self.number = number
    }
}
