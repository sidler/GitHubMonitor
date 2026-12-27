import Foundation

/// Files a tool wrote, which nobody reads line by line.
public enum GeneratedFiles {
    private static let names: Set<String> = [
        "package-lock.json", "npm-shrinkwrap.json", "yarn.lock", "pnpm-lock.yaml", "bun.lock",
        "composer.lock", "gemfile.lock", "cargo.lock", "poetry.lock", "uv.lock", "pdm.lock",
        "pipfile.lock", "podfile.lock", "package.resolved", "go.sum", "flake.lock", "pubspec.lock",
        "mix.lock", "deno.lock", "packages.lock.json", "gradle.lockfile",
    ]
    private static let endings = [
        ".min.js", ".min.css", ".js.map", ".css.map", ".pb.go", ".pb.swift", ".g.dart", ".designer.cs",
    ]

    /// By the name alone, for the moment before GitHub has been asked.
    public static func looksGenerated(_ path: String) -> Bool {
        let whole = path.lowercased()
        let name = whole.split(separator: "/").last.map(String.init) ?? whole
        return names.contains(name) || endings.contains(where: name.hasSuffix)
            || whole.hasPrefix("node_modules/") || whole.contains("/node_modules/")
    }

    /// `known` is GitHub's own word, which goes by `.gitattributes` too and
    /// wins either way.
    public static func isGenerated(_ path: String, known: [String: Bool]) -> Bool {
        known[path] ?? looksGenerated(path)
    }
}

/// How far a review has got, in lines rather than files.
///
/// Three files of seven says nothing where the fourth is the change and
/// the others are its imports.
public struct ReadProgress: Equatable, Sendable {
    public let filesRead: Int
    public let files: Int
    public let linesRead: Int
    public let lines: Int
    /// Files left out of all four numbers.
    public let generated: Int

    public init(
        of files: [ChangedFile], isGenerated: (String) -> Bool, isRead: (String) -> Bool
    ) {
        let written = files.filter { !$0.isConversation && !isGenerated($0.path) }
        let read = written.filter { isRead($0.path) }
        self.files = written.count
        filesRead = read.count
        lines = written.reduce(0) { $0 + $1.changedLines }
        linesRead = read.reduce(0) { $0 + $1.changedLines }
        generated = files.count { !$0.isConversation } - written.count
    }

    public var isComplete: Bool { files > 0 && filesRead == files }

    /// In whole per cent. Never a hundred before the last file.
    public var percent: Int {
        guard !isComplete else { return 100 }
        guard lines > 0 else { return 0 }
        return min(99, linesRead * 100 / lines)
    }
}
