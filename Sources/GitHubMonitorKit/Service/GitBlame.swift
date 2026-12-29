import Foundation

/// The commit a line of a file goes back to.
public struct LineOrigin: Hashable, Sendable {
    public struct PullRequest: Hashable, Sendable {
        public let number: Int
        public let title: String
        public let url: URL
    }

    public let lines: ClosedRange<Int>
    public let commit: String
    public let headline: String
    public let author: String
    public let avatarURL: URL?
    public let date: Date
    public let url: URL?
    public let pullRequest: PullRequest?

    public var abbreviated: String { String(commit.prefix(7)) }
}

/// A file as it stood at a commit.
public struct FileAtCommit: Hashable, Sendable {
    public let commit: String
    public let path: String

    public init(commit: String, path: String) {
        self.commit = commit
        self.path = path
    }
}

public enum LineOriginsState: Equatable, Sendable {
    /// With what git is busy with, where that takes a while.
    case loading(RepositoryClones.Stage? = nil)
    /// In the order of their lines.
    case loaded([LineOrigin])
    case failed(String)

    public func origin(of line: Int) -> LineOrigin? {
        guard case .loaded(let origins) = self else { return nil }
        // By halves: the column beside a diff asks for every line drawn.
        var low = 0, high = origins.count
        while low < high {
            let middle = (low + high) / 2
            if origins[middle].lines.upperBound < line { low = middle + 1 } else { high = middle }
        }
        return low < origins.count && origins[low].lines.contains(line) ? origins[low] : nil
    }
}

/// Reads what `git blame --incremental` says.
enum GitBlame {
    private struct Commit {
        var author = "", mail = "", headline = "", date = Date.distantPast
    }

    static func origins(from output: Data, repository: String) -> [LineOrigin] {
        var commits: [String: Commit] = [:]
        var ranges: [(commit: String, lines: ClosedRange<Int>)] = []
        // By bytes: to a String, "\r\n" is one character and no line end.
        for line in output.split(separator: UInt8(ascii: "\n")).map({ String(decoding: $0, as: UTF8.self) }) {
            // "<commit> <line there> <line here> <how many>", and then, the
            // first time a commit is named, "<key> <value>" lines about it.
            let parts = line.split(separator: " ")
            if parts.count == 4, parts[0].count >= 40, let start = Int(parts[2]), let count = Int(parts[3]), count > 0 {
                ranges.append((String(parts[0]), start...(start + count - 1)))
                continue
            }
            guard let commit = ranges.last?.commit, let space = line.firstIndex(of: " ") else { continue }
            let value = String(line[line.index(after: space)...])
            switch line[..<space] {
            case "author": commits[commit, default: Commit()].author = value
            case "author-mail": commits[commit, default: Commit()].mail = value
            case "summary": commits[commit, default: Commit()].headline = value
            case "committer-time":
                commits[commit, default: Commit()].date = Date(timeIntervalSince1970: Double(value) ?? 0)
            default: break
            }
        }
        return ranges.map { range in
            let commit = commits[range.commit] ?? Commit()
            let account = account(of: commit.mail)
            return LineOrigin(
                lines: range.lines,
                commit: range.commit,
                headline: commit.headline,
                author: account?.login ?? commit.author,
                avatarURL: account?.avatar,
                date: commit.date,
                url: URL(string: "https://github.com/\(repository)/commit/\(range.commit)"),
                pullRequest: pullRequest(in: commit.headline, repository: repository)
            )
        }
        .sorted { $0.lines.lowerBound < $1.lines.lowerBound }
    }

    /// The merge that brought a commit in, out of the commits since then,
    /// oldest first: "<commit> <parents>\t<subject>".
    static func merge(bringing commit: String, in log: Data) -> (commit: String, number: Int)? {
        // Every commit that has this one behind it.
        var since: Set<Substring> = [Substring(commit)]
        for line in log.split(separator: UInt8(ascii: "\n")).map({ String(decoding: $0, as: UTF8.self) }) {
            let parts = line.split(separator: "\t", maxSplits: 1)
            guard let hashes = parts.first?.split(separator: " "), let merge = hashes.first else { continue }
            since.insert(merge)
            // Where the branch merged into had it already, the merge
            // brought in something else.
            guard hashes.count > 2, !since.contains(hashes[1]), parts.count == 2,
                let match = parts[1].prefixMatch(of: #/Merge pull request #(\d+) /#), let number = Int(match.1)
            else { continue }
            return (String(merge), number)
        }
        return nil
    }

    /// The account behind the address GitHub gives those who hide theirs.
    private static func account(of mail: String) -> (login: String, avatar: URL?)? {
        guard let match = mail.wholeMatch(of: #/<(\d+)\+(.+)@users\.noreply\.github\.com>/#) else { return nil }
        return (String(match.2), URL(string: "https://avatars.githubusercontent.com/u/\(match.1)"))
    }

    /// The pull request a squashed commit names at the end of its headline.
    private static func pullRequest(in headline: String, repository: String) -> LineOrigin.PullRequest? {
        guard let match = headline.wholeMatch(of: #/(.*?)\s*\(#(\d+)\)/#), let number = Int(match.2),
            let url = URL(string: "https://github.com/\(repository)/pull/\(number)")
        else { return nil }
        return .init(number: number, title: String(match.1), url: url)
    }
}
