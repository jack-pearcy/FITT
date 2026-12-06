import FittCore
import Foundation
import Security
@testable import FittAPI

/// A token store that answers like the Keychain on a locked phone: while
/// locked, anything that reads the item throws errSecInteractionNotAllowed.
/// It starts locked unless told otherwise, and counts every clear.
final class LockedStore: TokenStore, @unchecked Sendable {
    static let lockedError = KeychainError(status: errSecInteractionNotAllowed)

    private let inner: InMemoryTokenStore
    private let lock = NSLock()
    private var locked: Bool
    private var clearCount = 0

    init(token: String? = nil, refreshToken: String? = nil, locked: Bool = true) {
        self.inner = InMemoryTokenStore(token: token, refreshToken: refreshToken)
        self.locked = locked
    }

    func lockDevice() { lock.withLock { locked = true } }
    func unlockDevice() { lock.withLock { locked = false } }

    /// How many times anything asked the store to forget the session.
    var clears: Int { lock.withLock { clearCount } }

    /// What is stored, read past the lock, for checks after the call under test.
    var stored: SessionTokens? { inner.read() }

    private func checkUnlocked() throws {
        if lock.withLock({ locked }) { throw Self.lockedError }
    }

    func read() throws -> SessionTokens? {
        try checkUnlocked()
        return inner.read()
    }

    func save(_ tokens: SessionTokens) throws {
        try checkUnlocked()
        inner.save(tokens)
    }

    func clear() throws {
        lock.withLock { clearCount += 1 }
        inner.clear()
    }

    func replace(refreshToken expected: String, with tokens: SessionTokens) throws -> Bool {
        try checkUnlocked()
        return inner.replace(refreshToken: expected, with: tokens)
    }

    func clear(ifRefreshTokenIs expected: String) throws -> Bool {
        lock.withLock { clearCount += 1 }
        try checkUnlocked()
        return inner.clear(ifRefreshTokenIs: expected)
    }
}
