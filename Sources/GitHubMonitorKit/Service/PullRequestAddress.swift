import Foundation

/// A pull request named by somebody rather than found by a search: a link
/// out of a chat, or `owner/repository#12`.
public struct PullRequestAddress: Hashable, Sendable {
    public let repository: String
    public let number: Int

    public init(repository: String, number: Int) {
        self.repository = repository
        self.number = number
    }

    /// Reads what was typed or pasted.
    ///
    /// Any page of the pull request will do -- its files, one of its
    /// commits, a comment -- since what people copy is the page they are on.
    /// A bare number means one in `repository`, where one is on screen.
    public static func read(_ text: String, in repository: String? = nil) -> PullRequestAddress? {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "<>"))
        guard !text.isEmpty, !text.contains(where: \.isWhitespace) else { return nil }

        let bare = text.hasPrefix("#") ? String(text.dropFirst()) : text
        if let number = number(bare[...]) {
            return repository.map { PullRequestAddress(repository: $0, number: number) }
        }

        if let hash = text.lastIndex(of: "#"), !text.contains("://"),
            let number = number(text[text.index(after: hash)...]),
            isRepository(text[..<hash])
        {
            return PullRequestAddress(repository: String(text[..<hash]), number: number)
        }

        guard var path = page(of: text)?[...] else { return nil }
        path = path.prefix { $0 != "?" && $0 != "#" }
        let parts = path.split(separator: "/")
        guard parts.count >= 4, ["pull", "pulls"].contains(parts[2]),
            isRepository(parts[0] + "/" + parts[1]),
            let number = number(parts[3])
        else { return nil }
        return PullRequestAddress(repository: "\(parts[0])/\(parts[1])", number: number)
    }

    /// What an address of this app's own is about:
    /// `githubmonitor://open?url=…`, or a GitHub link with the scheme
    /// changed, which is what a browser bookmarklet makes most easily.
    public static func read(opened url: URL) -> PullRequestAddress? {
        guard url.scheme?.lowercased() == scheme else { return read(url.absoluteString) }
        let parts = URLComponents(url: url, resolvingAgainstBaseURL: false)
        if let link = parts?.queryItems?.first(where: { $0.name == "url" })?.value {
            return read(link)
        }
        return read("https:" + url.absoluteString.dropFirst(scheme.count + 1))
    }

    public static let scheme = "githubmonitor"

    /// What follows the host, or the text itself where it names none.
    private static func page(of text: String) -> String? {
        var rest = text[...]
        let schemes = ["https://", "http://"]
        let isLink = schemes.contains { rest.lowercased().hasPrefix($0) }
        if isLink, let slashes = rest.range(of: "://") { rest = rest[slashes.upperBound...] }
        let host = rest.prefix { $0 != "/" }.lowercased()
        if host == "github.com" || host == "www.github.com" {
            return String(rest.dropFirst(host.count))
        }
        // Another host's pull request is not one this app can open.
        return isLink ? nil : String(rest)
    }

    private static func number(_ text: Substring) -> Int? {
        guard !text.isEmpty, text.allSatisfy({ $0.isASCII && $0.isNumber }),
            let number = Int(text), number > 0
        else { return nil }
        return number
    }

    private static func isRepository(_ text: some StringProtocol) -> Bool {
        let parts = text.split(separator: "/", omittingEmptySubsequences: false)
        return parts.count == 2 && parts.allSatisfy { part in
            !part.isEmpty && part.allSatisfy {
                $0.isASCII && ($0.isLetter || $0.isNumber || "-_.".contains($0))
            }
        }
    }
}

extension NotificationItem {
    /// The pull request this is about, where it is about one.
    public var pullRequest: PullRequestAddress? {
        guard subjectType == "PullRequest" else { return nil }
        return NotificationLink.browserURL(for: self).flatMap {
            PullRequestAddress.read($0.absoluteString)
        }
    }
}

/// Why a pull request asked for by its address did not open.
public enum VisitFailure: LocalizedError, Equatable {
    case notFound(PullRequestAddress)
    case empty(PullRequestAddress)
    case files(String)

    public var errorDescription: String? {
        switch self {
        case .notFound(let address):
            "There is no pull request \(address.repository)#\(address.number), "
                + "or this account may not see it."
        case .empty(let address):
            "\(address.repository)#\(address.number) changes no files."
        case .files(let why): why
        }
    }
}

/// Reading single pull requests, as the same rows the lists are made of.
public enum VisitQuery {
    public static let document = """
    query($owner: String!, $name: String!, $number: Int!) {
      repository(owner: $owner, name: $name) {
        pullRequest(number: $number) { \(PullRequestQuery.rowFields) }
      }
    }
    """

    public static let againDocument = """
    query($ids: [ID!]!) {
      nodes(ids: $ids) { ... on PullRequest { \(PullRequestQuery.rowFields) } }
    }
    """

    public static func item(from payload: [String: Any]) -> PullRequestItem? {
        ((payload["repository"] as? [String: Any])?["pullRequest"] as? [String: Any])
            .flatMap { PullRequestParser.pullRequest(from: $0) }
    }

    /// The nodes GitHub still has. One it cannot find is null in the list.
    public static func items(from payload: [String: Any]) -> [PullRequestItem] {
        (payload["nodes"] as? [Any] ?? []).compactMap { node in
            (node as? [String: Any]).flatMap { PullRequestParser.pullRequest(from: $0) }
        }
    }
}
