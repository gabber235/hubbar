import Foundation

/// How one try of a source went: whether it answered, in words for the person.
public struct SourceCheck: Equatable, Sendable {
    public var ok: Bool
    public var words: String

    public init(ok: Bool, words: String) {
        self.ok = ok
        self.words = words
    }

    /// Reads `source` once, just as polling does, with the settings and secrets given. Nothing is
    /// saved or kept.
    public static func run(_ source: SourceConfig, secrets: [String: String], access: SourceAccess = SourceAccess(), now: Date = Date()) async -> SourceCheck {
        guard let kind = SourceKinds.adapter(for: source.kind) else {
            return SourceCheck(ok: false, words: "hubbar can't test this kind of source.")
        }
        do {
            let snapshot = try await kind.init(source: source, secrets: secrets, access: access).read(now: now)
            return SourceCheck(ok: true, words: kind.connectedWords(snapshot))
        } catch {
            return SourceCheck(ok: false, words: SourceProblem.describe(error, source: source))
        }
    }
}

extension Int {
    /// The number with its word: "1 account", "3 accounts".
    func counted(_ word: String) -> String {
        "\(self) \(word)\(self == 1 ? "" : "s")"
    }
}

/// How long ago a moment was, in short words: "just now", "4 min ago", "2 h ago", "3 days ago".
public func ageWords(since moment: Date, now: Date) -> String {
    let seconds = max(0, now.timeIntervalSince(moment))
    switch seconds {
    case ..<60: return "just now"
    case ..<3600: return "\(Int(seconds / 60)) min ago"
    case ..<172_800: return "\(Int(seconds / 3600)) h ago"
    default: return "\(Int(seconds / 86400)) days ago"
    }
}
