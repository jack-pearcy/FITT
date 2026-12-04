import FittCore
import Foundation
import Security

/// Where the session's tokens are kept between launches.
public protocol TokenStore: Sendable {
    func read() throws -> SessionTokens?
    func save(_ tokens: SessionTokens) throws
    func clear() throws
    /// Saves `tokens` only when the stored pair still carries the refresh token
    /// `expected`. Returns false, and stores nothing, when it does not.
    func replace(refreshToken expected: String, with tokens: SessionTokens) throws -> Bool
    /// Clears the store only when the stored pair still carries the refresh token
    /// `expected`. Returns false, and leaves the store alone, when it does not.
    func clear(ifRefreshTokenIs expected: String) throws -> Bool
}

public struct KeychainError: Error, Equatable, Sendable {
    public let status: OSStatus
}

/// Stores both tokens together as one generic password item in the Keychain,
/// so they are always written and removed as a pair.
///
/// The item is readable only while the device is unlocked and never leaves this
/// device, so it is not restored onto another phone from a backup.
///
/// Every call takes one lock shared by the whole process, so a compare and the
/// write that follows it cannot interleave with a sign out's clear, even when
/// the two go through different instances. The calls are synchronous, so the
/// lock is never held across a suspension point.
public struct KeychainTokenStore: TokenStore {
    private static let lock = NSLock()

    private let service: String
    private let account: String

    public init(service: String = "dev.fittapp.fitt", account: String = "access-token") {
        self.service = service
        self.account = account
    }

    private var itemQuery: [String: Any] {
        [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrAccount as String: account,
        ]
    }

    public func read() throws -> SessionTokens? {
        try Self.lock.withLock { try readItem() }
    }

    public func save(_ tokens: SessionTokens) throws {
        try Self.lock.withLock { try saveItem(tokens) }
    }

    public func clear() throws {
        try Self.lock.withLock { try deleteItem() }
    }

    public func replace(refreshToken expected: String, with tokens: SessionTokens) throws -> Bool {
        try Self.lock.withLock {
            guard try readItem()?.refreshToken == expected else { return false }
            try saveItem(tokens)
            return true
        }
    }

    public func clear(ifRefreshTokenIs expected: String) throws -> Bool {
        try Self.lock.withLock {
            guard try readItem()?.refreshToken == expected else { return false }
            try deleteItem()
            return true
        }
    }

    // The three below touch the Keychain without the lock. Call them only while holding it.

    private func readItem() throws -> SessionTokens? {
        var query = itemQuery
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne

        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess else { throw KeychainError(status: status) }
        guard let data = result as? Data else { return nil }
        return SessionTokens(storedData: data)
    }

    private func saveItem(_ tokens: SessionTokens) throws {
        let data = try tokens.storedData()
        // Delete then add, so the accessibility class is always the one set here,
        // including for an item written by an older build.
        try deleteItem()
        var attributes = itemQuery
        attributes[kSecValueData as String] = data
        attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly

        let status = SecItemAdd(attributes as CFDictionary, nil)
        guard status == errSecSuccess else { throw KeychainError(status: status) }
    }

    private func deleteItem() throws {
        let status = SecItemDelete(itemQuery as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else {
            throw KeychainError(status: status)
        }
    }
}

/// Keeps the tokens in memory only. For previews and tests.
public final class InMemoryTokenStore: TokenStore, @unchecked Sendable {
    private let lock = NSLock()
    private var tokens: SessionTokens?

    public init(token: String? = nil, refreshToken: String? = nil) {
        self.tokens = token.map { SessionTokens(accessToken: $0, refreshToken: refreshToken) }
    }

    public func read() -> SessionTokens? {
        lock.withLock { tokens }
    }

    public func save(_ tokens: SessionTokens) {
        lock.withLock { self.tokens = tokens }
    }

    public func clear() {
        lock.withLock { tokens = nil }
    }

    public func replace(refreshToken expected: String, with tokens: SessionTokens) -> Bool {
        lock.withLock {
            guard self.tokens?.refreshToken == expected else { return false }
            self.tokens = tokens
            return true
        }
    }

    public func clear(ifRefreshTokenIs expected: String) -> Bool {
        lock.withLock {
            guard tokens?.refreshToken == expected else { return false }
            tokens = nil
            return true
        }
    }
}
