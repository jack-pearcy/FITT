import FittCore
import Foundation
import Testing

@Suite("Plate load")
struct PlateLoadTests {
    private func decimal(_ text: String) -> Decimal { Decimal(string: text)! }

    private func plates(_ weight: String, _ units: UnitsPreference) -> [Decimal] {
        PlateLoad(weight: decimal(weight), units: units).plates
    }

    @Test("common weights get the plates a lifter would take")
    func commonWeights() {
        #expect(plates("60", .metric) == [20])
        #expect(plates("82.5", .metric) == [25, 5, decimal("1.25")])
        #expect(plates("140", .metric) == [25, 25, 10])
        #expect(plates("135", .imperial) == [45])
        #expect(plates("225", .imperial) == [45, 45])
        #expect(plates("230", .imperial) == [45, 45, decimal("2.5")])
    }

    @Test("bar, plates and what is missing always add up to the weight", arguments: [UnitsPreference.metric, .imperial])
    func addsUp(units: UnitsPreference) {
        let scale = RulerScale.lifting(units: units)
        for mark in 0...200 {
            let weight = scale.value(at: mark)
            let load = PlateLoad(weight: weight, units: units)
            guard !load.isLighterThanBar else { continue }
            #expect(load.bar + load.perSide * 2 == weight)
            #expect(load.missing == 0)
        }
    }

    @Test("a weight no pair of plates makes says how much is missing")
    func missing() {
        let load = PlateLoad(weight: 81, units: .metric)
        #expect(load.perSide == 30)
        #expect(load.missing == 1)
    }

    @Test("the bar alone, and less than the bar")
    func bar() {
        let empty = PlateLoad(weight: 20, units: .metric)
        #expect(empty.plates.isEmpty)
        #expect(!empty.isLighterThanBar)
        let light = PlateLoad(weight: decimal("17.5"), units: .metric)
        #expect(light.plates.isEmpty)
        #expect(light.isLighterThanBar)
        #expect(light.missing == 0)
    }

    @Test("a typed number over the limit of the form stays a short list")
    func hugeNumber() {
        #expect(PlateLoad(weight: 99_999, units: .metric).plates.count < 205)
    }

    @Test("equal plates are counted together")
    func groups() {
        let groups = PlateLoad(weight: 140, units: .metric).groups
        #expect(groups.map(\.size) == [25, 10])
        #expect(groups.map(\.count) == [2, 1])
    }

    @Test("only exercises that surely use a straight bar show one")
    func barbell() {
        let uses = { Exercise(id: 1, name: $0, muscleGroup: .legs, custom: false).usesBarbell }
        for name in ["Barbell Bench Press", "Back Squat", "Romanian Deadlift", "Close Grip Bench Press", "Barbell Curl", "Paused barbell row"] {
            #expect(uses(name), "\(name)")
        }
        for name in ["Dumbbell Bench Press", "Dumbbell Romanian Deadlift", "Skull Crusher", "Hack Squat", "Leg Press", "T Bar Row", "Pull Up",
                     "EZ Barbell Curl", "Hex Barbell Deadlift", "Landmine Barbell Row"] {
            #expect(!uses(name), "\(name)")
        }
    }
}
