import Foundation
import Security

/// Generic-password Keychain items, readable after first unlock and never
/// migrated to other devices (spec §1).
nonisolated struct KeychainStore: Sendable {
    let service: String

    enum Account: String, Sendable, CaseIterable {
        case session
        case attestationKey
        case attestationToken
    }

    struct KeychainError: Error, CustomStringConvertible {
        let status: OSStatus
        var description: String {
            let message = SecCopyErrorMessageString(status, nil) as String? ?? "unknown"
            return "Keychain error \(status): \(message)"
        }
    }

    private func baseQuery(_ account: Account) -> [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account.rawValue,
        ]
    }

    func data(for account: Account) throws -> Data? {
        var query = baseQuery(account)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: AnyObject?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        switch status {
        case errSecSuccess: return result as? Data
        case errSecItemNotFound: return nil
        default: throw KeychainError(status: status)
        }
    }

    func set(_ data: Data, for account: Account) throws {
        let query = baseQuery(account)
        let update: [String: Any] = [
            kSecValueData as String: data,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly,
        ]
        var status = SecItemUpdate(query as CFDictionary, update as CFDictionary)
        if status == errSecItemNotFound {
            var add = query
            add.merge(update) { _, new in new }
            status = SecItemAdd(add as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    func delete(_ account: Account) {
        SecItemDelete(baseQuery(account) as CFDictionary)
    }

    func deleteAll() {
        Account.allCases.forEach(delete)
    }

    // MARK: Codable helpers

    func load<T: Decodable>(_ type: T.Type, from account: Account) -> T? {
        guard let data = try? data(for: account) else { return nil }
        return try? JSONCoding.makeDecoder().decode(T.self, from: data)
    }

    func save<T: Encodable>(_ value: T, to account: Account) throws {
        try set(JSONCoding.makeEncoder().encode(value), for: account)
    }
}
