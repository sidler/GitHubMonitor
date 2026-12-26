import Foundation

/// Starts a program and waits for it without holding a thread hostage.
///
/// Running a program inline -- run, read both pipes to the end, wait --
/// is fine for a few seconds and wrong for a few minutes: it parks a
/// thread of the shared pool for as long as the program runs, and nothing
/// can stop it short of the program finishing. A full review reads a
/// whole codebase and a first clone can take minutes, so both have to be
/// cancellable, and cancelling has to end the program rather than merely
/// stop waiting for it.
enum Shell {
    struct Outcome: Sendable {
        let status: Int32
        let output: Data
        let complaints: Data

        /// What the program said on its way out, or a sentence saying it
        /// said nothing.
        var why: String {
            let said = String(decoding: complaints, as: UTF8.self)
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return said.isEmpty ? "It stopped without saying why (status \(status))." : said
        }
    }

    /// `Process` is not `Sendable`; this is the one handle the
    /// cancellation handler needs, and it only ever calls `terminate`.
    private final class Handle: @unchecked Sendable {
        let task = Process()
    }

    /// Runs it to the end, or until the calling task is cancelled.
    ///
    /// Both pipes are read at once. Reading one to its end before the
    /// other deadlocks as soon as the other fills its buffer -- git writes
    /// progress to stderr, Claude writes everything to stdout -- and the
    /// program then waits for a reader that is waiting for it.
    static func run(
        _ executable: URL,
        _ arguments: [String],
        in directory: URL? = nil,
        environment: [String: String]? = nil,
        input: Data? = nil,
        onLine: (@Sendable (String) -> Void)? = nil
    ) async throws -> Outcome {
        let handle = Handle()
        let task = handle.task
        task.executableURL = executable
        task.arguments = arguments
        if let directory { task.currentDirectoryURL = directory }
        if let environment { task.environment = environment }

        let writing = Pipe()
        let reading = Pipe()
        let complaints = Pipe()
        task.standardInput = input == nil ? FileHandle.nullDevice : writing
        task.standardOutput = reading
        task.standardError = complaints

        return try await withTaskCancellationHandler {
            try Task.checkCancellation()
            return try await withCheckedThrowingContinuation { continuation in
                DispatchQueue.global(qos: .userInitiated).async {
                    do {
                        try task.run()
                    } catch {
                        continuation.resume(throwing: error)
                        return
                    }
                    let group = DispatchGroup()
                    nonisolated(unsafe) var output = Data()
                    nonisolated(unsafe) var said = Data()
                    if let input {
                        // Beside the reading rather than before it: a
                        // program that answers before it has read all of
                        // a long prompt would otherwise wait for us while
                        // we wait for it.
                        group.enter()
                        DispatchQueue.global().async {
                            Self.write(input, to: writing.fileHandleForWriting)
                            group.leave()
                        }
                    }
                    group.enter()
                    DispatchQueue.global().async {
                        output = Self.read(reading.fileHandleForReading, onLine: onLine)
                        group.leave()
                    }
                    group.enter()
                    DispatchQueue.global().async {
                        said = complaints.fileHandleForReading.readDataToEndOfFile()
                        group.leave()
                    }
                    group.wait()
                    task.waitUntilExit()

                    continuation.resume(
                        returning: Outcome(
                            status: task.terminationStatus, output: output, complaints: said
                        )
                    )
                }
            }
        } onCancel: {
            if handle.task.isRunning { handle.task.terminate() }
        }
    }

    /// Hands the program its input, and shrugs where it is not wanted.
    ///
    /// A program that stops early -- not signed in, a flag it does not
    /// know -- closes its end while the prompt is still being written.
    /// Left alone that is a SIGPIPE, which ends this app rather than the
    /// program. What went wrong is in its status and on its stderr, so
    /// the failed write has nothing to add.
    private static func write(_ input: Data, to handle: FileHandle) {
        #if canImport(Darwin)
        _ = fcntl(handle.fileDescriptor, F_SETNOSIGPIPE, 1)
        #endif
        try? handle.write(contentsOf: input)
        try? handle.close()
    }

    /// Everything the program writes, and each line as it arrives where
    /// somebody wants to hear about it.
    ///
    /// Line by line only on request. A reading that takes minutes is worth
    /// watching while it happens; a git fetch is not, and reading its
    /// output in pieces would buy nothing.
    private static func read(
        _ handle: FileHandle, onLine: (@Sendable (String) -> Void)?
    ) -> Data {
        guard let onLine else { return handle.readDataToEndOfFile() }
        var everything = Data()
        var pending = Data()
        while true {
            let chunk = handle.availableData
            if chunk.isEmpty { break }
            everything.append(chunk)
            pending.append(chunk)
            while let end = pending.firstIndex(of: UInt8(ascii: "\n")) {
                onLine(String(decoding: pending[pending.startIndex..<end], as: UTF8.self))
                pending.removeSubrange(pending.startIndex...end)
            }
        }
        if !pending.isEmpty { onLine(String(decoding: pending, as: UTF8.self)) }
        return everything
    }

    /// Where a program is, looked for by name in the usual places and
    /// then along `PATH`.
    ///
    /// An app started from the Finder inherits a login shell's `PATH`
    /// only sometimes, so the Homebrew and system locations are looked
    /// at by name rather than hoped for.
    static func find(
        _ name: String, in places: [String],
        path: String? = ProcessInfo.processInfo.environment["PATH"]
    ) -> URL? {
        let fileManager = FileManager.default
        for place in places + (path?.components(separatedBy: ":") ?? []).map({ $0 + "/" + name }) {
            let expanded = NSString(string: place).expandingTildeInPath
            if fileManager.isExecutableFile(atPath: expanded) {
                return URL(fileURLWithPath: expanded)
            }
        }
        return nil
    }
}
