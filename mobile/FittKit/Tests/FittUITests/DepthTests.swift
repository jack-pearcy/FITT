import SwiftUI
import Testing
@testable import FittUI

@Suite("Depth")
@MainActor
struct DepthTests {
    /// The WCAG contrast of two solid colors, from 1 to 21.
    private func contrast(_ one: Color, _ other: Color) -> Double {
        func light(_ color: Color) -> Double {
            let solid = color.resolve(in: EnvironmentValues())
            return 0.2126 * Double(solid.linearRed) + 0.7152 * Double(solid.linearGreen) + 0.0722 * Double(solid.linearBlue)
        }
        let (a, b) = (light(one), light(other))
        return (max(a, b) + 0.05) / (min(a, b) + 0.05)
    }

    @Test("text keeps its contrast on the lightest part of every solid surface")
    func textContrast() {
        #expect(contrast(.black, .white) > 20.9)
        for surface in [Theme.canvasTop, Theme.canvas, Theme.cardTop, Theme.card, Theme.sunken, Theme.well] {
            #expect(contrast(Theme.textPrimary, surface) >= 4.5)
            #expect(contrast(Theme.textSecondary, surface) >= 4.5)
        }
        for key in [Theme.keyTop, Theme.key] {
            #expect(contrast(Theme.textPrimary, key) >= 4.5)
        }
        for key in [Theme.accentTop, Theme.accent] {
            #expect(contrast(Theme.canvas, key) >= 4.5)
        }
    }

    @Test("a list's rows are lighter than the canvas behind them, also where its light falls")
    func rowsStandOut() {
        func light(_ color: Color) -> Double { contrast(color, .black) }
        #expect(light(Theme.canvas) < light(Theme.canvasTop))
        #expect(light(Theme.canvasTop) < light(Theme.card))
        #expect(light(Theme.card) < light(Theme.cardTop))
    }

    @Test("a key sinks under the finger only, and holds still when it is off or under Reduce Motion")
    func keyTravel() {
        typealias Key = KeySurface<Circle>
        #expect(Key.sink(isPressed: false, isEnabled: true, reduceMotion: false) == 0)
        #expect(Key.sink(isPressed: true, isEnabled: true, reduceMotion: false) == Theme.keyTravel)
        #expect(Key.sink(isPressed: true, isEnabled: true, reduceMotion: true) == 0)
        #expect(Key.sink(isPressed: false, isEnabled: false, reduceMotion: false) == 0)
        #expect(Key.sink(isPressed: false, isEnabled: false, reduceMotion: true) == 0)
    }
}
