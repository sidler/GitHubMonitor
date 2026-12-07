import Foundation

/// A change written as the code it would be, rather than described.
///
/// GitHub turns a fenced block marked `suggestion` into a button the
/// author presses to take the change as a commit. It is the shortest
/// path from "this should say X" to it saying X, and the thing that
/// makes it worth offering from here is that the lines being remarked on
/// are already on screen: a suggestion starts as the code that is there,
/// edited.
public enum Suggestion {
    public static let fence = "suggestion"

    /// A suggestion block holding these lines.
    ///
    /// The fence grows where it has to. Three backticks end a block at
    /// the first line of code that opens with three of its own, which in
    /// a diff of markdown or of a file full of doc comments is not rare
    /// -- and the failure is silent: GitHub shows half a suggestion and
    /// the rest as prose.
    public static func block(from lines: [String]) -> String {
        let ticks = String(repeating: "`", count: max(3, longestRun(in: lines) + 1))
        return ([ticks + fence] + lines + [ticks]).joined(separator: "\n")
    }

    /// The longest run of backticks that begins a line, which is the only
    /// place a fence can be closed from.
    static func longestRun(in lines: [String]) -> Int {
        lines.reduce(0) { longest, line in
            let run = line.drop { $0 == " " || $0 == "\t" }.prefix { $0 == "`" }.count
            return max(longest, run)
        }
    }

    /// Whether this body already carries one, so the button can say
    /// "another" rather than quietly writing a second.
    public static func isIn(_ body: String) -> Bool {
        body.components(separatedBy: "\n").contains {
            $0.trimmingCharacters(in: .whitespaces).hasPrefix("```")
                && $0.contains(fence)
        }
    }

    /// Where a suggestion can be made at all.
    ///
    /// The right-hand side only: a suggestion replaces lines in the file
    /// as it will be, and the left-hand side is the file as it was.
    /// GitHub refuses the rest, and it refuses them when the review is
    /// sent rather than when the block is written.
    public static func isPossible(on side: ReviewThread.Side) -> Bool { side == .new }
}
