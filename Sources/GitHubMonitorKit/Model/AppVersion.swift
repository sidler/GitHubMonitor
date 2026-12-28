import Foundation

/// The version of this app: the one running, and the one a release carries.
public enum AppVersion {
    /// What the bundle says it is. Nil outside a bundle, as in the tests,
    /// and then nothing is ever newer than it.
    public static let running =
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String

    /// The version a release's tag names, or nothing for a tag that is not
    /// one. Digits and dots only, so it can go into an address as it is.
    static func version(fromTag tag: String) -> String? {
        let version = tag.hasPrefix("v") ? String(tag.dropFirst()) : tag
        return numbers(in: version) == nil ? nil : version
    }

    /// Compared number by number: as text, 2.9.1 comes after 2.10.0.
    static func isNewer(_ candidate: String, than running: String) -> Bool {
        guard let new = numbers(in: candidate), let old = numbers(in: running) else { return false }
        for index in 0..<max(new.count, old.count) {
            let left = index < new.count ? new[index] : 0
            let right = index < old.count ? old[index] : 0
            if left != right { return left > right }
        }
        return false
    }

    static func releasePage(for version: String) -> URL {
        URL(string: "\(AboutPanel.repository)/releases/tag/v\(version)")!
    }

    /// `brew update` first: Homebrew refreshes its taps on its own only
    /// now and then, and until it has, an upgrade finds nothing to do.
    static let homebrewCommand = "brew update && brew upgrade --cask githubmonitor"

    private static func numbers(in version: String) -> [Int]? {
        let parts = version.split(separator: ".", omittingEmptySubsequences: false)
        let numbers = parts.compactMap { part in
            part.allSatisfy { $0.isASCII && $0.isNumber } ? Int(part) : nil
        }
        return numbers.count == parts.count ? numbers : nil
    }
}
