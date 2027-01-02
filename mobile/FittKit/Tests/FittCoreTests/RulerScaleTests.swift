import FittCore
import Foundation
import Testing

@Suite("Ruler scale")
struct RulerScaleTests {
    private func decimal(_ text: String) -> Decimal { Decimal(string: text)! }

    @Test("every mark comes back from its own value and text, with no drift",
          arguments: [RulerScale.lifting(units: .metric), .lifting(units: .imperial), .bodyWeight(units: .metric), .bodyWeight(units: .imperial)])
    func roundTrip(_ scale: RulerScale) {
        for mark in scale.marks {
            #expect(scale.mark(nearest: scale.value(at: mark)) == mark)
            #expect(DecimalInput.parse(scale.text(at: mark)) == scale.value(at: mark))
        }
    }

    @Test("the lifting ruler has the marks of the plus and minus buttons")
    func liftingMatchesPlates() {
        for units in [UnitsPreference.metric, .imperial] {
            let scale = RulerScale.lifting(units: units)
            let plate = PlateStep(units: units)
            #expect(scale.value(at: 0) == 0)
            #expect(plate.stepped(scale.text(at: 32), up: true) == scale.text(at: 33))
            #expect(plate.stepped(scale.text(at: 32), up: false) == scale.text(at: 31))
            #expect(scale.value(at: scale.marks.upperBound) <= SetDraft.weight.upperBound)
            #expect(scale.value(at: scale.marks.upperBound + 1) > SetDraft.weight.upperBound)
        }
    }

    @Test("numbers stand at every 10 kg, 25 lb, and whole unit of body weight")
    func namedMarks() {
        let named = { (scale: RulerScale) in (1...40).filter(scale.isNamed).prefix(2).map(scale.text(at:)) }
        #expect(named(.lifting(units: .metric)) == ["10", "20"])
        #expect(named(.lifting(units: .imperial)) == ["25", "50"])
        #expect(named(.bodyWeight(units: .metric)) == ["1", "2"])
    }

    @Test("a typed value between two marks stands at the nearest one")
    func between() {
        let kilograms = RulerScale.lifting(units: .metric)
        #expect(kilograms.text(at: kilograms.mark(nearest: decimal("81"))) == "80")
        #expect(kilograms.text(at: kilograms.mark(nearest: decimal("81.4"))) == "82.5")
        let body = RulerScale.bodyWeight(units: .metric)
        #expect(body.text(at: body.mark(nearest: decimal("81.64"))) == "81.6")
    }

    @Test("a typed number between two marks is not rounded by the mark it stands at")
    func typedTextStays() {
        let kilograms = RulerScale.lifting(units: .metric)
        #expect(kilograms.text(arriving: 55, over: "137", resting: 0) == nil)
        #expect(kilograms.text(arriving: 56, over: "137", resting: 0) == "140")
        #expect(RulerScale.lifting(units: .imperial).text(arriving: 35, over: "176.4", resting: 0) == nil)
    }

    @Test("an empty field stays empty at the resting mark and fills at the next one")
    func emptyFieldStays() {
        let body = RulerScale.bodyWeight(units: .metric)
        #expect(body.text(arriving: 800, over: "", resting: 80) == nil)
        #expect(body.text(arriving: 801, over: "", resting: 80) == "80.1")
    }

    @Test("a value off the ruler stands at its end, however big it is")
    func offTheEnds() {
        let body = RulerScale.bodyWeight(units: .metric)
        #expect(body.text(at: body.mark(nearest: 0)) == "0.1")
        #expect(body.text(at: body.mark(nearest: 9_000)) == "700")
        #expect(body.mark(nearest: decimal("99999999999999999999999999")) == body.marks.upperBound)
    }

    @Test("both ends of the body weight ruler can be saved", arguments: [UnitsPreference.metric, .imperial])
    func bodyWeightEndsAreValid(units: UnitsPreference) throws {
        let scale = RulerScale.bodyWeight(units: units)
        let today = CalendarDate(year: 2027, month: 1, day: 2)
        for mark in [scale.marks.lowerBound, scale.marks.upperBound] {
            let entry = try BodyWeightDraft(date: today, weight: scale.text(at: mark)).entry(today: today, units: units)
            #expect(BodyWeightDraft.weight.contains(entry.weight))
        }
    }

    @Test("a range that starts between two marks starts at the next one")
    func firstMark() {
        let scale = RulerScale(range: 1...10, step: decimal("2.5"), named: 2)
        #expect(scale.marks == 1...4)
        #expect(scale.text(at: 1) == "2.5")
    }
}
