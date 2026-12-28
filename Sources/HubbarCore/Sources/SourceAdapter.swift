import Foundation

/// How hubbar reads one kind of source. A new kind is one adapter, added to `SourceKinds.all`.
///
/// An adapter is made anew whenever its source or a secret of it changes, so it may remember
/// things between reads. It only reads: `SourcePoller` decides when, and keeps the history.
public protocol SourceAdapter: Sendable {
    static var declaration: SourceDeclaration { get }

    /// Making an adapter never fails; one that misses a setting says so when it is read.
    init(source: SourceConfig, secrets: [String: String], access: SourceAccess)

    /// Reads the source once. Throws `SourceError.notSetUp` when a setting or secret is missing.
    func read(now: Date) async throws -> SourceSnapshot

    /// What a person is told when a test of the source works.
    static func connectedWords(_ snapshot: SourceSnapshot) -> String

    /// The log of single requests this source keeps, when it has one, to learn usual days from.
    var requestLog: UsageKeeperClient? { get }
}

extension SourceAdapter {
    public var requestLog: UsageKeeperClient? { nil }
}

/// What adapters reach the outside through.
public struct SourceAccess: Sendable {
    public var transport: Transport
    public var runCommand: AntigravityCLI.CommandRunner
    /// hubbar's own history, to read from; nil when there is none, as in a test of a source.
    public var history: HistoryStore?

    public init(
        transport: @escaping Transport = URLSession.shared.transport,
        runCommand: @escaping AntigravityCLI.CommandRunner = AntigravityCLI.runProcess,
        history: HistoryStore? = nil
    ) {
        self.transport = transport
        self.runCommand = runCommand
        self.history = history
    }
}

/// What a kind of source is: its name, settings, secrets and pace. An editor can build its form
/// from it.
public struct SourceDeclaration: Sendable {
    /// One value in `SourceConfig.options`.
    public struct Setting: Sendable, Equatable {
        public enum Input: Sendable, Equatable {
            case url
            case path
            case seconds
            /// From 1 to 100.
            case percent
            case choice([Choice])
        }

        public struct Choice: Sendable, Equatable {
            public var value: String
            public var label: String
        }

        public var key: String
        public var label: String
        public var input: Input
        public var required = false
    }

    /// One value in the Keychain, kept by `SourceSecrets` under `key`.
    public struct Secret: Sendable, Equatable {
        public var key: String
        /// What it is called inside a sentence: "management key".
        public var words: String
        public var required = false
        /// The setting that holds the address it is sent to.
        var sentTo = "url"
    }

    public struct Pace: Sendable, Equatable {
        /// Seconds from one read to the next.
        public var standard: TimeInterval
        /// The fastest a person may set with the `pollSeconds` setting; nil when they cannot.
        public var fastest: TimeInterval?
    }

    public var kind: SourceConfig.Kind
    /// What a source is called until a person names it.
    public var defaultName: @Sendable (SourceConfig) -> String
    /// What it is called after the service, whatever the person names a source.
    public var title: @Sendable (SourceConfig) -> String
    /// Who answers for it, inside a sentence: "the hub".
    public var server: String
    public var settings: [Setting]
    /// The secret that opens the source comes first.
    public var secrets: [Secret]
    public var pace: Pace
    /// Who a source asks without an address of its own.
    var usualAddress: @Sendable (SourceConfig) -> URL? = { _ in nil }

    /// Whether a source can't be read without this secret.
    public func requires(_ secret: Secret, in source: SourceConfig) -> Bool { secret.required || secret.sentTo == "url" && usualAddress(source) != nil }

    /// Where `secret` is sent, or nil when nobody is asked with it.
    public func address(of secret: Secret, in source: SourceConfig) -> URL? {
        source.options[secret.sentTo].flatMap { $0.isEmpty ? nil : URL(string: $0) } ?? (secret.sentTo == "url" ? usualAddress(source) : nil)
    }

    /// How long to wait between two reads of `source`.
    public func interval(for source: SourceConfig) -> TimeInterval {
        guard let fastest = pace.fastest, let wanted = source.pollSeconds, wanted.isFinite else { return pace.standard }
        return min(max(fastest, wanted), 86_400)
    }
}

/// Every kind of source this version reads.
public enum SourceKinds {
    public static let all: [any SourceAdapter.Type] = [HubSource.self, AntigravitySource.self, MachineSource.self, CreditSource.self]

    /// Nil for a kind only a newer version knows; its settings are kept and nothing is read.
    public static func adapter(for kind: SourceConfig.Kind) -> (any SourceAdapter.Type)? {
        all.first { $0.declaration.kind == kind }
    }
}
