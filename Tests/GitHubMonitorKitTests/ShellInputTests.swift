import Foundation
import Testing

@testable import GitHubMonitorKit

@Suite("Handing a program its input")
struct ShellInputTests {
    private let shell = URL(fileURLWithPath: "/bin/sh")

    /// The whole of a review's material goes to a program that may refuse
    /// it before reading a word. That used to end the app.
    @Test("A program that stops without reading its input is an answer, not a crash")
    func refusesInput() async throws {
        let outcome = try await Shell.run(
            shell, ["-c", "exit 3"], input: Data(repeating: 97, count: 600_000)
        )
        #expect(outcome.status == 3)
    }

    @Test("A long input arrives whole")
    func longInput() async throws {
        let outcome = try await Shell.run(
            shell, ["-c", "wc -c"], input: Data(repeating: 97, count: 600_000)
        )
        let counted = String(decoding: outcome.output, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        #expect(counted == "600000")
    }
}
