import Foundation

/// Who a key may be sent to: the scheme, host and port of an address.
public struct KeyAddress: Equatable, Sendable, CustomStringConvertible {
    public let description: String

    /// Nil for what is no web address.
    public init?(_ url: URL) {
        guard let scheme = url.scheme?.lowercased(), ["http", "https"].contains(scheme), let host = url.host()?.lowercased(), !host.isEmpty else { return nil }
        let usual = scheme == "https" ? 443 : 80
        description = "\(scheme)://\(host)\(url.port.flatMap { $0 == usual ? nil : ":\($0)" } ?? "")"
    }

    fileprivate init(kept: String) { description = kept }
}

/// A key was given for one address, or for none yet, and is now wanted at another. Only the person can allow that.
public struct KeyMoved: Error, Equatable, LocalizedError {
    public let from: KeyAddress?
    public let to: KeyAddress

    public var errorDescription: String? { "\(from.map { "Its key was given for \($0), and now it would go to \(to)." } ?? "Its key would go to \(to) for the first time.") Allow that under Connections." }
}

/// Keys that each belong to one address, which is kept beside them in the Keychain. Settings are
/// files that anyone with this Mac's account can write, an agent too, so changing an address there
/// must not be enough to have a key sent to it.
public struct BoundKeys: Sendable {
    private let store: any SecretStore

    public init(store: any SecretStore) { self.store = store }

    static func addressItem(_ item: KeychainItem) -> KeychainItem { KeychainItem(service: item.service, account: "address:\(item.account)") }

    /// Where the key may go, or nil when nobody said so yet.
    public func address(of item: KeychainItem) throws -> KeyAddress? { try store.read(Self.addressItem(item)).map(KeyAddress.init(kept:)) }

    /// Gives a key only for its own address. No key has spaces or a line break around it, so those are not part of it.
    public func read(_ item: KeychainItem, for url: URL) throws -> String? {
        guard let key = try store.read(item)?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else { return nil }
        try check(item, for: url)
        return key
    }

    /// Throws `KeyMoved` when the key belongs to another address.
    public func check(_ item: KeychainItem, for url: URL) throws {
        guard let wanted = KeyAddress(url) else { throw URLError(.badURL) }
        let own = try address(of: item)
        guard own == wanted else { throw KeyMoved(from: own, to: wanted) }
    }

    /// Whether there is a key at all, without reading it.
    public func has(_ item: KeychainItem) throws -> Bool { try store.has(item) }

    /// Keeps a key for one address. The key goes first: until its address follows, it goes nowhere new.
    public func write(_ key: String, to item: KeychainItem, for url: URL) throws {
        let key = key.trimmingCharacters(in: .whitespacesAndNewlines)
        try store.write(key, to: item)
        guard try store.read(item) == key else { throw SecretError.notKept(key: "key") }
        try allow(item, at: url)
    }

    /// Whether the key may go to `url` now.
    public func mayGo(_ item: KeychainItem, to url: URL) throws -> Bool {
        do { try check(item, for: url) } catch is KeyMoved { return false }
        return true
    }

    public func allow(_ item: KeychainItem, at url: URL) throws {
        guard let address = KeyAddress(url) else { throw URLError(.badURL) }
        try store.write(address.description, to: Self.addressItem(item))
    }

    public func delete(_ item: KeychainItem) throws {
        try store.delete(item)
        try store.delete(Self.addressItem(item))
    }
}
