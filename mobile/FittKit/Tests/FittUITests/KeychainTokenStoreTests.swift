import FittCore
import Foundation
import Testing
@testable import FittAPI

/// Runs against the real Keychain of the machine running `swift test`, under a
/// service name of its own, so it never touches the app's item.
@Suite("Keychain token store")
struct KeychainTokenStoreTests {
    private let store = KeychainTokenStore(
        service: "dev.fittapp.fitt.tests.\(UUID().uuidString)", account: "access-token")
    private let first = SessionTokens(accessToken: "access-1", refreshToken: "refresh-1")
    private let second = SessionTokens(accessToken: "access-2", refreshToken: "refresh-2")

    @Test("save, read, overwrite and clear round trip")
    func roundTrip() throws {
        defer { try? store.clear() }

        #expect(try store.read() == nil)

        try store.save(first)
        #expect(try store.read() == first)

        // A second save deletes the item and adds it again.
        try store.save(second)
        #expect(try store.read() == second)

        try store.clear()
        #expect(try store.read() == nil)
    }

    // A refresh whose answer arrives late must not touch a newer sign-in, so both
    // calls compare the stored refresh token before they write.

    @Test("replace stores the new pair when the refresh token matches")
    func replaceOnMatch() throws {
        defer { try? store.clear() }
        try store.save(first)

        #expect(try store.replace(refreshToken: "refresh-1", with: second))
        #expect(try store.read() == second)
    }

    @Test("replace keeps the stored pair when the refresh token differs")
    func replaceOnMismatch() throws {
        defer { try? store.clear() }
        try store.save(first)

        #expect(try !store.replace(refreshToken: "refresh-0", with: second))
        #expect(try store.read() == first)
    }

    @Test("replace stores nothing in an empty store")
    func replaceWhenEmpty() throws {
        defer { try? store.clear() }

        #expect(try !store.replace(refreshToken: "refresh-1", with: second))
        #expect(try store.read() == nil)
    }

    @Test("a conditional clear removes the pair when the refresh token matches")
    func clearOnMatch() throws {
        defer { try? store.clear() }
        try store.save(first)

        #expect(try store.clear(ifRefreshTokenIs: "refresh-1"))
        #expect(try store.read() == nil)
    }

    @Test("a conditional clear keeps the pair when the refresh token differs")
    func clearOnMismatch() throws {
        defer { try? store.clear() }
        try store.save(first)

        #expect(try !store.clear(ifRefreshTokenIs: "refresh-0"))
        #expect(try store.read() == first)
    }

    @Test("a conditional clear of an empty store reports that it removed nothing")
    func clearWhenEmpty() throws {
        defer { try? store.clear() }

        #expect(try !store.clear(ifRefreshTokenIs: "refresh-1"))
        #expect(try store.read() == nil)
    }
}
