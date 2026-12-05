import Foundation

/// One remark a first pass proposes.
///
/// Not a `DraftComment` yet: it has no identity and no place in a review
/// until somebody's draft takes it, and a reading that proposes a line
/// the diff does not have should be dropped rather than stored.
public struct ProposedRemark: Hashable, Sendable {
    public let path: String
    /// A line on the new side of the diff, which is the only side a
    /// first pass is asked to speak about -- a remark on a removed line
    /// is about code that is going away.
    public let line: Int
    /// One of the Conventional Comments words, where one was offered.
    /// Put on the body as a badge, so a proposed remark reads the way a
    /// written one does.
    public let label: String?
    public let body: String
}

/// A first reading of a diff, done by Claude Code on this machine.
///
/// Claude Code rather than the Anthropic API directly, because that is
/// what the people who would use this already have: their own sign-in,
/// their own bill, their own model choice. The app holds no key of its
/// own and sends nothing anywhere -- it starts a program the user
/// installed, hands it the diff it is already showing, and reads back
/// what it says.
///
/// What comes back is proposed, never sent. It lands in the same draft
/// as anything typed by hand, marked as a suggestion, and every remark
/// can be edited or thrown away before the review goes out.
public enum FirstPass {
    public enum Failure: LocalizedError {
        case notInstalled
        case failed(String)
        case unreadable

        public var errorDescription: String? {
            switch self {
            case .notInstalled:
                "Claude Code was not found on this Mac."
            case .failed(let why):
                why
            case .unreadable:
                "The first pass did not come back as a list of remarks."
            }
        }
    }

    /// At most this many remarks are asked for.
    ///
    /// A first pass that returns twenty nitpicks is switched off after
    /// the third time somebody reads it. Few and worth reading beats
    /// thorough, because the thorough one does not get read.
    public static let most = 8

    /// How much of the diff is sent.
    ///
    /// shortcut: the files past this are left out and named rather than
    /// chunked; upgrade when somebody actually reviews a pull request
    /// this large and wants the rest read too.
    static let budget = 400_000

    // MARK: - Finding it

    /// Where `claude` is, or nil.
    ///
    /// The usual places first and `PATH` after. An app started from the
    /// Finder inherits a login shell's `PATH` only sometimes, so the
    /// Homebrew and npm locations are looked at by name rather than
    /// hoped for.
    public static func executable(
        in places: [String] = known, path: String? = ProcessInfo.processInfo.environment["PATH"]
    ) -> URL? {
        let fileManager = FileManager.default
        for place in places + (path?.components(separatedBy: ":") ?? []).map({ $0 + "/claude" }) {
            let expanded = NSString(string: place).expandingTildeInPath
            if fileManager.isExecutableFile(atPath: expanded) {
                return URL(fileURLWithPath: expanded)
            }
        }
        return nil
    }

    public static let known = [
        "/opt/homebrew/bin/claude",
        "/usr/local/bin/claude",
        "~/.local/bin/claude",
        "~/.claude/local/claude",
    ]

    // MARK: - The code behind the diff

    /// The checkout this pull request's diff belongs to, under the folder
    /// the settings name, or nil.
    ///
    /// Three shapes, because people lay their work out differently:
    /// `<root>/owner/name`, `<root>/name`, and the root itself when it is
    /// that repository. The last is checked by name rather than taken on
    /// trust -- a root that is one checkout would otherwise be handed to
    /// every other repository as its context, and remarks grounded in
    /// the wrong project's code are worse than remarks grounded in none.
    public static func checkout(for repository: String, under root: String) -> URL? {
        let asked = root.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !asked.isEmpty else { return nil }
        let base = URL(fileURLWithPath: NSString(string: asked).expandingTildeInPath)
        let name = repository.split(separator: "/").last.map(String.init) ?? repository

        for place in [base.appendingPathComponent(repository), base.appendingPathComponent(name)]
        where isFolder(place) {
            return place
        }
        return base.lastPathComponent == name && isFolder(base) ? base : nil
    }

    static func isFolder(_ url: URL) -> Bool {
        var folder: ObjCBool = false
        return FileManager.default.fileExists(atPath: url.path, isDirectory: &folder)
            && folder.boolValue
    }

    /// Said only when there is a checkout to say it about.
    ///
    /// The file tools stay on under `--restricted`, the ones that run
    /// commands do not -- so this is an invitation to read the project,
    /// not to build it.
    static let withCode = """
        The repository this diff belongs to is checked out in the current \
        directory. Read whatever you need from it to judge the change: the \
        callers of what changed, the tests around it, the conventions the \
        project already follows. Change nothing.
        """

    // MARK: - What it is asked

    /// What a first pass is told to look for.
    ///
    /// The starting point for the brief in Settings, and what is used
    /// when somebody empties that box. Editable because what a useful
    /// first remark is differs by team: a project whose reviews are
    /// written in German wants German remarks, and a team with a
    /// convention of its own wants it named here rather than explained
    /// again on every pull request.
    public static let defaultBrief = """
        You are doing a first pass over a pull request's diff. A person \
        will read every remark you write before any of it is sent, so \
        write what is worth their attention and nothing else.

        - At most \(most) remarks. Fewer is better. Nothing at all is a \
        valid answer for a diff with nothing worth saying about it.
        - Only about lines this diff adds or changes. Not about code that \
        was already there, not about the style of the project, not about \
        tests that do not exist.
        - No praise, no summaries of what the code does, no restating the \
        change back. A remark exists to change something.
        - One or two sentences each. Say the problem, not the history of \
        your reasoning.
        - Write the remarks in English.
        """

    /// The part the app does not let go of.
    ///
    /// Kept out of the brief because the answer has to be read by a
    /// parser: a brief that could drop this would stop the whole feature
    /// working, and it would do it silently -- every pass coming back
    /// empty with nothing to say why.
    static let shape = """
        Answer with JSON and nothing else, in this shape:

        {"remarks":[{"path":"...","line":12,"label":"issue","body":"..."}]}

        `path` is a file in the diff below. `line` is a line number on \
        that file's new side, as the diff numbers it -- a remark on a \
        line you cannot number is one GitHub will refuse. `label` is one \
        of issue, question, suggestion, nitpick. `body` is \
        GitHub-flavoured markdown.
        """

    /// The instructions, then the diff, then whatever did not fit.
    static func prompt(
        for files: [ChangedFile], brief: String = defaultBrief,
        hasCheckout: Bool = false, budget: Int = budget
    ) -> String {
        let asked = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = [asked.isEmpty ? defaultBrief : asked, ""]
        if hasCheckout { parts += [withCode, ""] }
        parts += [shape, ""]
        var spent = 0
        var dropped: [String] = []

        for file in files where !file.isConversation {
            guard let patch = file.patch, !patch.isEmpty else { continue }
            let block = "--- \(file.path)\n\(patch)\n"
            guard spent + block.count <= budget else {
                dropped.append(file.path)
                continue
            }
            spent += block.count
            parts.append(block)
        }

        if !dropped.isEmpty {
            parts.append(
                "These files were too large to include and were not read: "
                    + dropped.joined(separator: ", ")
            )
        }
        return parts.joined(separator: "\n")
    }

    // MARK: - What comes back

    /// The remarks inside what `claude -p --output-format json` printed.
    ///
    /// Two layers, because there are two: the CLI's own envelope, which
    /// says whether the run worked, and inside its `result` string the
    /// answer itself. The answer is asked for as bare JSON and arrives
    /// that way most of the time; a fence around it is common enough to
    /// be worth stepping over rather than failing on.
    static func remarks(
        in output: Data, lines: (String) -> Set<Int>
    ) throws -> [ProposedRemark] {
        guard
            let envelope = try? JSONSerialization.jsonObject(with: output) as? [String: Any]
        else { throw Failure.unreadable }

        if envelope["is_error"] as? Bool == true {
            throw Failure.failed(envelope["result"] as? String ?? "The first pass failed.")
        }
        guard let answer = envelope["result"] as? String else { throw Failure.unreadable }
        guard let object = try? JSONSerialization.jsonObject(with: Data(unfenced(answer).utf8)),
            let found = (object as? [String: Any])?["remarks"] as? [[String: Any]]
        else { throw Failure.unreadable }

        return found.prefix(most).compactMap { item in
            guard
                let path = item["path"] as? String,
                let line = item["line"] as? Int,
                let body = (item["body"] as? String)?
                    .trimmingCharacters(in: .whitespacesAndNewlines),
                !body.isEmpty
            else { return nil }
            // A line this diff does not carry is a remark GitHub
            // refuses outright, and a reading that invents one should
            // lose that remark rather than the whole pass. Dropped here
            // rather than discovered when the review is sent.
            guard lines(path).contains(line) else { return nil }
            return ProposedRemark(
                path: path, line: line, label: item["label"] as? String, body: body
            )
        }
    }

    /// The answer with a markdown fence taken off, if it wore one.
    static func unfenced(_ answer: String) -> String {
        let text = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard text.hasPrefix("```") else { return text }
        let body = text.drop(while: { $0 != "\n" }).dropFirst()
        guard let fence = body.range(of: "```", options: .backwards) else { return String(body) }
        return String(body[..<fence.lowerBound])
    }

    // MARK: - Doing it

    /// Reads the diff and says what it would remark on.
    ///
    /// Run in an empty directory with the code-running tools off and no
    /// MCP servers: the diff is in the prompt, so there is nothing for a
    /// tool to go and find, and a first pass that could run commands on
    /// the reader's machine is a different and much larger promise.
    public static func run(
        on files: [ChangedFile], brief: String = defaultBrief, checkout: URL? = nil
    ) async throws -> [ProposedRemark] {
        guard let executable = executable() else { throw Failure.notInstalled }

        let room = FileManager.default.temporaryDirectory
            .appendingPathComponent("first-pass-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: room) }

        let task = Process()
        task.executableURL = executable
        // The checkout where there is one, so the reading can follow a
        // call out of the diff; an empty room where there is not, so it
        // cannot wander into whatever the app happens to be started in.
        task.currentDirectoryURL = checkout ?? room
        task.arguments = [
            "-p",
            "--output-format", "json",
            "--restricted",
            "--strict-mcp-config",
            "--disable-slash-commands",
        ]

        let writing = Pipe()
        let reading = Pipe()
        let complaints = Pipe()
        task.standardInput = writing
        task.standardOutput = reading
        task.standardError = complaints

        try task.run()
        writing.fileHandleForWriting.write(
            Data(prompt(for: files, brief: brief, hasCheckout: checkout != nil).utf8)
        )
        try? writing.fileHandleForWriting.close()

        let output = reading.fileHandleForReading.readDataToEndOfFile()
        let said = complaints.fileHandleForReading.readDataToEndOfFile()
        task.waitUntilExit()

        guard task.terminationStatus == 0 else {
            let why = String(decoding: said, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            throw Failure.failed(why.isEmpty ? "Claude Code stopped without saying why." : why)
        }

        return try remarks(in: output) { path in
            guard let patch = files.first(where: { $0.path == path })?.patch else { return [] }
            return Set(DiffLineNumbers.read(patch).compactMap(\.new))
        }
    }
}
