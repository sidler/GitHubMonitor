import AppKit
import UniformTypeIdentifiers

/// Opens a line of the person's own checkout in their editor.
@MainActor
enum EditorOpener {
    /// Answers with why it could not be opened, or nil.
    static func open(_ path: String, line: Int, of repository: String, settings: Settings) -> String? {
        do {
            let file = try LocalCheckouts.file(path, of: repository, under: settings.checkoutsRoot)
            let editor = settings.editor
            if editor == .xcode {
                let command = Process()
                command.executableURL = URL(fileURLWithPath: "/usr/bin/xed")
                command.arguments = ["--line", String(line), file.path]
                try command.run()
                return nil
            }
            guard let address = editor.address(of: file, line: line) else {
                // With whatever opens plain text, and not with whatever the
                // file asks for: a script handed to its own app is run.
                guard let app = NSWorkspace.shared.urlForApplication(toOpen: .plainText) else {
                    return "No app on this Mac opens text files."
                }
                NSWorkspace.shared.open(
                    [file], withApplicationAt: app, configuration: NSWorkspace.OpenConfiguration()
                )
                return nil
            }
            return NSWorkspace.shared.open(address)
                ? nil : "\(editor.label) could not be opened. Is it installed?"
        } catch {
            return error.localizedDescription
        }
    }
}
