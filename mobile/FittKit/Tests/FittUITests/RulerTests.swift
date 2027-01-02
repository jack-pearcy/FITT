import Testing
@testable import FittUI

@Suite("Ruler")
struct RulerTests {
    @Test("the drum leaves the mark under the needle alone and reaches both edges")
    func drumEnds() {
        let middle = Drum.look(at: 0)
        #expect(middle.shift == 0)
        #expect(middle.width == 1)
        #expect(middle.opacity == 1)
        #expect(abs(Drum.look(at: 1).shift) < 0.0001)
        #expect(abs(Drum.look(at: -1).shift) < 0.0001)
    }

    @Test("marks keep their order on the drum, and crowd together toward the ends")
    func drumOrder() {
        let places = stride(from: -1.0, through: 1, by: 0.05).map { $0 + Drum.look(at: $0).shift }
        let gaps = zip(places.dropFirst(), places).map { $0 - $1 }
        #expect(gaps.allSatisfy { $0 > 0 })
        let right = gaps.suffix(gaps.count / 2)
        #expect(zip(right.dropFirst(), right).allSatisfy { $0 < $1 })
    }

    @Test("a fast throw is felt at most once every 50 ms")
    func gate() {
        var gate = StepGate()
        let start = ContinuousClock.now
        let opened = [0, 20, 49, 50, 90].map { gate.opens(at: start + .milliseconds($0)) }
        #expect(opened == [true, false, false, true, false])
    }

    @Test("a scroll ends on the nearest whole mark")
    func stopsOnAMark() {
        let stops = [0, 5, 6, 1462.7, 1463].map { StopOnMark.stop(nearest: $0, width: 11) }
        #expect(stops == [0, 0, 11, 1463, 1463])
    }

    @Test("only a finger sets the number, also before the first touch")
    func gripNeedsAFinger() {
        var grip = RulerGrip()
        let now = ContinuousClock.now
        let untouched = grip.takes(at: now)
        grip.hold = .finger
        let held = grip.takes(at: now)
        grip.hold = .thrown
        let thrown = grip.takes(at: now)
        #expect([untouched, held, thrown] == [false, true, true])
    }

    @Test("a finger that takes the ruler before it reached a typed number does not set an old one")
    func gripWaitsForTheTypedNumber() {
        var grip = RulerGrip()
        let now = ContinuousClock.now
        // 69 is under the needle, 699 is typed, and the finger is already down.
        grip.hold = .finger
        grip.sent(to: 6990, at: now)
        let early = grip.takes(at: now + .milliseconds(1))
        grip.stands(at: 690)
        let elsewhere = grip.takes(at: now + .milliseconds(2))
        grip.stands(at: 6990)
        let landed = grip.takes(at: now + .milliseconds(3))
        #expect([early, elsewhere, landed] == [false, false, true])
    }

    @Test("a tap on plus during a throw wins over the rest of the throw")
    func gripLetsGoOfAThrow() {
        var grip = RulerGrip()
        let now = ContinuousClock.now
        grip.hold = .thrown
        grip.sent(to: 41, at: now)
        // The throw itself runs over the mark the tap asked for.
        grip.stands(at: 41)
        let rest = grip.takes(at: now + .milliseconds(1))
        let late = grip.takes(at: now + .milliseconds(900))
        #expect([rest, late] == [false, false])
    }

    @Test("a landing nobody reports holds the ruler for 400 ms and no longer")
    func gripGivesUp() {
        var grip = RulerGrip()
        let now = ContinuousClock.now
        grip.hold = .finger
        grip.sent(to: 40, at: now)
        let during = grip.takes(at: now + .milliseconds(399))
        let after = grip.takes(at: now + .milliseconds(400))
        #expect([during, after] == [false, true])
    }
}
