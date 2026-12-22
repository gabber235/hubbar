import Foundation

/// Where secrets are kept: the login Keychain in the app, a dictionary in tests.
public protocol SecretStore: Sendable {
    func read(_ item: KeychainItem) throws -> String?
    func write(_ secret: String, to item: KeychainItem) throws
    /// Deleting an item that is not there is fine.
    func delete(_ item: KeychainItem) throws
}

public struct LoginKeychain: SecretStore {
    public init() {}
    public func read(_ item: KeychainItem) throws -> String? { try item.read() }
    public func write(_ secret: String, to item: KeychainItem) throws { try item.write(secret) }
    public func delete(_ item: KeychainItem) throws { try item.delete() }
}

public enum SecretError: Error, LocalizedError {
    /// The store answered with something else than was just written.
    case notKept(key: String)

    public var errorDescription: String? {
        switch self {
        case let .notKept(key): "The Keychain did not keep the \(key)."
        }
    }
}

/// The secrets of each source, by the keys its kind declares. The first hub's secrets once had
/// items of their own; those are still read, and moved so that one good copy exists at all times.
public struct SourceSecrets: Sendable {
    private static let service = "com.seamlezz.hubbar"
    private let store: any SecretStore

    public init(store: any SecretStore) {
        self.store = store
    }

    public static func item(_ key: String, of sourceID: String) -> KeychainItem {
        KeychainItem(service: service, account: "source:\(sourceID):\(key)")
    }

    /// Where the first hub's secret was kept before every source had its own items.
    static func oldItem(_ key: String, of sourceID: String) -> KeychainItem? {
        guard sourceID == SourceConfig.firstHubID, ["management-key", "usage-keeper-password"].contains(key) else { return nil }
        return KeychainItem(service: service, account: key)
    }

    public func read(_ key: String, of sourceID: String) throws -> String? {
        if let secret = try store.read(Self.item(key, of: sourceID)) { return secret }
        return try Self.oldItem(key, of: sourceID).flatMap(store.read)
    }

    /// Saves a secret and checks that it was kept, before an old item of the same secret goes.
    public func write(_ secret: String, _ key: String, of sourceID: String) throws {
        let item = Self.item(key, of: sourceID)
        try store.write(secret, to: item)
        guard try store.read(item) == secret else { throw SecretError.notKept(key: key) }
        if let old = Self.oldItem(key, of: sourceID) { try? store.delete(old) }
    }

    /// Moves a secret from its old item to the source's own. Whatever fails, the secret stays
    /// readable: the old item goes only once the new one reads back the same.
    public func moveOld(_ key: String, of sourceID: String) {
        guard let old = Self.oldItem(key, of: sourceID), let secret = try? store.read(old) else { return }
        let item = Self.item(key, of: sourceID)
        do {
            if let own = try store.read(item) {
                // Two different secrets: the source's own is in use, and the other is not ours to drop.
                if own == secret { try store.delete(old) }
                return
            }
            try store.write(secret, to: item)
            if try store.read(item) == secret {
                try store.delete(old)
            } else {
                // A wrong copy would be read before the right old one.
                try store.delete(item)
            }
        } catch {
            // Not moved this time; `read` still finds the old item, and the next launch tries again.
        }
    }

    public func delete(_ key: String, of sourceID: String) throws {
        try store.delete(Self.item(key, of: sourceID))
        if let old = Self.oldItem(key, of: sourceID) { try store.delete(old) }
    }
}

/// The secrets of sources that were removed, by source. Only the step that removed them holds these:
/// they are gone once it can no longer be undone, and a new source that takes an old one's id never
/// gets them. A source without any is in it too, so what comes back has just what it had.
public struct RemovedSecrets: Equatable, Sendable, CustomStringConvertible, CustomReflectable {
    var bySource: [String: [String: String]] = [:]

    public init() {}
    init(_ bySource: [String: [String: String]]) { self.bySource = bySource }

    /// Never the secrets themselves, wherever this is printed.
    public var description: String { "secrets of \(bySource.keys.sorted())" }
    public var customMirror: Mirror { Mirror(self, children: []) }

    /// Adds a later removal of the same step. What went first is what the step goes back to.
    public mutating func add(_ later: RemovedSecrets) { bySource.merge(later.bySource) { first, _ in first } }
}

/// A change to the secrets of some sources that can be taken back. All they have is read first, so a
/// Keychain that can't be read stops the change before anything is lost.
struct SecretChange {
    /// Every key any kind of source uses.
    private static let keys = Set(SourceKinds.all.flatMap { $0.declaration.secrets.map(\.key) }).sorted()

    let before: [String: [String: String]]
    private let secrets: SourceSecrets

    init(_ secrets: SourceSecrets, of sourceIDs: some Sequence<String>) throws {
        self.secrets = secrets
        var before: [String: [String: String]] = [:]
        for id in sourceIDs {
            before[id] = [:]
            for key in Self.keys { before[id]?[key] = try secrets.read(key, of: id) }
        }
        self.before = before
    }

    /// Gives a source these secrets and no others.
    func set(_ wanted: [String: String], of id: String) throws {
        for key in Self.keys {
            if let secret = wanted[key] { try secrets.write(secret, key, of: id) } else { try secrets.delete(key, of: id) }
        }
    }

    /// Puts everything back as it was. Returns the sources of which a secret could not be.
    func takeBack() -> [String] {
        before.keys.sorted().filter { id in
            var lost = false
            for key in Self.keys {
                let old = before[id]?[key]
                do {
                    if try secrets.read(key, of: id) == old { continue }
                } catch {
                    // Not known to be right, so it is written again.
                }
                do {
                    if let old { try secrets.write(old, key, of: id) } else { try secrets.delete(key, of: id) }
                } catch {
                    lost = true
                }
            }
            return lost
        }
    }
}
