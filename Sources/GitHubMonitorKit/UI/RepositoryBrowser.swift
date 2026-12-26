import SwiftUI

/// How a review reaches the whole of the commit it is of. Nil leaves the
/// tree to the changed files, which is all a diff without a pull request
/// behind it has.
struct CheckoutAccess {
    let repository: String
    let commit: String
    let root: URL
    /// Clones or fetches, and brings the commit's files into the clone.
    let load: (@escaping @Sendable (RepositoryClones.Stage) async -> Void) async throws -> Void
}

/// Every file of the pull request's commit, read from the app's own clone.
///
/// From the clone rather than from GitHub: listing and reading would work
/// over the API, searching would not -- GitHub's code search knows only
/// the default branch, ten times a minute. In the clone `git grep` reads
/// twenty thousand files in a fifth of a second.
@MainActor
final class RepositoryBrowser: ObservableObject {
    enum Status: Equatable {
        case unknown
        case checking
        /// The commit's files are not in the clone, or there is no clone.
        case absent
        case loading(RepositoryClones.Stage)
        case ready
        case failed(String)
    }

    /// The most matches a search draws; the rest are counted as "more".
    static let mostMatches = 2_000

    /// Every file rather than the changed ones.
    @Published var showsAll = false
    @Published private(set) var status: Status = .unknown
    /// Every file, changed or not, in the tree's order.
    @Published private(set) var files: [ChangedFile] = []
    @Published private(set) var changed: Set<String> = []
    /// The file shown in place of the diff, while one is.
    @Published var viewing: String?
    @Published private(set) var contents: [String: FileContent] = [:]
    @Published private(set) var unreadable: [String: String] = [:]
    /// Each text file read, as the patch it is drawn as -- made once, as
    /// the diff's cache is keyed by the patch's whole text.
    private(set) var patches: [String: String] = [:]
    /// Folders of the whole tree, separate from the diff's own.
    let open = OpenFolders()

    private var drawn: (key: String, nodes: [FileTree.Node])?

    /// Looks once whether the commit is already here.
    func check(_ access: CheckoutAccess, diff: [ChangedFile]) async {
        guard status == .unknown else { return }
        status = .checking
        if await RepositoryClones.holds(access.commit, repository: access.repository, under: access.root) {
            await list(access, diff: diff)
        } else {
            status = .absent
        }
    }

    func load(_ access: CheckoutAccess, diff: [ChangedFile]) async {
        status = .loading(.fetching)
        do {
            try await access.load { [weak self] stage in
                await MainActor.run { self?.status = .loading(stage) }
            }
            await list(access, diff: diff)
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    private func list(_ access: CheckoutAccess, diff: [ChangedFile]) async {
        do {
            let paths = try await RepositoryClones.paths(
                at: access.commit, repository: access.repository, under: access.root
            )
            // Off the main thread: twenty thousand paths sorted by the
            // Finder's rules is a noticeable moment.
            let whole = await Task.detached { Self.merged(paths, with: diff) }.value
            changed = Set(diff.map(\.path))
            files = whole
            open.shut(Self.foldersAway(from: changed, in: FileTree.build(whole)))
            status = .ready
        } catch {
            status = .failed(error.localizedDescription)
        }
    }

    /// The commit's files with the diff's in their place, and the files
    /// the pull request removed, which the commit no longer has.
    nonisolated static func merged(_ paths: [String], with diff: [ChangedFile]) -> [ChangedFile] {
        let byPath = Dictionary(diff.map { ($0.path, $0) }, uniquingKeysWith: { one, _ in one })
        let present = Set(paths)
        let all = paths.map {
            byPath[$0] ?? ChangedFile(path: $0, additions: 0, deletions: 0, change: .other, patch: nil)
        } + diff.filter { !present.contains($0.path) && !$0.isConversation }
        return ChangedFilesQuery.ordered(all)
    }

    /// Every folder but those on the way to a change: twenty thousand
    /// files open at once is not a tree anybody reads.
    nonisolated static func foldersAway(from changed: Set<String>, in nodes: [FileTree.Node]) -> Set<String> {
        FileTree.folderPaths(nodes).filter { folder in
            !changed.contains { $0.hasPrefix(folder) }
        }
    }

    /// The tree to draw, built again only when what it is built from
    /// changes. The overlay's body runs on every scroll step, and twenty
    /// thousand files is not something to arrange sixty times a second.
    func nodes(key: String, of files: () -> [ChangedFile]) -> [FileTree.Node] {
        if let drawn, drawn.key == key { return drawn.nodes }
        let nodes = FileTree.build(files())
        drawn = (key, nodes)
        return nodes
    }

    /// Reads a file the first time it is shown.
    func read(_ path: String, _ access: CheckoutAccess) async {
        guard contents[path] == nil, unreadable[path] == nil else { return }
        do {
            let content = try await RepositoryClones.read(
                path, at: access.commit, repository: access.repository, under: access.root
            )
            if let text = content.lines { patches[path] = Self.patch(of: text) }
            contents[path] = content
        } catch {
            unreadable[path] = error.localizedDescription
        }
    }

    /// The matches of `text` in every file, as the search over a diff
    /// counts them.
    func search(_ text: String, _ access: CheckoutAccess) async -> (hits: [DiffHit], more: Bool) {
        guard let query = TextFilter.query(text),
            let found = try? await RepositoryClones.search(
                query, at: access.commit, repository: access.repository, under: access.root,
                limit: Self.mostMatches
            ) else { return ([], false) }
        // In the tree's order rather than git's, so stepping follows the tree.
        let hits = DiffSearch.hits(of: query, in: found.matches).enumerated().sorted { one, other in
            one.element.path == other.element.path
                ? one.offset < other.offset
                : ChangedFilesQuery.inTreeOrder(one.element.path, other.element.path)
        }.map(\.element)
        return (Array(hits.prefix(Self.mostMatches)), found.more || hits.count > Self.mostMatches)
    }

    /// Where a name is declared and used, nearest to `path` first. Nil
    /// where the files are not here to be searched.
    func mentions(
        of name: String, from path: String, _ access: CheckoutAccess, diff: [ChangedFile]
    ) async throws -> SymbolLookup.Answer? {
        await look(access, diff: diff)
        guard status == .ready else { return nil }
        let found = try await RepositoryClones.search(
            name, at: access.commit, repository: access.repository, under: access.root,
            limit: SymbolLookup.mostMatches, asName: true
        )
        return await Task.detached {
            SymbolLookup.answer(
                name,
                in: found.matches.map { .init(path: $0.path, line: $0.line, text: $0.text) },
                more: found.more, from: path
            )
        }.value
    }

    /// Checks whether the files are here, and waits for the answer.
    func look(_ access: CheckoutAccess, diff: [ChangedFile]) async {
        await check(access, diff: diff)
        while status == .checking, !Task.isCancelled {
            try? await Task.sleep(for: .milliseconds(50))
        }
    }

    /// A whole file as a patch of unchanged lines, so the diff's own rows
    /// draw it: numbers, colour, the search's marks and the names a jump
    /// scrolls to, with nothing new to keep in step.
    nonisolated static func patch(of text: FileText) -> String {
        let header = "@@ -1,\(text.count) +1,\(text.count) @@"
        return ([header] + text.lines.map { " " + $0 }).joined(separator: "\n")
    }
}
