import FittCore
import Foundation
import Testing
@testable import FittAPI

/// Runs against the real Keychain of the machine running `swift test`, under a
/// service name of its own, so it never touches the app's item.
@Suite("Keychain token store")
struct KeychainTokenStoreTests {
    @Test("save, read, overwrite and clear round trip")
    func roundTrip() throws {
        let store = KeychainTokenStore(service: "dev.fittapp.fitt.tests.\(UUID().uuidString)", account: "access-token")
        defer { try? store.clear() }
        let first = SessionTokens(accessToken: "access-1", refreshToken: "refresh-1")
        let second = SessionTokens(accessToken: "access-2", refreshToken: "refresh-2")

        #expect(try store.read() == nil)

        try store.save(first)
        #expect(try store.read() == first)

        // A second save deletes the item and adds it again.
        try store.save(second)
        #expect(try store.read() == second)

        try store.clear()
        #expect(try store.read() == nil)
    }
}
