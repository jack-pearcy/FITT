import FittCore
import Foundation
import Testing
@testable import FittAPI
@testable import FittUI

@Suite("Food follows the session")
@MainActor
struct FoodSessionTests {
    nonisolated private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private let server = StubServer()

    /// User 7 signed in by a stored session, with today's food loaded.
    private func signedIn() async -> AppModel {
        let day = CalendarDate(Self.now).iso
        let other = makeToken(userId: 8, expiresAt: Self.now.addingTimeInterval(3600))
        server.respond { request in
            if request.path.hasSuffix("/auth/login") { return .json(200, #"{"token":"\#(other)","refreshToken":"refresh-8"}"#) }
            guard request.path.contains("/diary/days/") else { return StubResponse(status: 204) }
            let totals = #"{"count":0,"nutrients":{"kcal":0},"known":{"kcal":0}}"#
            return .json(200, #"{"date":"\#(day)","goal":{"kcal":2000},"totals":\#(totals),"remaining":{"kcal":2000},"meals":[]}"#)
        }
        let store = InMemoryTokenStore(token: makeToken(userId: 7, expiresAt: Self.now.addingTimeInterval(3600)))
        let model = AppModel(backend: server.backend(tokenStore: store), tokenStore: store, now: { Self.now })
        await model.start()
        await model.food.load()
        return model
    }

    @Test("signing out empties the food, and the next user reads their own")
    func signOut() async {
        let model = await signedIn()
        #expect(model.food.day != nil)

        await model.signOut()
        #expect(model.food.day == nil)

        await model.signIn(email: "other@example.com", password: "correct horse battery")
        await model.food.load()
        #expect(model.food.day != nil)
        #expect(server.requests.filter { $0.path.contains("/diary/days/") }.map { $0.path.contains("/users/8/") } == [false, true])
    }

    @Test("a session the server refuses on the food tab ends like on any other")
    func refused() async {
        let model = await signedIn()
        server.respond { _ in StubResponse(status: 401) }

        await model.food.load()

        #expect(model.phase == .signedOut)
        #expect(model.errorMessage == "Your session ended. Sign in again.")
        #expect(model.food.day == nil)
    }
}
