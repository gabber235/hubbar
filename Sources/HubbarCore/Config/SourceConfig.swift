import Foundation

/// One configured telemetry or usage source in `~/.config/hubbar/hubbar.json`.
///
/// Secrets (API keys, bearer tokens, passwords) never live here; they are stored in the login
/// Keychain under `SourceSecrets`.
public struct SourceConfig: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var kind: Kind
    public var name: String?
    public var enabled: Bool
    /// Source-specific settings (URLs, CLI paths, poll intervals, provider names). Unknown keys are kept.
    public var options: [String: String]

    public init(id: String, kind: Kind, name: String? = nil, enabled: Bool = true, options: [String: String] = [:]) {
        self.id = id
        self.kind = kind
        self.name = name
        self.enabled = enabled
        self.options = options
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(String.self, forKey: .id)
        kind = try container.decode(Kind.self, forKey: .kind)
        name = try container.decodeIfPresent(String.self, forKey: .name)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? true
        options = try container.decodeIfPresent([String: String].self, forKey: .options) ?? [:]
    }

    /// Extensible kind identifier; kinds this version does not recognize survive a round trip.
    public struct Kind: RawRepresentable, Codable, Hashable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public init(from decoder: any Decoder) throws {
            rawValue = try decoder.singleValueContainer().decode(String.self)
        }
        public func encode(to encoder: any Encoder) throws {
            var container = encoder.singleValueContainer()
            try container.encode(rawValue)
        }

        /// A CLIProxyAPI hub (with optional Usage Keeper history).
        public static let cliProxy = Kind(rawValue: "cliProxy")
        /// The local Antigravity CLI (`agy usage --json`).
        public static let antigravity = Kind(rawValue: "antigravity")
        /// A remote or local `hubbar-node` machine telemetry agent.
        public static let machine = Kind(rawValue: "machine")
        /// A cloud/API credits metering provider (Anthropic, OpenAI, Google, OpenCode, OpenRouter, Claude).
        public static let cloudCredits = Kind(rawValue: "cloudCredits")
    }

    public var displayName: String {
        if let name, !name.isEmpty { return name }
        return SourceKinds.adapter(for: kind)?.declaration.defaultName(self) ?? id
    }

    /// The id hubbar gives the first hub. Its accounts keep the hub's own ids, as every saved
    /// budget, order and history names them; accounts of any other source start with the source's id.
    public static let firstHubID = "hub"

    /// The id an account of this source is saved under.
    func accountID(_ raw: AccountID) -> AccountID {
        id == Self.firstHubID ? raw : AccountID(rawValue: "\(id):\(raw.rawValue)")
    }

    public var url: URL? { options["url"].flatMap(URL.init(string:)) }
    public var usageKeeperURL: URL? { options["usageKeeperURL"].flatMap(URL.init(string:)) }
    public var cliPath: String? {
        guard let value = options["cliPath"]?.trimmingCharacters(in: .whitespacesAndNewlines), !value.isEmpty else { return nil }
        return value
    }
    public var pollSeconds: TimeInterval? { options["pollSeconds"].flatMap(TimeInterval.init) }

    public static func cliProxy(id: String = SourceConfig.firstHubID, name: String? = nil, url: URL, usageKeeperURL: URL? = nil, enabled: Bool = true) -> SourceConfig {
        var options = ["url": url.absoluteString]
        if let usageKeeperURL { options["usageKeeperURL"] = usageKeeperURL.absoluteString }
        return SourceConfig(id: id, kind: .cliProxy, name: name, enabled: enabled, options: options)
    }

    public static func antigravity(id: String = "antigravity", name: String? = nil, cliPath: String? = nil, pollSeconds: Int? = nil, enabled: Bool = true) -> SourceConfig {
        var options: [String: String] = [:]
        if let cliPath, !cliPath.isEmpty { options["cliPath"] = cliPath }
        if let pollSeconds { options["pollSeconds"] = String(pollSeconds) }
        return SourceConfig(id: id, kind: .antigravity, name: name, enabled: enabled, options: options)
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, name, enabled, options
    }
}
