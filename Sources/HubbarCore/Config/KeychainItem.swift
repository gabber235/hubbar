import Foundation
import Security

public struct KeychainError: Error, Equatable {
    public let status: OSStatus
}

/// One generic password in the login Keychain.
public struct KeychainItem: Sendable {
    public let service: String
    public let account: String

    public init(service: String, account: String) {
        self.service = service
        self.account = account
    }

    /// The hub's management key.
    public static let managementKey = KeychainItem(service: "com.seamlezz.hubbar", account: "management-key")
    public static let usageKeeperPassword = KeychainItem(service: "com.seamlezz.hubbar", account: "usage-keeper-password")

    /// A secret belonging to one configured source (such as an API key, management key, or agent bearer token).
    public static func secret(for sourceID: String, key: String = "token") -> KeychainItem {
        KeychainItem(service: "com.seamlezz.hubbar", account: "source:\(sourceID):\(key)")
    }

    private var query: [String: Any] {
        [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: service, kSecAttrAccount as String: account]
    }

    public func read() throws(KeychainError) -> String? {
        var query = query
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return (result as? Data).flatMap { String(data: $0, encoding: .utf8) }
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    public func write(_ secret: String) throws(KeychainError) {
        let data = Data(secret.utf8)
        let status = SecItemUpdate(query as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        switch status {
        case errSecSuccess: return
        case errSecItemNotFound:
            var item = query
            item[kSecValueData as String] = data
            let added = SecItemAdd(item as CFDictionary, nil)
            guard added == errSecSuccess else { throw KeychainError(status: added) }
        default: throw KeychainError(status: status)
        }
    }

    public func delete() throws(KeychainError) {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw KeychainError(status: status) }
    }
}
