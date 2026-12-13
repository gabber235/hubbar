import Foundation

/// How one try of a source went: whether it answered, in words for the person.
public struct SourceCheck: Equatable, Sendable {
    public var ok: Bool
    public var words: String

    public init(ok: Bool, words: String) {
        self.ok = ok
        self.words = words
    }

    /// Tries `source` once, as it is set in the editor, with `secret` as its key or token.
    /// Nothing is saved or kept.
    public static func run(
        _ source: SourceConfig,
        secret: String?,
        session: URLSession = .shared,
        runCommand: @escaping AntigravityCLI.CommandRunner = AntigravityCLI.runProcess
    ) async -> SourceCheck {
        do {
            switch source.kind {
            case .cliProxy:
                guard let url = source.url else { return missingAddress(source) }
                guard let secret, !secret.isEmpty else {
                    return SourceCheck(ok: false, words: "No management key yet. Paste it in the editor.")
                }
                let snapshot = try await HubClient(api: HubAPI(baseURL: url, managementKey: secret), session: session).snapshot()
                return SourceCheck(ok: true, words: "Connected. \(count(snapshot.accounts.count, "account")).")
            case .machine:
                guard let url = source.url else { return missingAddress(source) }
                let snapshot = try await MachineClient(baseURL: url, token: secret, session: session).snapshot()
                return SourceCheck(ok: true, words: "Connected to \(snapshot.hostname): \(count(snapshot.cpuCores, "core")), \(count(snapshot.disks.count, "disk")).")
            case .cloudCredits:
                let snapshot = try await CreditClient(source: source, apiKey: secret, session: session).fetch()
                let left = snapshot.remainingDollars.map { String(format: " $%.2f left.", $0) } ?? ""
                return SourceCheck(ok: true, words: "Connected.\(left)")
            case .antigravity:
                let snapshot = try await AntigravityCLI(sourceID: source.id, executablePath: source.cliPath, run: runCommand).poll()
                return SourceCheck(ok: true, words: "Found the CLI. \(count(snapshot.accounts.count, "account")).")
            default:
                return SourceCheck(ok: false, words: "hubbar can't test this kind of source.")
            }
        } catch {
            return SourceCheck(ok: false, words: SourceProblem.describe(error, source: source))
        }
    }

    private static func missingAddress(_ source: SourceConfig) -> SourceCheck {
        SourceCheck(ok: false, words: "The address is missing or not one hubbar can use. Check it in the editor.")
    }

    private static func count(_ number: Int, _ word: String) -> String {
        "\(number) \(word)\(number == 1 ? "" : "s")"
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
