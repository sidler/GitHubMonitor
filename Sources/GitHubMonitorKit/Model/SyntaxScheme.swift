import Foundation
import Observation

/// The colours code is painted in: a fixed set of schemes, each measured
/// against every ground the app draws code on, rather than colours anybody
/// can pick -- a picked colour can be one nobody can read on a removed line.
public enum SyntaxScheme: String, CaseIterable, Codable, Sendable {
    /// The system's hues at a weight that can be read. What the app always drew.
    case standard
    /// Close to GitHub's own, the colours a review in the browser is read in.
    case github
    /// Close to Xcode's default.
    case xcode
    /// Comments, strings and keywords set apart; everything else is text.
    case calm

    public var label: String {
        switch self {
        case .standard: "Standard"
        case .github: "GitHub"
        case .xcode: "Xcode"
        case .calm: "Calm"
        }
    }
}

/// The scheme being drawn, where a painted line can read it.
///
/// Observed, so that every line on screen paints itself again when the
/// setting changes: a line reads it in its body, and the settings write it.
@Observable
public final class SyntaxSchemeChoice: @unchecked Sendable {
    public static let shared = SyntaxSchemeChoice()
    public var scheme: SyntaxScheme = .standard
}
