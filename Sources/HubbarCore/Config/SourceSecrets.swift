import Foundation

/// Where secrets are kept: the login Keychain in the app, a dictionary in tests.
public protocol SecretStore: Sendable {
    func read(_ item: KeychainItem) throws -> String?
    func has(_ item: KeychainItem) throws -> Bool
    func write(_ secret: String, to item: KeychainItem) throws
    /// Deleting an item that is not there is fine.
    func delete(_ item: KeychainItem) throws
}

extension SecretStore {
    public func has(_ item: KeychainItem) throws -> Bool { try read(item)?.isEmpty == false }
}

public struct LoginKeychain: SecretStore {
    public init() {}
    public func has(_ item: KeychainItem) throws -> Bool { try item.exists() }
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
    private let store: any SecretStore
    private let bound: BoundKeys

    public init(store: any SecretStore) {
        self.store = store
        bound = BoundKeys(store: store)
    }

    /// What is put before a key to mean the address it may go to, for whoever takes both along.
    static let address = "address:"

    public static func item(_ key: String, of sourceID: String) -> KeychainItem {
        key.hasPrefix(address) ? BoundKeys.addressItem(item(String(key.dropFirst(address.count)), of: sourceID)) : .ofHubbar("source:\(sourceID):\(key)")
    }

    /// Where the first hub's secret was kept before every source had its own items.
    static func oldItem(_ key: String, of sourceID: String) -> KeychainItem? {
        guard sourceID == SourceConfig.firstHubID, ["management-key", "usage-keeper-password"].contains(key) else { return nil }
        return .ofHubbar(key)
    }

    public func read(_ key: String, of sourceID: String) throws -> String? {
        if let secret = try store.read(Self.item(key, of: sourceID)) { return secret }
        return try Self.oldItem(key, of: sourceID).flatMap(store.read)
    }

    /// The secret as it may be sent for `source` as it is now: nil when there is none, or nobody to
    /// send it to. Throws `KeyMoved` when the address changed since the key was given.
    public func read(_ key: String, for source: SourceConfig) throws -> String? {
        guard let url = Self.address(of: key, in: source), let secret = try read(key, of: source.id) else { return nil }
        try bound.check(Self.item(key, of: source.id), for: url)
        return secret
    }

    static func address(of key: String, in source: SourceConfig) -> URL? {
        guard let declaration = SourceKinds.adapter(for: source.kind)?.declaration, let secret = declaration.secrets.first(where: { $0.key == key }) else { return nil }
        return declaration.address(of: secret, in: source)
    }

    /// Keys from before they had an address get the ones these sources have now. Only ever once: a key
    /// that is without one later waits for the person.
    public func settle(_ sources: [SourceConfig]) throws {
        let done = KeychainItem.ofHubbar("addresses-given")
        guard try !store.has(done) else { return }
        for source in sources {
            for secret in SourceKinds.adapter(for: source.kind)?.declaration.secrets ?? [] where try bound.address(of: Self.item(secret.key, of: source.id)) == nil {
                try allow([secret.key], for: source)
            }
        }
        try store.write("yes", to: done)
    }

    public func has(_ key: String, of sourceID: String) throws -> Bool {
        try store.has(Self.item(key, of: sourceID)) || Self.oldItem(key, of: sourceID).map(store.has) == true
    }

    /// Lets these secrets of `source` go to the addresses it has now, or only to the one given.
    public func allow(_ keys: some Sequence<String>, for source: SourceConfig, at address: String? = nil) throws {
        for key in keys {
            guard let url = Self.address(of: key, in: source), let wanted = KeyAddress(url), address == nil || address == wanted.description, try has(key, of: source.id) else { continue }
            try bound.allow(Self.item(key, of: source.id), at: url)
        }
    }

    /// The secrets that would go somewhere they may not, each with why.
    public func waiting(_ source: SourceConfig) throws -> [KeyMoved] {
        try (SourceKinds.adapter(for: source.kind)?.declaration.secrets ?? []).compactMap { secret in
            guard let url = Self.address(of: secret.key, in: source), KeyAddress(url) != nil, try has(secret.key, of: source.id) else { return nil }
            do { try bound.check(Self.item(secret.key, of: source.id), for: url) } catch let moved as KeyMoved { return moved }
            return nil
        }
    }

    /// The secrets that may go to where `old` asks, and that `new` sends elsewhere: whoever changes that
    /// means them to go along.
    func following(from old: SourceConfig, to new: SourceConfig) -> [String] {
        (SourceKinds.adapter(for: new.kind)?.declaration.secrets ?? []).map(\.key).filter { key in
            guard let before = Self.address(of: key, in: old), let after = Self.address(of: key, in: new), KeyAddress(before) != KeyAddress(after) else { return false }
            return (try? bound.mayGo(Self.item(key, of: old.id), to: before)) == true
        }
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
        try bound.delete(Self.item(key, of: sourceID))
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
    /// Every key any kind of source uses, and where each may go.
    private static let keys = Set(SourceKinds.all.flatMap { $0.declaration.secrets.map(\.key) }).sorted().flatMap { [$0, SourceSecrets.address + $0] }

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
