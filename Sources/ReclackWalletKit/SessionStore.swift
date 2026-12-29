import Foundation

/// Where a session is kept between launches.
///
/// A protocol so a test can run in memory, and so an app with its own keychain
/// wrapper is not forced to take a second one.
public protocol SessionStore: Sendable {
    func read() throws -> Tokens?
    func write(_ tokens: Tokens) throws
    func clear() throws
}

/// The keychain, as one item.
///
/// `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`: a refresh token is a
/// credential with a long life, so it does not leave the device and is not in a
/// backup that could be restored elsewhere.
public struct KeychainSessionStore: SessionStore {
    public init(service: String = "com.reclack.wallet", account: String = "session") {
        self.service = service
        self.account = account
    }

    private let service: String
    private let account: String

    private var query: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func read() throws -> Tokens? {
        var q = query
        q[kSecReturnData as String] = true
        q[kSecMatchLimit as String] = kSecMatchLimitOne

        var item: CFTypeRef?
        let status = SecItemCopyMatching(q as CFDictionary, &item)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = item as? Data else {
            throw WalletKitError(.unknown, "The saved session could not be read.")
        }
        // Unreadable is the same as absent, and keeping it would fail every
        // launch: the person signs in again once.
        guard let tokens = try? JSONDecoder.reclack.decode(Tokens.self, from: data) else {
            try clear()
            return nil
        }
        return tokens
    }

    public func write(_ tokens: Tokens) throws {
        let data = try JSONEncoder.reclack.encode(tokens)
        var attributes = query
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly

        let status = SecItemAdd(attributes as CFDictionary, nil)
        if status == errSecDuplicateItem {
            let update = [kSecValueData as String: data] as CFDictionary
            let updated = SecItemUpdate(query as CFDictionary, update)
            guard updated == errSecSuccess else {
                throw WalletKitError(.unknown, "The session could not be saved.")
            }
            return
        }
        guard status == errSecSuccess else {
            throw WalletKitError(.unknown, "The session could not be saved.")
        }
    }

    public func clear() throws {
        let status = SecItemDelete(query as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw WalletKitError(.unknown, "The session could not be cleared.")
        }
    }
}

/// For tests, and for a host that wants no persistence at all.
public final class InMemorySessionStore: SessionStore, @unchecked Sendable {
    public init(tokens: Tokens? = nil) { self.tokens = tokens }

    private let lock = NSLock()
    private var tokens: Tokens?

    public func read() throws -> Tokens? {
        lock.withLock { tokens }
    }

    public func write(_ newTokens: Tokens) throws {
        lock.withLock { tokens = newTokens }
    }

    public func clear() throws {
        lock.withLock { tokens = nil }
    }
}
