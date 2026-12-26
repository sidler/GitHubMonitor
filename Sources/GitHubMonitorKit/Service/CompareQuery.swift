import Foundation

/// What was pushed between two commits, from the REST API.
///
/// REST for the reason the file list is: only there does a patch exist.
public enum CompareQuery {
    /// One commit a page. The files come whole with the first page whatever
    /// its size, and the commits are not what is being asked about.
    public static func url(_ span: ReviewSpan) -> URL? {
        guard let parts = ChangedFilesQuery.repository(span.repository) else { return nil }
        return URL(
            string: "https://api.github.com/repos/\(parts.owner)/\(parts.name)"
                + "/compare/\(span.from)...\(span.to)?per_page=1"
        )
    }

    /// The changes to the files of this pull request.
    ///
    /// Only those: a merge of the base branch brings everything that
    /// happened there with it, and none of that is under review.
    public static func changes(
        from data: Data, within files: [ChangedFile]
    ) throws -> SpanChanges {
        guard let answer = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
            let status = answer["status"] as? String,
            let nodes = answer["files"] as? [[String: Any]]
        else { throw GitHubError.decoding("the comparison was not what was asked for") }

        switch status {
        case "ahead": break
        case "identical": return .nothing
        default: return .rewritten
        }
        let ours = Set(files.map(\.path))
        let changed = nodes.compactMap(ChangedFilesQuery.file(from:)).filter {
            ours.contains($0.path)
        }
        return changed.isEmpty ? .nothing : .files(ChangedFilesQuery.ordered(changed))
    }
}
