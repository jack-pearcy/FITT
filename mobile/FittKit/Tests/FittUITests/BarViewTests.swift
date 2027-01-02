import FittCore
import Foundation
import Testing
@testable import FittUI

@Suite("Bar")
struct BarViewTests {
    private func decimal(_ text: String) -> Decimal { Decimal(string: text)! }

    private func words(_ weight: String, _ units: UnitsPreference = .metric) -> String {
        BarView.words(PlateLoad(weight: decimal(weight), units: units))
    }

    @Test("the words name the plates of one side")
    func plates() {
        #expect(words("140") == "Each side 60 kg: 2 × 25 + 10")
        #expect(words("135", .imperial) == "Each side 45 lb: 45")
    }

    @Test("the words say when there is nothing to load or something is missing")
    func edges() {
        #expect(words("20") == "Empty bar, 20 kg")
        #expect(words("15") == "The bar alone is 20 kg")
        #expect(words("81") == "Each side 30 kg: 25 + 5, 1 kg short")
        #expect(words("21") == "Empty bar, 20 kg, 1 kg short")
    }

    @Test("VoiceOver hears whole words", arguments: [
        ("140", "Each side 60 kilograms: 2 times 25, 10"),
        ("81", "Each side 30 kilograms: 25, 5, 1 kilogram short"),
    ])
    func spoken(weight: String, expected: String) {
        #expect(BarView.spoken(PlateLoad(weight: decimal(weight), units: .metric)) == expected)
    }

    @Test("every pound plate smaller than a 45 is drawn smaller")
    func poundPlates() {
        // Each of these weights takes one plate a side: 45, 35, 25, 10, 5 and 2.5.
        let places = [135, 115, 95, 65, 55, 50].flatMap { (weight: Decimal) in
            PlateLayout(load: PlateLoad(weight: weight, units: .imperial), room: 300).places
        }
        let heights = places.map(\.height)
        #expect(heights.count == 6)
        #expect(zip(heights.dropFirst(), heights).allSatisfy { $0 < $1 })
        #expect(places.map(\.isFull) == [true, false, false, false, false, false])
    }

    @Test("a heavy load stays on the sleeve, and plates never overlap", arguments: [150.0, 220, 280])
    func fits(room: Double) {
        for weight in ["60", "142.5", "300", "9999"] {
            let places = PlateLayout(load: PlateLoad(weight: decimal(weight), units: .metric), room: room).places
            #expect(places.count <= PlateLayout.most)
            #expect((places.last.map { $0.x + $0.width } ?? 0) <= room)
            #expect(zip(places.dropFirst(), places).allSatisfy { $0.x >= $1.x + $1.width })
        }
    }

    @Test("a plate keeps its name when another is added")
    func names() {
        let ids = { (weight: Decimal) in PlateLayout(load: PlateLoad(weight: weight, units: .metric), room: 200).places.map(\.id) }
        #expect(ids(120) == ["25-0", "25-1"])
        #expect(ids(140) == ["25-0", "25-1", "10-0"])
    }

    @Test("plates slide for a single change and not while the ruler runs")
    func singleChange() {
        var change = SingleChange()
        let now = ContinuousClock.now
        let slides = [0, 200, 250, 449, 649].map { change.isSingle(at: now + .milliseconds($0)) }
        #expect(slides == [true, true, false, false, true])
    }
}
