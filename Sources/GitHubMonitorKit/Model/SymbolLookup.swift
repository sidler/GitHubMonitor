import Foundation

/// Names in code: which one is under the pointer, and which lines of a
/// repository say what it is.
///
/// By the look of a line and not by a compiler. It reads every language
/// the app colours and needs no build, and it can be wrong: two classes
/// with a method of the same name are two answers.
public enum SymbolLookup {
    /// The most lines looked through for one name.
    public static let mostMatches = 500

    /// One line naming the symbol.
    public struct Mention: Identifiable, Hashable, Sendable {
        public let path: String
        public let line: Int
        public let text: String

        public var id: String { "\(path):\(line)" }

        public init(path: String, line: Int, text: String) {
            self.path = path
            self.line = line
            self.text = text
        }
    }

    public struct Answer: Equatable, Sendable {
        public let definitions: [Mention]
        public let usages: [Mention]
        /// Whether there were more than were looked through.
        public let more: Bool

        public init(definitions: [Mention], usages: [Mention], more: Bool) {
            self.definitions = definitions
            self.usages = usages
            self.more = more
        }
    }

    private static func isPart(_ character: Character) -> Bool {
        character == "_" || character.isLetter || character.isNumber
    }

    /// The name at a character of a line, without the `$` PHP puts before it.
    public static func name(in line: String, at offset: Int) -> String? {
        let letters = Array(line)
        guard letters.indices.contains(offset) else { return nil }
        var start = offset
        // On the dollar is on the name.
        if letters[start] == "$", start + 1 < letters.count { start += 1 }
        guard isPart(letters[start]) else { return nil }
        var end = start
        while start > 0, isPart(letters[start - 1]) { start -= 1 }
        while end + 1 < letters.count, isPart(letters[end + 1]) { end += 1 }
        return name(from: String(letters[start...end]))
    }

    /// The name in what somebody selected, or nil where it is not one.
    public static func name(from selected: String) -> String? {
        var name = selected.trimmingCharacters(in: .whitespacesAndNewlines)
        while let first = name.first, "$@#&".contains(first) { name.removeFirst() }
        guard name.count >= 2, name.count <= 200, name.allSatisfy(isPart),
            name.first?.isNumber == false
        else { return nil }
        return name
    }

    /// Whether this line is where `name` is declared.
    public static func declares(_ name: String, in line: String, of language: CodeLanguage? = nil) -> Bool {
        let text = line.trimmingCharacters(in: .whitespaces)
        guard !["//", "#", "*", "/*", "--", "<!--"].contains(where: text.hasPrefix) else { return false }
        let words = NSRegularExpression.escapedPattern(for: name)
        var asked = patterns
        // A body in brackets after a call is a closure in Swift or Kotlin,
        // and a method only where a class is written this way.
        if language == .javascript || language == .typescript { asked.append(classMethod) }
        // Constants of the languages that have no word for one.
        if name == name.uppercased() { asked.append("^NAME\\s*=(?!=)") }
        return asked.contains { pattern in
            text.range(
                of: pattern.replacingOccurrences(of: "NAME", with: words), options: .regularExpression
            ) != nil
        }
    }

    private static let patterns: [String] = {
        let modifiers = "(?:(?:public|private|protected|internal|fileprivate|open|static|final|abstract|override"
            + "|async|export|default|virtual|inline|const|readonly|mutating|nonisolated|pub(?:\\([a-z]+\\))?"
            + "|unsafe|extern|synchronized|native|sealed|data|suspend|declare|partial)\\s+)"
        return [
            // Said in so many words.
            "(?:^|[\\s(;{])(?:func|function\\*?|fn|def|fun|sub|proc|class|struct|enum|interface|trait|protocol"
                + "|actor|record|object|module|namespace|type|typealias|typedef|macro|extension|impl|union"
                + "|associatedtype|const|let|var|val|define)\\s+&?\\$?(?:\\([^)]*\\)\\s*)?NAME\\b",
            "^(?:indirect\\s+)?case\\s+NAME\\b(?!\\s*[:.])",
            // A method or a field after its modifiers and its type.
            "^\(modifiers)+(?:[\\w\\\\<>\\[\\],.?|*&:]+\\s+){0,3}[*&]?\\$?NAME\\b\\s*(?:[(=;:<{,]|$)",
            // A type, a name, and a body opening on the same line.
            "^(?!return\\b|new\\b|else\\b|throw\\b|await\\b|yield\\b|if\\b|while\\b|for\\b|switch\\b"
                + "|try\\b|guard\\b|elseif\\b|elif\\b|do\\b|case\\b|in\\b|echo\\b)"
                + "[A-Za-z_][\\w<>\\[\\],.*&:]*\\s+[*&]?NAME\\s*\\([^;]*\\)\\s*(?:const\\s*)?\\{\\s*$",
            // A function kept under a name.
            "^(?:self\\.|this\\.|exports\\.)?NAME\\s*[:=]\\s*(?:async\\s*)?(?:function\\b|\\([^)]*\\)\\s*(?::[^=]+)?=>|\\w+\\s*=>)",
        ]
    }()

    private static let classMethod =
        "^(?:async\\s+|get\\s+|set\\s+|\\*\\s*)?NAME\\s*\\([^;]*\\)\\s*(?::\\s*[^{=]+)?\\{\\s*$"

    /// Sorts what was found into where the name is declared and where it is
    /// used, nearest first: the file being read, its folder, its kind.
    public static func answer(
        _ name: String, in found: [Mention], more: Bool, from path: String
    ) -> Answer {
        let language = CodeLanguage.forFile(path)
        let folder = path.split(separator: "/").dropLast().joined(separator: "/")
        func distance(_ mention: Mention) -> Int {
            if mention.path == path { return 0 }
            if CodeLanguage.forFile(mention.path) != language { return 3 }
            return mention.path.split(separator: "/").dropLast().joined(separator: "/") == folder ? 1 : 2
        }
        let ordered = found.enumerated().sorted {
            let (one, other) = (distance($0.element), distance($1.element))
            return one == other ? $0.offset < $1.offset : one < other
        }.map(\.element)
        let definitions = ordered.filter {
            // Prose and data name things without declaring them.
            guard let language = CodeLanguage.forFile($0.path) else { return false }
            return declares(name, in: $0.text, of: language)
        }
        let declared = Set(definitions.map(\.id))
        return Answer(
            definitions: definitions, usages: ordered.filter { !declared.contains($0.id) }, more: more
        )
    }
}
