import Foundation

/// A picture in a diff, before or after.
public enum DiffImageSource: Hashable, Sendable {
    /// By its contents, which is how the diff names a file as it is now.
    case blob(repository: String, sha: String)
    /// By where it was, for how it was before.
    case file(repository: String, path: String, commit: String)

    public var url: URL? {
        switch self {
        case .blob(let repository, let sha):
            guard let parts = ChangedFilesQuery.repository(repository) else { return nil }
            return URL(string: "https://api.github.com/repos/\(parts.owner)/\(parts.name)/git/blobs/\(sha)")
        case .file(let repository, let path, let commit):
            guard let parts = ChangedFilesQuery.repository(repository) else { return nil }
            var address = URLComponents()
            address.scheme = "https"
            address.host = "api.github.com"
            address.path = "/repos/\(parts.owner)/\(parts.name)/contents/\(path)"
            address.queryItems = [URLQueryItem(name: "ref", value: commit)]
            return address.url
        }
    }
}

public enum DiffImageState: Equatable, Sendable {
    case loading
    case loaded(Data)
    case failed(String)
}

public enum DiffImages {
    /// More than this is not a picture for a diff.
    public static let mostBytes = 20 * 1024 * 1024

    public static func isImage(_ path: String) -> Bool {
        let name = path.lowercased()
        return ["png", "jpg", "jpeg", "gif", "webp", "bmp", "tif", "tiff", "ico", "icns", "heic", "avif"]
            .contains { name.hasSuffix(".\($0)") }
    }

    /// The two pictures of a changed file. Nil for a side it is not on.
    ///
    /// - Parameter base: the commit the diff's left side is.
    public static func sources(
        of file: ChangedFile, in repository: String, base: String?
    ) -> (before: DiffImageSource?, after: DiffImageSource?) {
        // For a removed file GitHub names the contents it had.
        let named = file.blob.map { DiffImageSource.blob(repository: repository, sha: $0) }
        let before = base.map {
            DiffImageSource.file(repository: repository, path: file.previousPath ?? file.path, commit: $0)
        }
        switch file.change {
        case .added: return (nil, named)
        case .removed: return (named, nil)
        default: return (before, named)
        }
    }
}
