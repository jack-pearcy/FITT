import FittCore
import Foundation
import Testing
@testable import FittUI

@Suite("What sets off a move")
@MainActor
struct MotionTests {
    private let bench = Exercise(id: 1, name: "Barbell Bench Press", muscleGroup: .chest, custom: false)

    @Test("a plan's rows move when a day or an exercise does, and not while the user types")
    func planLayout() {
        var draft = PlanDraft(splitType: .pushPullLegs)
        var before = draft.layout

        draft.name = "Strength"
        draft.days[0].label = "Heavy"
        #expect(draft.layout == before)

        draft.add(bench, toDay: draft.days[0].id)
        #expect(draft.layout != before)
        before = draft.layout
        draft.days[0].slots[0].reps = 5
        #expect(draft.layout == before)

        draft.moveDay(draft.days[0].id, by: 1)
        #expect(draft.layout != before)
        #expect(draft.layout.sorted { $0[0].uuidString < $1[0].uuidString } == before.sorted { $0[0].uuidString < $1[0].uuidString })
    }

    @Test("a screen fades between states, and not when new values arrive in the same one")
    func stateKinds() {
        let states: [ScreenState<Int>] = [.loading, .content(1), .empty, .failed("No"), .offline]
        for (index, state) in states.enumerated() {
            for (other, next) in states.enumerated() where other != index {
                #expect(state.kind != next.kind)
            }
        }
        #expect(ScreenState.content(1).kind == ScreenState.content(2).kind)
        #expect(ScreenState<Int>.failed("No").kind == ScreenState<Int>.failed("Still no").kind)
    }
}
