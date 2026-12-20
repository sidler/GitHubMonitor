import Foundation
import Testing
@testable import GitHubMonitorKit

@Suite("Syntax highlighting")
struct SyntaxHighlighterTests {
    private func kinds(_ source: String, _ language: CodeLanguage?) -> [CodeToken.Kind] {
        SyntaxHighlighter.tokens(source, language: language).map(\.kind)
    }

    private func text(_ source: String, _ language: CodeLanguage?, of kind: CodeToken.Kind) -> [String] {
        SyntaxHighlighter.tokens(source, language: language)
            .filter { $0.kind == kind }
            .map(\.text)
    }

    /// The one property worth guaranteeing: a scanner that loses a character
    /// has changed the code it was asked to display.
    @Test("The tokens always join back into the source", arguments: CodeLanguage.allCases)
    func lossless(language: CodeLanguage) {
        let samples = [
            "",
            "plain text",
            "<?php\n// a comment\n$x = 'quoted'; /* block */ return 42;\n",
            "const a = `back ${tick}`; // trailing\n",
            "{\"a\": 1, \"b\": [true, null]}\n",
            "key: 'value' # note\nlist:\n  - 1\n",
            "<root attr=\"v\"><!-- c --></root>\n",
            "/* unterminated",
            "it's an apostrophe, unpaired\n",
        ]
        for sample in samples {
            let rejoined = SyntaxHighlighter.tokens(sample, language: language).map(\.text).joined()
            #expect(rejoined == sample, "lost characters in \(language.rawValue): \(sample.debugDescription)")
        }
    }

    @Test("Without a language nothing is painted")
    func unknownLanguage() {
        #expect(kinds("class Foo {}", nil) == [.plain])
        #expect(SyntaxHighlighter.tokens("", language: .php).isEmpty)
    }

    @Test("PHP: keywords, strings, comments and numbers")
    func php() {
        let source = "public function run(): int { // start\n  $n = 42; return $n; }"
        #expect(text(source, .php, of: .keyword) == ["public", "function", "return"])
        // The newline is not part of the comment; it belongs to the flow.
        #expect(text(source, .php, of: .comment) == ["// start"])
        #expect(text(source, .php, of: .number) == ["42"])
    }

    /// A hash opens a comment in PHP too, and `#[Attribute]` is common in
    /// modern code -- so this is a place the scanner is knowingly rough.
    @Test("PHP: a hash comment runs to the end of the line")
    func phpHash() {
        #expect(text("# note\n$a = 1;", .php, of: .comment) == ["# note"])
    }

    @Test("JavaScript: template literals may span lines")
    func javascript() {
        let source = "const greeting = `hello\nworld`;\nlet n = 3.14;"
        #expect(text(source, .javascript, of: .string) == ["`hello\nworld`"])
        #expect(text(source, .javascript, of: .keyword) == ["const", "let"])
        #expect(text(source, .javascript, of: .number) == ["3.14"])
    }

    /// A digit inside a name is part of the name: `utf8` is not the number 8.
    @Test("A digit inside an identifier is not a number")
    func digitsInNames() {
        #expect(text("$charset = utf8mb4;", .php, of: .number).isEmpty)
        #expect(text("const x2 = 7;", .javascript, of: .number) == ["7"])
    }

    @Test("JSON: only double quotes, and the three literals")
    func json() {
        let source = "{\"name\": \"it's fine\", \"ok\": true, \"n\": 12}"
        // A name before a colon is not a value: an object reads as names
        // and values rather than as a column of red.
        #expect(text(source, .json, of: .type) == ["\"name\"", "\"ok\"", "\"n\""])
        #expect(text(source, .json, of: .string) == ["\"it's fine\""])
        #expect(text(source, .json, of: .keyword) == ["true"])
        #expect(text(source, .json, of: .number) == ["12"])
    }

    @Test("YAML: a hash comment and unquoted keywords")
    func yaml() {
        let source = "enabled: true # on purpose\nname: plain"
        #expect(text(source, .yaml, of: .keyword) == ["true"])
        #expect(text(source, .yaml, of: .comment) == ["# on purpose"])
    }

    @Test("XML: tag names carry the structure, and comments are comments")
    func xml() {
        let source = "<config name=\"a\"><!-- why --></config>"
        #expect(text(source, .xml, of: .tag) == ["<config", "</config"])
        #expect(text(source, .xml, of: .string) == ["\"a\""])
        #expect(text(source, .xml, of: .comment) == ["<!-- why -->"])
    }

    /// An apostrophe in prose must not swallow the rest of the file.
    @Test("A quote that never closes on its line is not a string")
    func unpairedQuote() {
        #expect(text("// it's fine\n$a = 1;", .php, of: .string).isEmpty)
    }

    @Test("A block comment left open still reads as a comment")
    func unterminatedBlock() {
        #expect(text("/* cut off", .php, of: .comment) == ["/* cut off"])
    }

    /// `and`, `for` and `use` are PHP keywords and ordinary English both,
    /// and a docblock is full of the second kind. Painted as the first
    /// they turn a sentence into a row of purple words.
    @Test("Prose inside a line comment is not code")
    func proseInLineComment() {
        let line = "// Moves it and clears what the previous version has, for both forms"
        #expect(kinds(line, .php) == [.comment])
    }

    @Test("Prose inside a block comment is not code")
    func proseInBlockComment() {
        let line = "/* the scale values stay for both versions */ return 1;"
        #expect(
            text(line, .php, of: .comment) == ["/* the scale values stay for both versions */"]
        )
        // Only the code after it is code.
        #expect(text(line, .php, of: .keyword) == ["return"])
    }

    /// A diff is painted a line at a time, so the second line of a docblock
    /// arrives with nothing around it: prose, read as PHP. The carry is
    /// what the line before it has to say.
    @Test("A block comment stays a comment on every line it covers")
    func blockCommentAcrossLines() {
        let lines = [
            "/**",
            " * Moves the BIA and clears what only the previous version has, so",
            " * nothing stays that its form no longer shows. The values are the",
            " * same for both versions of a project.",
            " */",
            "public function move(): void",
        ]
        var isOpen = false
        var painted: [[CodeToken.Kind]] = []
        for line in lines {
            let read = SyntaxHighlighter.read(line, language: .php, insideComment: isOpen)
            painted.append(read.tokens.map(\.kind))
            isOpen = read.insideComment
        }

        #expect(painted.dropLast().allSatisfy { $0 == [.comment] })
        // The comment ends where it says it does, and the code under it is
        // code again.
        #expect(!isOpen)
        #expect(painted.last?.contains(.keyword) == true)
    }

    @Test("An empty line in the middle of a block comment is still in it")
    func emptyLineInsideComment() {
        let read = SyntaxHighlighter.read("", language: .php, insideComment: true)
        #expect(read.tokens.isEmpty)
        #expect(read.insideComment)
    }

    /// A line comment ends with its line, whatever it says.
    @Test("A line comment carries nothing to the next line")
    func lineCommentCarriesNothing() {
        #expect(!SyntaxHighlighter.read("// a /* thing", language: .php).insideComment)
    }

    /// The slashes in a URL are a URL. Read as a comment they turned the
    /// rest of the line grey.
    @Test("A slash-slash inside a string does not open a comment")
    func slashesInsideString() {
        let line = "$url = \"https://example.com\"; // the real comment"
        #expect(text(line, .php, of: .string) == ["\"https://example.com\""])
        #expect(text(line, .php, of: .comment) == ["// the real comment"])
    }

    /// The counterpart of the test above it: `#` opens a comment in PHP,
    /// `#[` opens an attribute, and an attribute is worth seeing.
    @Test("A hash inside a PHP attribute is not a comment")
    func hashInsideAttribute() {
        let line = "#[TableColumn(name: 'title')] private string $title;"
        #expect(text(line, .php, of: .comment).isEmpty)
        #expect(text(line, .php, of: .function) == ["TableColumn"])
        #expect(text(line, .php, of: .variable) == ["$title"])
    }

    @Test("Languages are recognised from a fence and from a file name")
    func naming() {
        #expect(CodeLanguage.named("php") == .php)
        #expect(CodeLanguage.named("PHP") == .php)
        #expect(CodeLanguage.named("ts") == .typescript)
        #expect(CodeLanguage.named("yml") == .yaml)
        #expect(CodeLanguage.named("html") == .html)
        #expect(CodeLanguage.named("twig") == .twig)
        #expect(CodeLanguage.named("svg") == .xml)
        #expect(CodeLanguage.named("rs") == .rust)
        #expect(CodeLanguage.named("py") == .python)
        // A fence can carry more than the language.
        #expect(CodeLanguage.named("php title=Example.php") == .php)
        #expect(CodeLanguage.named("") == nil)
        #expect(CodeLanguage.named(nil) == nil)
        #expect(CodeLanguage.named("brainfuck") == nil)

        #expect(CodeLanguage.forFile("src/Module/Thing.php") == .php)
        #expect(CodeLanguage.forFile("composer.json") == .json)
        #expect(CodeLanguage.forFile(".gitlab-ci.yml") == .yaml)
        // A Makefile and a Dockerfile each have a syntax of their own,
        // and painting them as something else paints the wrong words.
        #expect(CodeLanguage.forFile("Makefile") == nil)
        #expect(CodeLanguage.forFile("Dockerfile") == nil)
        #expect(CodeLanguage.forFile("deploy.sh") == .shell)
        #expect(CodeLanguage.forFile("app/Http/Kernel.php") == .php)
        #expect(CodeLanguage.forFile("templates/page.html.twig") == .twig)
    }
}

@Suite("Telling types from the words that direct the flow")
struct CodeTypeTests {
    private func kinds(_ source: String, _ language: CodeLanguage) -> [(String, CodeToken.Kind)] {
        SyntaxHighlighter.tokens(source, language: language).map { ($0.text, $0.kind) }
    }

    /// The line a reader most wants to read is a signature, and it is
    /// mostly types. One colour over the whole of it says nothing.
    @Test("A PHP signature is words and types, not one colour")
    func phpSignature() {
        let found = kinds("public function matches(array $row): bool", .php)
        #expect(found.contains { $0.0 == "public" && $0.1 == .keyword })
        #expect(found.contains { $0.0 == "function" && $0.1 == .keyword })
        #expect(found.contains { $0.0 == "array" && $0.1 == .type })
        #expect(found.contains { $0.0 == "bool" && $0.1 == .type })
    }

    @Test("A TypeScript signature too")
    func typescriptSignature() {
        let found = kinds("async function load(id: string): Promise<number> {", .typescript)
        #expect(found.contains { $0.0 == "async" && $0.1 == .keyword })
        #expect(found.contains { $0.0 == "string" && $0.1 == .type })
        #expect(found.contains { $0.0 == "Promise" && $0.1 == .type })
        #expect(found.contains { $0.0 == "number" && $0.1 == .type })
    }

    /// Matched as written: `String` is not `string` outside PHP, and
    /// lower-casing first would paint a variable called `Record` as a type
    /// in a language where it is not one.
    @Test("Types are matched as written, keywords however they are cased")
    func casing() {
        #expect(kinds("Promise", .typescript).first?.1 == .type)
        #expect(kinds("promise", .typescript).first?.1 == .plain)
        // PHP's keywords are case-insensitive and its types are written
        // lower case, so both still land.
        #expect(kinds("RETURN", .php).first?.1 == .keyword)
        #expect(kinds("int", .php).first?.1 == .type)
    }

    /// The words added in this pass, which were drawn plainly before.
    @Test(
        "Words that used to go unpainted are painted now",
        arguments: [
            ("require_once", CodeLanguage.php), ("isset", .php), ("endforeach", .php),
            ("satisfies", .typescript), ("keyof", .typescript), ("override", .typescript),
            ("inherit", .css), ("container", .css),
        ]
    )
    func newlyKnown(word: String, language: CodeLanguage) {
        let kind = kinds(word, language).first?.1
        #expect(kind == .keyword || kind == .type)
    }

    /// The one property every language's tests pin down: nothing is lost.
    @Test("A line with types in it still joins back into itself")
    func losesNothing() {
        for line in [
            "public function matches(array $row): bool",
            "function load(id: string): Promise<number>",
            "    $total = (int) $row['count'];",
        ] {
            for language in [CodeLanguage.php, .typescript] {
                let joined = SyntaxHighlighter.tokens(line, language: language)
                    .map(\.text).joined()
                #expect(joined == line)
            }
        }
    }
}


/// What the highlighter learned to see beyond keywords.
@Suite("Names, not only words")
struct SyntaxNameTests {
    private func text(
        _ source: String, _ language: CodeLanguage, of kind: CodeToken.Kind
    ) -> [String] {
        SyntaxHighlighter.tokens(source, language: language)
            .filter { $0.kind == kind }
            .map(\.text)
    }

    /// The line this started from. PHP marks every variable with a `$`,
    /// which is exactly the word a reader follows down a diff.
    @Test("PHP: the variables and the calls are told apart")
    func phpVariables() {
        let line = "$this->assertSame($expected[0], $actual->total(0));"
        #expect(text(line, .php, of: .variable) == ["$this", "$expected", "$actual"])
        #expect(text(line, .php, of: .function) == ["assertSame", "total"])
    }

    @Test("PHP: a lone dollar is punctuation, not a variable")
    func lonelyDollar() {
        #expect(text("preg_match('/x$/', $s);", .php, of: .variable) == ["$s"])
    }

    /// `#` opens a comment in PHP, but `#[` opens an attribute -- and read
    /// as a comment it turned the whole declaration under it grey.
    @Test("PHP: an attribute is not a comment")
    func attributeNotComment() {
        let line = "#[Route('/x')] public function show(): void"
        #expect(text(line, .php, of: .comment).isEmpty)
        #expect(text(line, .php, of: .keyword).contains("function"))
    }

    @Test("The shell marks its variables the same way, braces and all")
    func shellVariables() {
        #expect(
            text("echo \"${HOME}/$USER\"", .shell, of: .string) == ["\"${HOME}/$USER\""]
        )
        #expect(text("cp $src ${dest}/x", .shell, of: .variable) == ["$src", "${dest}"])
    }

    @Test("A name before a bracket is a call, in any language that has them")
    func calls() {
        #expect(text("const x = compute(1);", .typescript, of: .function) == ["compute"])
        #expect(text("err := doThing(ctx)", .go, of: .function) == ["doThing"])
        // A keyword keeps its own colour, bracket or not.
        #expect(text("if (ok) {", .typescript, of: .function).isEmpty)
    }

    @Test("Annotations and decorators are names worth seeing")
    func annotations() {
        #expect(text("@Override\npublic void run() {}", .java, of: .type).contains("@Override"))
        #expect(text("@property\ndef name(self):", .python, of: .type).contains("@property"))
    }

    @Test("HTML: tags and attribute names are drawn apart")
    func html() {
        let line = "<a href=\"/x\" class=\"btn\">Go</a>"
        // The name with its bracket; the `>` that ends it is punctuation.
        #expect(text(line, .html, of: .tag) == ["<a", "</a"])
        #expect(text(line, .html, of: .type) == ["href", "class"])
        #expect(text(line, .html, of: .string) == ["\"/x\"", "\"btn\""])
    }

    @Test("Twig: the braces it speaks through, and the words inside them")
    func twig() {
        let line = "{% if user.isAdmin %}{{ user.name }}{% endif %}"
        #expect(text(line, .twig, of: .keyword) == ["{%", "if", "%}", "{{", "}}", "{%", "endif", "%}"])
    }

    @Test("Twig: its comment is its own, and runs across lines")
    func twigComment() {
        #expect(text("{# a note\nover two lines #}x", .twig, of: .comment) == ["{# a note\nover two lines #}"])
    }

    /// Every language, not only the five asked for by name.
    @Test("The top of the list is covered", arguments: [
        CodeLanguage.python, .java, .csharp, .cpp, .go, .rust, .swift, .kotlin, .ruby, .sql,
    ])
    func keywordsExist(language: CodeLanguage) {
        #expect(!language.keywords.isEmpty)
        #expect(!language.types.isEmpty)
    }

    @Test("Class names are types by their case, and a constructor names one too")
    func typesByCase() {
        let line = "final class Handler implements HandlerInterface { public function f(?Model $m): Result { return new DateTimeImmutable(); } }"
        #expect(text(line, .php, of: .type) == ["Handler", "HandlerInterface", "Model", "Result", "DateTimeImmutable"])
        // A call keeps its colour; Go's capitals mark what is exported, not types.
        #expect(text("$x->Run()", .php, of: .function) == ["Run"])
        #expect(text("var s Server", .go, of: .type).isEmpty)
    }

    @Test("Constants take the colour of a value; single capitals and SQL's keywords do not")
    func constantsByCase() {
        #expect(text("self::TABLE . __CLASS__ . MAX_SIZE_2 . I", .php, of: .number) == ["TABLE", "__CLASS__", "MAX_SIZE_2"])
        #expect(text("SELECT ID FROM T", .sql, of: .number).isEmpty)
    }

    @Test("A keyword spelt with capitals is found as it is spelt")
    func mixedCaseKeywords() {
        #expect(text("x = NaN ?? Infinity", .javascript, of: .keyword) == ["NaN", "Infinity"])
    }
}
