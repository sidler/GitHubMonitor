import Foundation

/// The editor a line of a diff is opened in.
public enum ExternalEditor: String, CaseIterable, Sendable {
    case system
    case xcode
    case visualStudioCode
    case cursor
    case zed
    case phpStorm
    case intelliJ

    public var label: String {
        switch self {
        case .system: "Default text editor"
        case .xcode: "Xcode"
        case .visualStudioCode: "Visual Studio Code"
        case .cursor: "Cursor"
        case .zed: "Zed"
        case .phpStorm: "PhpStorm"
        case .intelliJ: "IntelliJ IDEA"
        }
    }

    /// The address that opens a file at a line. Nil for the two that are
    /// not reached by one: Xcode has a command, and the default app knows
    /// nothing of lines.
    public func address(of file: URL, line: Int) -> URL? {
        // Only what a path may hold: `&` or `#` in a file's name would end
        // the path and start something else.
        var allowed = CharacterSet.alphanumerics
        allowed.insert(charactersIn: "/-._~")
        guard let path = file.path.addingPercentEncoding(withAllowedCharacters: allowed) else { return nil }
        switch self {
        case .system, .xcode: return nil
        case .visualStudioCode: return URL(string: "vscode://file\(path):\(line)")
        case .cursor: return URL(string: "cursor://file\(path):\(line)")
        case .zed: return URL(string: "zed://file\(path):\(line)")
        case .phpStorm: return URL(string: "phpstorm://open?file=\(path)&line=\(line)")
        case .intelliJ: return URL(string: "idea://open?file=\(path)&line=\(line)")
        }
    }
}

/// Finding somebody's own checkout of a repository.
public enum LocalCheckouts {
    public enum Failure: LocalizedError, Equatable {
        case noFolder
        case notFound(repository: String, root: String)
        case noFile(String)

        public var errorDescription: String? {
            switch self {
            case .noFolder:
                "Say where your checkouts are first: Settings \u{2192} General \u{2192} Editor."
            case .notFound(let repository, let root):
                "There is no checkout of \(repository) in \(root)."
            case .noFile(let path):
                "\(path) is not in your checkout. It may be on another branch."
            }
        }
    }

    /// How deep below the folder a checkout may be: `~/code/owner/name`.
    static let depth = 2

    /// The file of a repository in the checkouts under `root`.
    public static func file(_ path: String, of repository: String, under root: String) throws -> URL {
        let typed = root.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !typed.isEmpty else { throw Failure.noFolder }
        let folder = URL(fileURLWithPath: NSString(string: typed).expandingTildeInPath)
        guard let checkout = find(repository, under: folder) else {
            throw Failure.notFound(repository: repository, root: typed)
        }
        let file = checkout.appendingPathComponent(path).standardizedFileURL
        // The path comes from the pull request. It opens a file in the
        // checkout or none.
        guard file.path.hasPrefix(checkout.standardizedFileURL.path + "/"),
            FileManager.default.fileExists(atPath: file.path)
        else { throw Failure.noFile(path) }
        return file
    }

    static func find(_ repository: String, under root: URL) -> URL? {
        var level = [root]
        for step in 0...depth {
            if let found = level.first(where: { isCheckout($0, of: repository) }) { return found }
            guard step < depth else { break }
            level = level.flatMap(folders)
        }
        return nil
    }

    private static func folders(in folder: URL) -> [URL] {
        let inside = try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles]
        )
        return (inside ?? []).filter {
            (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
        }.sorted { $0.path < $1.path }
    }

    private static func isCheckout(_ folder: URL, of repository: String) -> Bool {
        let config = folder.appendingPathComponent(".git/config")
        guard let text = try? String(contentsOf: config, encoding: .utf8) else { return false }
        return names(repository, config: text)
    }

    /// Whether a git configuration has this repository among its remotes,
    /// however its address is written.
    static func names(_ repository: String, config: String) -> Bool {
        config.components(separatedBy: .newlines).contains { line in
            let parts = line.split(separator: "=", maxSplits: 1).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            guard parts.count == 2, parts[0].lowercased() == "url" else { return false }
            var address = parts[1].lowercased()
            if address.hasSuffix("/") { address.removeLast() }
            if address.hasSuffix(".git") { address.removeLast(4) }
            let wanted = repository.lowercased()
            return address.hasSuffix("/" + wanted) || address.hasSuffix(":" + wanted)
        }
    }
}
