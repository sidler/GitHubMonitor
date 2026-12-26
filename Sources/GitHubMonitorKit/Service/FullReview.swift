import Foundation

/// A finding about code the diff does not touch.
///
/// Its own kind because GitHub has nowhere to put it in a review: a
/// remark has to stand on a line the diff carries, and the caller that
/// now breaks is three files away from anything that changed. It goes
/// into the conversation instead, naming the place it is about.
public struct ProposedNote: Hashable, Sendable {
    public let path: String
    public let line: Int?
    public let body: String
}

/// One step of a full review, and how long it took.
public struct FullReviewStep: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case ticket, cloning, fetching, checkingOut, reading
    }

    public let kind: Kind
    public let started: Date
    public var ended: Date?
}

/// What Claude Code is doing this moment, as its stream says.
public enum ReviewActivity: Equatable, Sendable {
    /// Opening a file, named relative to the checkout.
    case reading(String)
    /// Searching the code for a pattern.
    case searching(String)
    /// Listing files that match a pattern.
    case listing(String)
}

/// A full review of one pull request: the steps it has been through,
/// what it is doing now, and how it ended.
///
/// Steps rather than a single state, because the question somebody asks
/// of a run that has taken two minutes is not only "what now" but "what
/// took so long" -- a first clone and a long reading look the same from
/// a button that only names the present.
public struct FullReviewRun: Equatable, Sendable {
    public enum Ending: Equatable, Sendable {
        case done(remarks: Int, notes: Int, cost: Double?, commit: String)
        case failed(String)
    }

    public private(set) var steps: [FullReviewStep] = []
    /// The last thing the reading did, while it is reading.
    public private(set) var activity: ReviewActivity?
    /// Every file it has opened, counted once however often it went back.
    public private(set) var filesRead: Set<String> = []
    public private(set) var searches = 0
    public private(set) var ending: Ending?
    /// The tickets the review was given, by reference. Empty where none
    /// is linked; nil until they have been looked for.
    public private(set) var tickets: [String]?
    /// Tickets the pull request names that could not be read, so the
    /// panel does not say "none" about one that is there.
    public private(set) var unreadTickets: [String] = []

    public init() {}

    /// A run that never got going.
    public static func failed(_ why: String) -> FullReviewRun {
        var run = FullReviewRun()
        run.end(.failed(why))
        return run
    }

    public var isRunning: Bool { ending == nil }
    /// The step under way, while one is.
    public var current: FullReviewStep? { isRunning ? steps.last : nil }

    mutating func begin(_ kind: FullReviewStep.Kind, at now: Date = .now) {
        guard steps.last?.kind != kind else { return }
        closeLast(at: now)
        steps.append(FullReviewStep(kind: kind, started: now))
    }

    mutating func read(tickets: [String], unread: [String] = []) {
        self.tickets = tickets
        unreadTickets = unread
    }

    mutating func saw(_ activity: ReviewActivity) {
        self.activity = activity
        switch activity {
        case .reading(let file): filesRead.insert(file)
        case .searching, .listing: searches += 1
        }
    }

    mutating func end(_ ending: Ending, at now: Date = .now) {
        closeLast(at: now)
        activity = nil
        self.ending = ending
    }

    private mutating func closeLast(at now: Date) {
        guard let last = steps.indices.last, steps[last].ended == nil else { return }
        steps[last].ended = now
    }
}

/// A deep reading of a pull request, with the whole repository open.
///
/// It checks the pull request out at its own commit and lets Claude Code
/// read the codebase around it: the callers of what changed, the tests, the
/// conventions the project already follows. Read only -- the tools that
/// run anything are not there to be asked for, because a pull request is
/// code somebody else wrote, and its tests and build scripts are part of
/// it.
///
/// What comes back is proposed, never sent: remarks on the diff's lines, a draft of what the review says about
/// the whole, and notes about code elsewhere.
public enum FullReview {
    /// At most this many remarks on the diff, and this many notes about
    /// code outside it.
    ///
    /// A cap makes the reading choose. Without one a large pull request
    /// came back as a list somebody had to delete their way through.
    public static let mostRemarks = 20
    public static let mostNotes = 5

    /// The tools it is given, and no others.
    ///
    /// Named rather than left to `--restricted`, which keeps every file
    /// tool -- including the ones that write. "Change nothing" in a
    /// prompt is a request; a tool that is not there is a guarantee.
    static let tools = "Read,Grep,Glob"

    public struct Outcome: Sendable, Equatable {
        public let remarks: [ProposedRemark]
        public let summary: String?
        public let notes: [ProposedNote]
        /// What the run cost, where Claude Code said.
        public let cost: Double?
    }

    // MARK: - What it is asked

    /// What a full review is told to look for.
    ///
    /// The starting point for its brief in Settings. Editable because what
    /// a useful remark is differs by team: a project whose reviews are
    /// written in German wants German remarks.
    public static let defaultBrief = """
        You are reviewing a pull request with the whole repository checked \
        out at the pull request's own commit in the current directory. A \
        person will read everything you write before any of it is sent.

        Read beyond the diff before you judge it: the callers of what \
        changed, the tests that cover it or should, the code the change \
        relies on, and the conventions the project already follows -- \
        including any CLAUDE.md or contribution guide in the repository.

        - At most \(mostRemarks) remarks on the diff, and at most \
        \(mostNotes) notes about code outside it. Fewer is better.
        - A remark exists to change something: a bug, a broken caller, a \
        missing case, a contradiction with how the project does things. No \
        praise, no restating the change.
        - A note is for something outside the diff that this change breaks \
        or should have touched -- a caller, a test, a config, a doc.
        - The summary says, in a few sentences, what you think of the change \
        as a whole and what most needs doing before it merges.
        - Write in English.
        """

    /// The part the app does not let go of.
    ///
    /// Kept out of the brief because the answer has to be read by a
    /// parser: a brief that could drop this would stop the whole feature
    /// working, and silently -- every review coming back empty.
    static let shape = """
        Answer with JSON and nothing else, in this shape:

        {"summary":"...",
         "remarks":[{"path":"...","line":12,"label":"issue","body":"..."}],
         "notes":[{"path":"...","line":40,"body":"..."}]}

        `remarks` are about the diff: `path` is a file in the diff below and \
        `line` a line number on that file's new side, as the diff numbers \
        it -- a remark on any other line is one GitHub refuses. `label` is \
        one of issue, question, suggestion, nitpick. `notes` are about code \
        anywhere else in the repository, with `line` where one helps. \
        Bodies and the summary are GitHub-flavoured markdown.
        """

    /// How much of one ticket's text goes in. A ticket is a page or two;
    /// one that is longer is carrying logs, and the start says what it
    /// asks for.
    static let mostTicketCharacters = 20_000

    /// What the change was asked to do, and the order to check it in.
    ///
    /// A section of its own rather than words in the brief: the brief is
    /// the reviewer's to rewrite, and checking a change against its
    /// ticket is what a full review is for whatever else it is told.
    static func requirements(_ tickets: [LinkedSummary]) -> String {
        guard !tickets.isEmpty else {
            return """
                No ticket is linked to this pull request, so there are no \
                written requirements to check it against.
                """
        }
        var parts = ["""
            The ticket this pull request is meant to resolve is below. Read it \
            before the code. Then check whether the change does what it asks: \
            a requirement the change misses, gets wrong or only half does is a \
            finding -- a remark labelled issue on the line where it should have \
            happened, or a note where there is no such line. A requirement the \
            change meets needs no remark. Where there is a summary, say in it \
            whether the change does what the ticket asks.
            """]
        for ticket in tickets {
            let body = ticket.body.trimmingCharacters(in: .whitespacesAndNewlines)
            parts += [
                "",
                "--- Ticket \(ticket.reference.id): \(ticket.title)",
                body.isEmpty
                    ? "(The ticket has no description.)"
                    : String(body.prefix(mostTicketCharacters)),
            ]
        }
        return parts.joined(separator: "\n")
    }

    /// The brief, what is added to it for this repository, then the
    /// reviewer's own voice where one has been learned, then the ticket,
    /// then the fixed shape, then what was already said, then the diff.
    ///
    /// The voice after the brief, and saying so: what somebody writes
    /// into the brief today outranks what their old reviews suggest.
    static func prompt(
        for files: [ChangedFile], brief: String = defaultBrief, voice: String = "",
        repositoryBrief: String = "", tickets: [LinkedSummary] = [],
        discussion: ReviewDiscussion = ReviewDiscussion()
    ) -> String {
        let asked = brief.trimmingCharacters(in: .whitespacesAndNewlines)
        var parts = [asked.isEmpty ? defaultBrief : asked, ""]
        let here = repositoryBrief.trimmingCharacters(in: .whitespacesAndNewlines)
        if !here.isEmpty {
            parts += ["For this repository in particular:", "", here, ""]
        }
        if let voice = VoiceProfile.addendum(voice) { parts += [voice, ""] }
        parts += [requirements(tickets), ""]
        parts += [shape, ""]
        if let said = discussion.written() { parts += [said, ""] }
        parts += ClaudeCode.patches(of: files)
        return parts.joined(separator: "\n")
    }

    // MARK: - What comes back

    static func outcome(
        in output: Data, lines: (String) -> Set<Int>
    ) throws -> Outcome {
        let (answer, cost) = try ClaudeCode.answer(in: output)
        guard let object = try? JSONSerialization.jsonObject(
                with: Data(ClaudeCode.unfenced(answer).utf8)
              ) as? [String: Any]
        else { throw ClaudeCode.Failure.unreadable }

        let remarks = ClaudeCode.remarks(
            from: object["remarks"] as? [[String: Any]] ?? [], most: mostRemarks, lines: lines
        )
        let notes: [ProposedNote] = (object["notes"] as? [[String: Any]] ?? [])
            .prefix(mostNotes)
            .compactMap { item in
                guard
                    let path = (item["path"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                    !path.isEmpty,
                    let body = (item["body"] as? String)?
                        .trimmingCharacters(in: .whitespacesAndNewlines),
                    !body.isEmpty
                else { return nil }
                return ProposedNote(path: path, line: item["line"] as? Int, body: body)
            }
        let summary = (object["summary"] as? String)?
            .trimmingCharacters(in: .whitespacesAndNewlines)

        return Outcome(
            remarks: remarks,
            summary: summary?.isEmpty == false ? summary : nil,
            notes: notes,
            cost: cost
        )
    }

    /// A note as it is written into the conversation: the place first,
    /// as a link to that line at the commit that was read, so somebody
    /// following it lands on the code the note was about rather than on
    /// whatever the branch has become.
    public static func written(
        _ note: ProposedNote, repository: String, commit: String?
    ) -> String {
        let place = note.line.map { "\(note.path):\($0)" } ?? note.path
        guard let commit else { return "**`\(place)`** \u{2014} \(note.body)" }
        let anchor = note.line.map { "#L\($0)" } ?? ""
        let link = "https://github.com/\(repository)/blob/\(commit)/\(note.path)\(anchor)"
        return "**[`\(place)`](\(link))** \u{2014} \(note.body)"
    }

    // MARK: - Doing it

    /// Reads the pull request in `tree` and says what it would remark on.
    ///
    /// Streamed, so every file it opens and every search it makes is heard
    /// while it happens: a reading that takes minutes and says nothing
    /// until the end cannot be told apart from one that has hung. The
    /// stream ends with the same result the plain format gives, so what
    /// is read from it does not change.
    ///
    /// Cancelling the calling task ends Claude Code, which is what the
    /// button's Stop does.
    public static func run(
        on files: [ChangedFile], in tree: URL, brief: String = defaultBrief,
        voice: String = "", repositoryBrief: String = "", tickets: [LinkedSummary] = [],
        discussion: ReviewDiscussion = ReviewDiscussion(),
        onActivity: @escaping @Sendable (ReviewActivity) -> Void = { _ in }
    ) async throws -> Outcome {
        guard let executable = ClaudeCode.executable() else { throw ClaudeCode.Failure.notInstalled }

        let outcome = try await Shell.run(
            executable,
            [
                "-p",
                "--output-format", "stream-json",
                "--verbose",
                "--restricted",
                "--tools", tools,
                "--allowedTools", tools,
                "--strict-mcp-config",
                "--disable-slash-commands",
            ],
            in: tree,
            input: Data(
                prompt(
                    for: files, brief: brief, voice: voice, repositoryBrief: repositoryBrief,
                    tickets: tickets, discussion: discussion
                ).utf8
            ),
            onLine: { line in
                for activity in activities(in: line, under: tree) { onActivity(activity) }
            }
        )
        guard outcome.status == 0 else { throw ClaudeCode.Failure.failed(outcome.why) }
        guard let result = result(in: outcome.output) else { throw ClaudeCode.Failure.unreadable }

        return try self.outcome(in: result) { path in
            guard let patch = files.first(where: { $0.path == path })?.patch else { return [] }
            return Set(DiffLineNumbers.read(patch).compactMap(\.new))
        }
    }

    // MARK: - The stream

    /// What one line of the stream says the reading did.
    ///
    /// Only the tool calls: they are what moves while it works. Paths are
    /// given relative to the checkout, which is how somebody thinks of a
    /// file in a repository -- the folder they live under is the app's
    /// business.
    static func activities(in line: String, under tree: URL) -> [ReviewActivity] {
        guard
            let object = try? JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any],
            object["type"] as? String == "assistant",
            let content = (object["message"] as? [String: Any])?["content"] as? [[String: Any]]
        else { return [] }

        return content.compactMap { item in
            guard item["type"] as? String == "tool_use",
                let input = item["input"] as? [String: Any]
            else { return nil }
            switch item["name"] as? String {
            case "Read":
                return (input["file_path"] as? String).map { .reading(relative($0, to: tree)) }
            case "Grep":
                return (input["pattern"] as? String).map { .searching($0) }
            case "Glob":
                return (input["pattern"] as? String).map { .listing($0) }
            default:
                return nil
            }
        }
    }

    /// The stream's result line, which is the envelope the plain format
    /// would have printed. The last one: a few housekeeping lines follow
    /// it, so the last line is not it.
    static func result(in output: Data) -> Data? {
        String(decoding: output, as: UTF8.self)
            .split(separator: "\n")
            .last { $0.contains(#""type":"result""#) }
            .map { Data($0.utf8) }
    }

    /// A path inside the checkout, without the checkout in front of it.
    ///
    /// Claude Code reports the real path, and on a Mac the temporary and
    /// many other folders are reached through `/private` -- so the
    /// checkout is matched both as given and with its links resolved.
    static func relative(_ path: String, to tree: URL) -> String {
        let roots = [tree.path, tree.resolvingSymlinksInPath().path, "/private" + tree.path]
        for root in roots where path.hasPrefix(root + "/") {
            return String(path.dropFirst(root.count + 1))
        }
        return path
    }
}
