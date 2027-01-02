import FittCore
import SwiftUI

/// The bar with the plates for a weight, seen from the side: one end of it, as
/// both are loaded alike. Under it, the plates in words. The words are always
/// there; the bar is drawn for the exercise being done, so a workout stays short.
struct BarView: View {
    let load: PlateLoad
    let isDrawn: Bool
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            // At accessibility sizes the words need the room.
            if isDrawn, !typeSize.isAccessibilitySize {
                // It comes once the row has made room, and goes first: between, it would lie over the words.
                LoadedBar(load: load).entrance(.asymmetric(
                    insertion: .opacity.animation(.easeOut(duration: 0.2).delay(0.2)),
                    removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
            line
                .font(.footnote.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Theme.textSecondary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: .infinity)
        }
        .accessibilityElement()
        .accessibilityLabel(Self.spoken(load))
    }

    @ViewBuilder
    private var line: some View {
        if typeSize.isAccessibilitySize {
            Text(Self.words(load))
        } else {
            // The blank line holds the height. Long words shrink inside it, and a
            // change of height would move the ruler under the finger.
            Text(" ")
                .frame(maxWidth: .infinity)
                .overlay { Text(Self.words(load)).lineLimit(1).minimumScaleFactor(0.6) }
        }
    }

    /// "Each side 31.25 kg: 25 + 5 + 1.25", and what the plates leave open.
    nonisolated static func words(_ load: PlateLoad) -> String {
        let plates = load.groups.map { $0.count == 1 ? $0.size.formatted() : "\($0.count) × \($0.size.formatted())" }
        return text(load, plates: plates.joined(separator: " + ")) { _ in load.units.weightLabel }
    }

    nonisolated static func spoken(_ load: PlateLoad) -> String {
        let plates = load.groups.map { $0.count == 1 ? $0.size.formatted() : "\($0.count) times \($0.size.formatted())" }
        return text(load, plates: plates.joined(separator: ", ")) { load.units.weightName(plural: $0 != 1) }
    }

    /// `unit` gives the unit that goes with a number.
    nonisolated private static func text(_ load: PlateLoad, plates: String, unit: (Decimal) -> String) -> String {
        func amount(_ weight: Decimal) -> String { "\(weight.formatted()) \(unit(weight))" }
        if load.isLighterThanBar { return "The bar alone is \(amount(load.bar))" }
        let loaded = load.plates.isEmpty ? "Empty bar, \(amount(load.bar))" : "Each side \(amount(load.perSide)): \(plates)"
        return load.missing == 0 ? loaded : "\(loaded), \(amount(load.missing)) short"
    }
}

/// Where each plate sits on the sleeve.
struct PlateLayout: Equatable {
    struct Place: Equatable, Identifiable {
        /// The size and its count, so a plate keeps its place while others come and go.
        let id: String
        /// Where its inner face stands on the sleeve, counted from the collar.
        let x: CGFloat
        let width: CGFloat
        let height: CGFloat
        var isFull: Bool { height == PlateLayout.full }
        /// Changes with the place, for a plate that must not travel to a new one.
        var spot: String { "\(id)@\(x)" }
    }

    /// More plates than this do not tell the eye anything. The words name them all.
    static let most = 10
    static let gap: CGFloat = 2
    let places: [Place]

    /// Plates from the collar out. They get thinner together when `room` is short.
    init(load: PlateLoad, room: CGFloat) {
        let shown = load.plates.prefix(Self.most)
        let looks = shown.map { Self.look($0, units: load.units) }
        let widths = looks.map(\.width)
        let wanted = widths.reduce(0, +)
        let free = max(0, room - Self.gap * CGFloat(shown.count))
        let squeeze = wanted > free ? free / wanted : 1
        var x: CGFloat = 0
        var seen: [Decimal: Int] = [:]
        places = zip(shown, looks).map { size, look in
            let place = Place(id: "\(size)-\(seen[size, default: 0])", x: x, width: look.width * squeeze, height: look.height)
            seen[size, default: 0] += 1
            x += place.width + Self.gap
            return place
        }
    }

    /// Full plates, 20 and 25 kg or 45 lb, are as tall as in a gym. Smaller ones
    /// step down with their weight.
    private static func look(_ size: Decimal, units: UnitsPreference) -> (width: CGFloat, height: CGFloat) {
        switch units {
        case .metric:
            switch size {
            case 25...: (13, full)
            case 20...: (11, full)
            case 15...: (10, 58)
            case 10...: (10, 48)
            case 5...: (8, 37)
            case 2...: (7, 29)
            default: (6, 23)
            }
        case .imperial:
            switch size {
            case 45...: (14, full)
            case 35...: (13, 60)
            case 25...: (12, 52)
            case 10...: (10, 42)
            case 5...: (8, 34)
            default: (7, 27)
            }
        }
    }

    private static let full: CGFloat = 68
}

/// Tells one change of weight from a ruler that runs.
struct SingleChange {
    /// A weight that held this long before it changed was not running.
    static let hold: Duration = .milliseconds(200)
    private var last: ContinuousClock.Instant?

    mutating func isSingle(at now: ContinuousClock.Instant) -> Bool {
        defer { last = now }
        return last.map { now - $0 >= Self.hold } ?? true
    }
}

/// The bar seen from a little past its end, so the plate put on last is in front.
private struct LoadedBar: View {
    let load: PlateLoad
    /// What is drawn. It follows `load`, and only a single change slides plates:
    /// while the ruler runs, plates on their way on and off would pile up.
    @State private var shown: PlateLoad
    @State private var change = SingleChange()
    /// Counts the slides cut short. Each gives a new bar, without what still moved.
    @State private var cuts = 0
    @State private var slides = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(load: PlateLoad) {
        self.load = load
        _shown = State(initialValue: load)
    }

    /// Where the collar ends and the first plate stands.
    private static let start: CGFloat = 68
    private static let height: CGFloat = 72

    var body: some View {
        GeometryReader { proxy in
            let layout = PlateLayout(load: shown, room: proxy.size.width - Self.start - 40)
            ZStack(alignment: .leading) {
                Steel(width: Self.start, height: 9)
                Steel(width: 15, height: 24).offset(x: Self.start - 14)
                Steel(width: max(0, proxy.size.width - Self.start + 4), height: Plate.sleeve).offset(x: Self.start - 4)
                ForEach(Array(layout.places.enumerated()), id: reduceMotion ? \.element.spot : \.element.id) { index, place in
                    Plate(width: place.width, height: place.height, isFull: place.isFull)
                        .entrance(.asymmetric(
                            insertion: .offset(x: 70).combined(with: .opacity),
                            // While the ruler runs, a plate that still fades would lie over the next one.
                            removal: slides ? .opacity.animation(.easeOut(duration: 0.1)) : .identity))
                        .offset(x: Self.start + place.x - Plate.bulge(place.height) / 2)
                        .zIndex(Double(index))
                }
            }
            .frame(maxHeight: .infinity)
            .id(cuts)
        }
        .frame(height: Self.height)
        .onChange(of: load) { _, new in
            let isSingle = change.isSingle(at: .now)
            // A plate that still slides would land beside its new place.
            if slides, !isSingle { cuts += 1 }
            slides = isSingle
            withAnimation(isSingle ? Theme.animation(reduceMotion: reduceMotion) : nil) { shown = new }
        }
    }
}

/// A round piece of steel lit from above, with its end on the right.
private struct Steel: View {
    let width: CGFloat
    let height: CGFloat

    static let light = LinearGradient(
        stops: [
            .init(color: Color(hex: 0x6B7484), location: 0), .init(color: Color(hex: 0xF1F4F9), location: 0.25),
            .init(color: Color(hex: 0x99A2B1), location: 0.55), .init(color: Color(hex: 0x2C323C), location: 1),
        ],
        startPoint: .top, endPoint: .bottom)

    var body: some View {
        let end = Plate.bulge(height)
        Barrel(bulge: end)
            .fill(Self.light)
            .overlay(alignment: .trailing) {
                Ellipse()
                    .fill(LinearGradient(colors: [Color(hex: 0xD7DDE7), Color(hex: 0x7C8596)], startPoint: .top, endPoint: .bottom))
                    .frame(width: end)
            }
            .frame(width: width, height: height)
    }
}

/// One plate, turned a little so its outer face shows. Full plates are lime.
private struct Plate: View {
    /// How far it takes up the sleeve. Its round face stands out on both sides.
    let width: CGFloat
    let height: CGFloat
    let isFull: Bool

    /// How thick the part of the bar is that carries the plates.
    static let sleeve: CGFloat = 13
    /// How wide something round and this tall looks from this angle.
    static func bulge(_ height: CGFloat) -> CGFloat { height * 0.34 }

    private var rim: [Gradient.Stop] {
        isFull
            ? [.init(color: Color(hex: 0xF0FFAD), location: 0), .init(color: Theme.accent, location: 0.3), .init(color: Color(hex: 0x587100), location: 1)]
            : [.init(color: Color(hex: 0xA3ADBD), location: 0), .init(color: Color(hex: 0x5A6374), location: 0.25), .init(color: Color(hex: 0x1A1E26), location: 1)]
    }

    var body: some View {
        let face = Self.bulge(height)
        ZStack(alignment: .trailing) {
            Barrel(bulge: face)
                .fill(LinearGradient(stops: rim, startPoint: .top, endPoint: .bottom))
            Ellipse()
                .fill(LinearGradient(colors: [Color(hex: 0x747E90), Color(hex: 0x3A414E), Color(hex: 0x1A1E26)], startPoint: .topLeading, endPoint: .bottomTrailing))
                .overlay { Ellipse().strokeBorder(Theme.specular, lineWidth: 1) }
                .overlay { Ellipse().strokeBorder(.black.opacity(0.4), lineWidth: 1.5).scaleEffect(0.74) }
                .overlay { Ellipse().fill(Theme.canvas).frame(width: 7, height: 17) }
                .frame(width: face)
            // The bar comes out of the hole, in front of this half of the face.
            Barrel(bulge: Self.bulge(Self.sleeve))
                .fill(Steel.light)
                .frame(width: (face + Self.bulge(Self.sleeve)) / 2, height: Self.sleeve)
        }
        .frame(width: width + face, height: height)
    }
}

/// The side of a cylinder that lies down: straight above and below, round at both ends.
private struct Barrel: Shape {
    let bulge: CGFloat

    func path(in rect: CGRect) -> Path {
        var path = Path(ellipseIn: CGRect(x: rect.minX, y: rect.minY, width: bulge, height: rect.height))
        path.addRect(rect.insetBy(dx: bulge / 2, dy: 0))
        path.addEllipse(in: CGRect(x: rect.maxX - bulge, y: rect.minY, width: bulge, height: rect.height))
        return path
    }
}

#if DEBUG
#Preview("Bar") {
    VStack(spacing: Theme.Space.l) {
        ForEach([20, 60, 82.5, 142.5, 300], id: \.self) { (weight: Decimal) in
            BarView(load: PlateLoad(weight: weight, units: .metric), isDrawn: true).card()
        }
    }
    .padding()
    .fittTheme()
}
#endif
