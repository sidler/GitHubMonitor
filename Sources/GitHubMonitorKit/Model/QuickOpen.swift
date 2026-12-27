import Foundation

/// Finding a file by a few letters of its name.
public enum QuickOpen {
    public static let most = 30

    /// The files that fit what was typed, best first.
    ///
    /// The letters have to come in order and need not be neighbours. A
    /// name that starts with them wins over one that holds them, and that
    /// over one they are scattered through.
    public static func matches(_ typed: String, in paths: [String], first: Set<String> = []) -> [String] {
        let wanted = typed.lowercased().filter { !$0.isWhitespace }
        guard !wanted.isEmpty else {
            return Array(paths.filter { first.isEmpty || first.contains($0) }.prefix(most))
        }
        return paths.enumerated()
            .compactMap { offset, path -> (score: Int, offset: Int, path: String)? in
                guard let score = score(wanted, path) else { return nil }
                // Changed files are what is being reviewed.
                return (score + (first.contains(path) ? 15 : 0), offset, path)
            }
            .sorted { ($1.score, $0.offset) < ($0.score, $1.offset) }
            .prefix(most)
            .map(\.path)
    }

    static func score(_ wanted: String, _ path: String) -> Int? {
        let whole = path.lowercased()
        let name = whole.split(separator: "/").last.map(String.init) ?? whole
        // Shorter names are the closer ones where all else is equal.
        let short = max(0, 20 - name.count / 4)
        if name == wanted || name.hasPrefix(wanted + ".") { return 200 + short }
        if name.hasPrefix(wanted) { return 160 + short }
        if name.contains(wanted) { return 120 + short }
        if initials(of: path).contains(wanted) { return 100 + short }
        if whole.contains(wanted) { return 80 + short }
        if isScattered(wanted, through: name) { return 40 + short }
        return isScattered(wanted, through: whole) ? short : nil
    }

    /// `ReviewThreadView.swift` by `rtv`.
    private static func initials(of path: String) -> String {
        let name = path.split(separator: "/").last ?? ""
        var result = ""
        var before: Character = "_"
        for letter in name {
            if letter.isUppercase && !before.isUppercase
                || letter.isLetter && !before.isLetter && !before.isNumber
            {
                result.append(letter)
            }
            before = letter
        }
        return result.lowercased()
    }

    private static func isScattered(_ wanted: String, through text: String) -> Bool {
        var rest = wanted[...]
        for letter in text where letter == rest.first {
            rest = rest.dropFirst()
        }
        return rest.isEmpty
    }
}
