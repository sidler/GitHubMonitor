import Foundation

/// Who looks after which files, by a repository's CODEOWNERS.
public struct CodeOwners: Equatable, Sendable {
    struct Rule: Equatable, Sendable {
        let pattern: String
        let owners: [String]
    }

    let rules: [Rule]

    /// Where GitHub looks, in its order. The first one there is counts.
    public static let places = [".github/CODEOWNERS", "CODEOWNERS", "docs/CODEOWNERS"]

    public init(_ text: String) {
        rules = text.components(separatedBy: .newlines).compactMap { line in
            let words = line.prefix { $0 != "#" }.split(whereSeparator: \.isWhitespace).map(String.init)
            guard let pattern = words.first else { return nil }
            // A pattern without owners takes the files away from everybody.
            return Rule(pattern: pattern, owners: Array(words.dropFirst()))
        }
    }

    /// The owners of a file: those of the last rule that fits.
    public func owners(of path: String) -> [String] {
        rules.last { Self.fits($0.pattern, path) }?.owners ?? []
    }

    /// Which of `names` own the file, with or without their `@`.
    public func owners(of path: String, among names: Set<String>) -> [String] {
        owners(of: path).filter {
            names.contains($0.trimmingCharacters(in: CharacterSet(charactersIn: "@")).lowercased())
        }
    }

    /// Whether a team owns any of the files. Whether it is one of somebody's
    /// own then takes GitHub's word on their teams.
    public func namesTeam(among paths: [String]) -> Bool {
        paths.contains { owners(of: $0).contains { $0.hasPrefix("@") && $0.contains("/") } }
    }

    static func fits(_ pattern: String, _ path: String) -> Bool {
        var pattern = Substring(pattern)
        let isFolder = pattern.hasSuffix("/")
        if isFolder { pattern = pattern.dropLast() }
        // A slash anywhere but at the end ties it to the root.
        let isAnchored = pattern.contains("/")
        if pattern.hasPrefix("/") { pattern = pattern.dropFirst() }
        guard !pattern.isEmpty else { return isFolder }

        let wanted = pattern.split(separator: "/", omittingEmptySubsequences: true).map(String.init)
        let parts = path.split(separator: "/").map(String.init)
        // A name with a wildcard in it means files. `docs/*` is what is in
        // docs, and not what is in the folders in there.
        let reachesInside = isFolder || !(wanted.last?.contains("*") ?? false) || wanted.last == "**"
        for start in isAnchored ? [0] : Array(parts.indices) {
            for taken in lengths(wanted[...], parts[start...]) {
                let end = start + taken
                if end == parts.count, !isFolder || wanted.last == "**" { return true }
                if end < parts.count, reachesInside { return true }
            }
        }
        return false
    }

    /// How many path parts the pattern can cover, from the front.
    private static func lengths(_ wanted: ArraySlice<String>, _ parts: ArraySlice<String>) -> [Int] {
        guard let first = wanted.first else { return [0] }
        if first == "**" {
            return (0...parts.count).flatMap { skipped in
                lengths(wanted.dropFirst(), parts.dropFirst(skipped)).map { $0 + skipped }
            }
        }
        guard let part = parts.first, fits(Array(first)[...], Array(part)[...]) else { return [] }
        return lengths(wanted.dropFirst(), parts.dropFirst()).map { $0 + 1 }
    }

    private static func fits(_ pattern: ArraySlice<Character>, _ name: ArraySlice<Character>) -> Bool {
        guard let first = pattern.first else { return name.isEmpty }
        if first == "*" {
            return fits(pattern.dropFirst(), name) || (!name.isEmpty && fits(pattern, name.dropFirst()))
        }
        guard let letter = name.first, first == "?" || first == letter else { return false }
        return fits(pattern.dropFirst(), name.dropFirst())
    }
}
