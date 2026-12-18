import Foundation

/// One remark a reading proposes.
///
/// Not a `DraftComment` yet: it has no identity and no place in a review
/// until somebody's draft takes it, and a reading that proposes a line
/// the diff does not have should be dropped rather than stored.
public struct ProposedRemark: Hashable, Sendable {
    public let path: String
    /// A line on the new side of the diff, which is the only side a
    /// reading is asked to speak about -- a remark on a removed line is
    /// about code that is going away.
    public let line: Int
    /// One of the Conventional Comments words, where one was offered.
    /// Put on the body as a badge, so a proposed remark reads the way a
    /// written one does.
    public let label: String?
    public let body: String

    /// The remark with its word written as a badge, which is how every
    /// other remark in this app wears one.
    public var badged: String {
        guard let label, ConventionalComment.label(named: label) != nil else { return body }
        return ConventionalComment.applying(label: label, to: body).text
    }
}

/// Claude Code on this machine: finding it, handing it a diff, and
/// reading back what it says.
///
/// Claude Code rather than the Anthropic API directly, because that is
/// what the people who would use this already have: their own sign-in,
/// their own bill, their own model choice. The app holds no key of its
/// own and sends nothing anywhere -- it starts a program the user
/// installed and reads back what it says. What it says is proposed,
/// never sent: it lands in the draft beside anything typed by hand.
///
/// What the full review asks is in `FullReview`; this is what any
/// reading needs whatever it asks. It was the first pass's own until
/// the first pass went, and kept because the full review stands on it.
public enum ClaudeCode {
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
                "Claude Code's answer did not come back as a list of remarks."
            }
        }
    }

    /// At most this many remarks are asked for.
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
        Shell.find("claude", in: places, path: path)
    }

    public static let known = [
        "/opt/homebrew/bin/claude",
        "/usr/local/bin/claude",
        "~/.local/bin/claude",
        "~/.claude/local/claude",
    ]

    // MARK: - What it is handed

    /// Each file's patch under its name, as far as the budget reaches,
    /// and a line naming whatever was left out.
    ///
    /// The diff goes in the prompt so the reading knows what changed
    /// before it goes and reads the code around it.
    static func patches(of files: [ChangedFile], budget: Int = budget) -> [String] {
        var parts: [String] = []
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
        return parts
    }

    // MARK: - What comes back

    /// The model's own text out of the CLI's envelope, and what the run
    /// cost where the envelope says.
    ///
    /// Two layers, because there are two: the CLI's own envelope, which
    /// says whether the run worked, and inside its `result` string the
    /// answer itself. The answer is asked for as bare JSON and arrives
    /// that way most of the time; a fence around it is common enough to
    /// be worth stepping over rather than failing on -- see `unfenced`.
    static func answer(in output: Data) throws -> (text: String, cost: Double?) {
        guard
            let envelope = try? JSONSerialization.jsonObject(with: output) as? [String: Any]
        else { throw Failure.unreadable }

        if envelope["is_error"] as? Bool == true {
            throw Failure.failed(envelope["result"] as? String ?? "The reading failed.")
        }
        guard let answer = envelope["result"] as? String else { throw Failure.unreadable }
        return (answer, envelope["total_cost_usd"] as? Double)
    }

    /// The remarks out of the answer's list, as many as were asked for
    /// and only on lines the diff carries.
    static func remarks(
        from found: [[String: Any]], most: Int, lines: (String) -> Set<Int>
    ) -> [ProposedRemark] {
        found.prefix(most).compactMap { item in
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
}
