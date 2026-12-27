import Foundation

/// A patch with the lines left out of the count that only moved sideways.
///
/// A line taken out and put back with other indentation becomes an
/// unchanged line. Everything keeps its number in the new file, so a
/// conversation or a remark still finds its line.
///
/// Only what stands before and after the code. Spaces inside a line may be
/// inside a string, where they are the change.
public enum QuietPatch {
    /// Blocks longer than this are left as they are: comparing them line by
    /// line costs their product.
    static let longestBlock = 1_500

    /// Whether the depth of a line means something in this kind of file.
    /// Hiding it there would hide a change of behaviour.
    public static func indentationMatters(in path: String) -> Bool {
        let name = path.split(separator: "/").last.map { $0.lowercased() } ?? ""
        if name.hasPrefix("makefile") || name == "gnumakefile" { return true }
        let kinds: Set<String> = [
            "py", "pyi", "pyx", "yml", "yaml", "mk", "haml", "slim", "pug", "jade", "coffee",
            "sass", "styl", "nim", "fs", "fsx", "hs", "elm", "md", "markdown", "rst", "feature", "tsv",
        ]
        guard let dot = name.lastIndex(of: ".") else { return false }
        return kinds.contains(String(name[name.index(after: dot)...]))
    }

    public static func quietened(_ patch: String) -> String {
        var result: [String] = []
        var removed: [String] = []
        var added: [String] = []
        var insideHunk = false

        func settle() {
            result += merged(removed, added)
            removed = []
            added = []
        }

        for line in patch.components(separatedBy: "\n") {
            if DiffPatchLine.isHunkHeader(line) {
                settle()
                insideHunk = true
                result.append(line)
            } else if DiffPatchLine.isChange(line, insideHunk: insideHunk) {
                if line.hasPrefix("-") {
                    // Git writes what went before what came. A removal
                    // after an addition starts another change.
                    if !added.isEmpty { settle() }
                    removed.append(line)
                } else {
                    added.append(line)
                }
            } else {
                settle()
                result.append(line)
            }
        }
        settle()
        return result.joined(separator: "\n")
    }

    /// The same file, with the counts that go with the quieter patch.
    public static func quietened(_ file: ChangedFile) -> ChangedFile {
        guard let patch = file.patch, !indentationMatters(in: file.path) else { return file }
        var quiet = quietened(patch)
        guard quiet != patch else { return file }
        quiet.makeContiguousUTF8()
        let counts = changedLines(in: quiet)
        return ChangedFile(
            path: file.path, additions: counts.added, deletions: counts.removed,
            change: file.change, patch: quiet, blob: file.blob, previousPath: file.previousPath
        )
    }

    static func changedLines(in patch: String) -> (added: Int, removed: Int) {
        var insideHunk = false
        var added = 0
        var removed = 0
        for line in patch.components(separatedBy: "\n") {
            if DiffPatchLine.isHunkHeader(line) {
                insideHunk = true
            } else if DiffPatchLine.isChange(line, insideHunk: insideHunk) {
                if line.hasPrefix("+") { added += 1 } else { removed += 1 }
            }
        }
        return (added, removed)
    }

    private static func merged(_ removed: [String], _ added: [String]) -> [String] {
        guard !removed.isEmpty, !added.isEmpty, removed.count <= longestBlock,
            added.count <= longestBlock
        else { return removed + added }

        let old = removed.map(code)
        let new = added.map(code)
        // What is left after the lines both sides share, in order, are the
        // real changes.
        let difference = new.difference(from: old)
        var gone: Set<Int> = []
        var came: Set<Int> = []
        for change in difference {
            switch change {
            case .remove(let offset, _, _): gone.insert(offset)
            case .insert(let offset, _, _): came.insert(offset)
            }
        }
        guard gone.count < old.count else { return removed + added }

        var result: [String] = []
        var one = 0
        var other = 0
        while one < removed.count || other < added.count {
            if one < removed.count, gone.contains(one) {
                result.append(removed[one])
                one += 1
            } else if other < added.count, came.contains(other) {
                result.append(added[other])
                other += 1
            } else {
                // As it stands now: the new file is the one being read.
                result.append(" " + added[other].dropFirst())
                one += 1
                other += 1
            }
        }
        return result
    }

    private static func code(_ line: String) -> String {
        line.dropFirst().trimmingCharacters(in: .whitespaces)
    }
}

/// The quieter files, worked out once each.
@MainActor
public final class QuietFiles {
    public static let shared = QuietFiles()
    private var known: [ChangedFile: ChangedFile] = [:]

    public func quietened(_ files: [ChangedFile]) -> [ChangedFile] {
        if known.count > 2_000 { known = [:] }
        return files.map { file in
            if let quiet = known[file] { return quiet }
            let quiet = QuietPatch.quietened(file)
            known[file] = quiet
            return quiet
        }
    }
}
