import Foundation

/// How somebody writes their reviews, learned from the ones they wrote.
///
/// A full review written in the house voice of a language model reads as
/// somebody else's review, and its author has to rewrite every remark
/// before it can go out under their name. So their own reviews are read
/// -- the last hundred and fifty that say anything -- and what comes back
/// is a profile: their tone, what they look for, and a few of their own
/// sentences. It is added to a full review's prompt after the brief, and
/// the brief wins wherever the two disagree: what somebody writes into
/// the brief today outranks what they happened to do last year.
///
/// The profile is text in Settings, not a hidden model of anybody: it can
/// be read, changed, or emptied, and emptied it is not used.
public enum VoiceProfile {
    /// How many reviews are read.
    public static let wanted = 150

    /// What it is told to look for among the themes, as a start rather
    /// than a list to choose from: what a reviewer cares about is theirs,
    /// and the ones not on this list are the interesting ones.
    static let themes = [
        "architecture", "necessity", "complexity", "naming", "tests",
        "security", "performance", "readability",
    ]

    /// What the analysis is asked for.
    ///
    /// The profile is written in English, because it is a part of a
    /// prompt; the quotations stay in whatever language they were written
    /// in, because their language is part of what they show. They are
    /// chosen without code in them: they will travel into every full
    /// review from now on, in other repositories too, and a sentence from
    /// a private repository that names its classes has no business there.
    static let brief = """
        Below are the code reviews one person wrote, newest first: what each \
        review said about the pull request as a whole, and what it said at \
        the lines. Read them and write a profile another reviewer can follow \
        to review the way this person does.

        Use exactly these three headings and nothing else:

        Tone
        How they write: direct or asking, brief or thorough, formal or \
        plain, which language, how they open and close a remark, whether \
        they use Conventional Comments labels and which. A few sentences.

        Focus
        What they look for, most frequent first, each with a rough share of \
        their remarks in percent. Start from these where they apply -- \
        \(themes.joined(separator: ", ")) -- and name any other theme they \
        return to. One line each, saying what about it they care for.

        In their own words
        Three to five short sentences quoted exactly as they wrote them, in \
        the language they wrote them in, that show their tone best. Choose \
        sentences with no code, no identifiers, no file or class names, no \
        names of people, and nothing that says which project they are from.

        Answer with the profile and nothing else.
        """

    /// What the reviews come to as text, as far as the budget reaches,
    /// newest first -- and how many of them made it in.
    ///
    /// The oldest go first when there is too much. Sent whole otherwise,
    /// code and all, which is what was agreed: what a reviewer quotes back
    /// at an author is part of how they review.
    static func prompt(
        for reviews: [WrittenReview], budget: Int = ClaudeCode.budget
    ) -> (text: String, used: Int) {
        var parts = [brief, ""]
        var spent = 0
        var used = 0
        for review in reviews.sorted(by: { $0.submittedAt > $1.submittedAt }) {
            var block = "=== Review on \(review.repository)\n"
            let body = review.body.trimmingCharacters(in: .whitespacesAndNewlines)
            if !body.isEmpty { block += "About the whole:\n\(body)\n" }
            for comment in review.comments {
                let said = comment.trimmingCharacters(in: .whitespacesAndNewlines)
                if !said.isEmpty { block += "At a line:\n\(said)\n" }
            }
            guard spent + block.count <= budget else { break }
            spent += block.count
            used += 1
            parts.append(block)
        }
        return (parts.joined(separator: "\n"), used)
    }

    /// Has Claude Code read the reviews and write the profile.
    ///
    /// With no tools at all: everything it needs is in the prompt, and
    /// there is nothing on this machine for it to go and look at.
    public static func run(
        on reviews: [WrittenReview]
    ) async throws -> (profile: String, used: Int, cost: Double?) {
        guard let executable = ClaudeCode.executable() else { throw ClaudeCode.Failure.notInstalled }
        let (text, used) = prompt(for: reviews)
        guard used > 0 else {
            throw ClaudeCode.Failure.failed("There are no reviews with words in them to learn from.")
        }

        let room = FileManager.default.temporaryDirectory
            .appendingPathComponent("voice-\(UUID().uuidString)")
        try? FileManager.default.createDirectory(at: room, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: room) }

        let outcome = try await Shell.run(
            executable,
            [
                "-p",
                "--output-format", "json",
                "--restricted",
                "--tools", "",
                "--strict-mcp-config",
                "--disable-slash-commands",
            ],
            in: room,
            input: Data(text.utf8)
        )
        guard outcome.status == 0 else { throw ClaudeCode.Failure.failed(outcome.why) }
        let (answer, cost) = try ClaudeCode.answer(in: outcome.output)
        let profile = ClaudeCode.unfenced(answer).trimmingCharacters(in: .whitespacesAndNewlines)
        guard !profile.isEmpty else { throw ClaudeCode.Failure.unreadable }
        return (profile, used, cost)
    }

    /// The profile as it is added to a full review's prompt, after the
    /// brief, or nothing where there is none.
    static func addendum(_ profile: String) -> String? {
        let written = profile.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !written.isEmpty else { return nil }
        return """
            How the person you are reviewing for writes reviews, learned from \
            reviews they wrote. Write your remarks and the summary in this \
            voice and weigh what they look for. Where anything here disagrees \
            with the brief above, the brief wins.

            \(written)
            """
    }
}

/// Where learning somebody's voice stands, for the button that starts it.
public enum VoiceAnalysisState: Equatable, Sendable {
    case idle
    /// Collecting reviews, with how many with words in them so far.
    case fetching(Int)
    case reading
    case done(cost: Double?)
    case failed(String)

    public var isRunning: Bool {
        switch self {
        case .fetching, .reading: true
        default: false
        }
    }
}
