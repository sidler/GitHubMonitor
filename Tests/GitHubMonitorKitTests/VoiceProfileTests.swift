import Foundation
import Testing

@testable import GitHubMonitorKit

/// Learning how somebody reviews from the reviews they wrote.
@Suite("Learning a reviewer's voice")
struct VoiceProfileTests {
    // MARK: - Reading the reviews

    private func pullRequest(_ repository: String, _ reviews: [String]) -> String {
        #"{"repository":{"nameWithOwner":"\#(repository)"},"reviews":{"nodes":[\#(reviews.joined(separator: ","))]}}"#
    }

    private func review(_ date: String?, body: String = "", comments: [String] = []) -> String {
        let when = date.map { #""\#($0)""# } ?? "null"
        let lines = comments.map { #"{"body":"\#($0)"}"# }.joined(separator: ",")
        return #"{"submittedAt":\#(when),"body":"\#(body)","comments":{"nodes":[\#(lines)]}}"#
    }

    private func payload(_ pulls: [String], next: String?) -> Data {
        let cursor = next.map { #""\#($0)""# } ?? "null"
        return Data(#"""
            {"data":{"rateLimit":{"remaining":4000,"cost":1},"search":{"pageInfo":{"hasNextPage":\#(next != nil),"endCursor":\#(cursor)},"nodes":[\#(pulls.joined(separator: ","))]}}}
            """#.utf8)
    }

    /// An approval with nothing written and a review never sent are not
    /// reviews to learn from; the rest come through with their lines.
    @Test("Silent approvals and unsent reviews are left out")
    func reads() throws {
        let data = payload([
            pullRequest("octo/app", [
                review("2026-12-01T10:00:00Z"),
                review(nil, body: "pending"),
                review("2026-12-02T10:00:00Z", body: "Why here?", comments: ["Name it plainly."]),
            ]),
        ], next: nil)
        let object = try JSONSerialization.jsonObject(with: data) as! [String: Any]
        let page = ReviewHistoryQuery.page(from: object["data"] as! [String: Any])
        #expect(page.items.count == 2)
        let written = page.items.filter(\.hasText)
        #expect(written.count == 1)
        #expect(written.first?.repository == "octo/app")
        #expect(written.first?.comments == ["Name it plainly."])
    }

    /// Read page after page until enough reviews with words in them are
    /// found, and no further -- then newest first.
    @Test("Pages are read until enough reviews say something, newest first")
    func collects() async throws {
        let first = payload([
            pullRequest("octo/app", [
                review("2026-11-01T10:00:00Z", body: "older"),
                review("2026-12-10T10:00:00Z"),
            ]),
        ], next: "page2")
        let second = payload([
            pullRequest("octo/lib", [
                review("2026-12-05T10:00:00Z", comments: ["newest"]),
                review("2026-10-01T10:00:00Z", body: "oldest"),
            ]),
        ], next: "page3")
        let stub = StubGitHub.answering([
            StubGitHub.Answer(body: first), StubGitHub.Answer(body: second),
        ])
        let service = GitHubService(token: "token", session: stub.session)

        let found = try await service.writtenReviews(by: "me", wanted: 2)
        // Two with words after the second page: the third is never asked for.
        #expect(stub.sent.count == 2)
        #expect(found.map { $0.body.isEmpty ? $0.comments[0] : $0.body } == ["newest", "older"])
    }

    // MARK: - Asking for the profile

    private func written(_ body: String, daysAgo: Double) -> WrittenReview {
        WrittenReview(
            repository: "octo/app",
            submittedAt: Date(timeIntervalSince1970: 1_000_000_000 - daysAgo * 86_400),
            body: body, comments: []
        )
    }

    @Test("The reviews go in newest first, after the instructions")
    func prompt() {
        let (text, used) = VoiceProfile.prompt(for: [
            written("the old one", daysAgo: 30), written("the new one", daysAgo: 1),
        ])
        #expect(used == 2)
        #expect(text.hasPrefix(VoiceProfile.brief))
        let new = text.range(of: "the new one")!.lowerBound
        let old = text.range(of: "the old one")!.lowerBound
        #expect(new < old)
        // The three headings the profile is read back by.
        for heading in ["Tone", "Focus", "In their own words"] {
            #expect(VoiceProfile.brief.contains("\n\(heading)\n"))
        }
        #expect(VoiceProfile.brief.contains("architecture"))
    }

    /// Too much, and the oldest give way -- and the count says how many
    /// were really read, which is what Settings shows beside the profile.
    @Test("Past the budget the oldest are left out, and counted out")
    func budget() {
        let reviews = (0..<10).map {
            written(String(repeating: "x", count: 100) + " #\($0)", daysAgo: Double($0))
        }
        let (text, used) = VoiceProfile.prompt(for: reviews, budget: 350)
        #expect(used < 10)
        #expect(text.contains("#0"))
        #expect(!text.contains("#9"))
    }

    // MARK: - Using it

    /// After the brief, saying the brief wins -- and nothing at all where
    /// no voice has been learned.
    @Test("The voice follows the brief and gives way to it")
    func addendum() {
        let files = [ChangedFile(
            path: "a.php", additions: 1, deletions: 0, change: .modified, patch: "@@ -1 +1 @@\n+x\n"
        )]
        let with = FullReview.prompt(for: files, brief: "BRIEF", voice: "Tone\nBlunt.")
        let brief = with.range(of: "BRIEF")!.lowerBound
        let voice = with.range(of: "Blunt.")!.lowerBound
        let shape = with.range(of: "Answer with JSON")!.lowerBound
        #expect(brief < voice && voice < shape)
        #expect(with.contains("the brief wins"))

        let without = FullReview.prompt(for: files, brief: "BRIEF", voice: "  \n")
        #expect(!without.contains("the brief wins"))
        #expect(VoiceProfile.addendum("") == nil)
    }
}
