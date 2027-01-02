import FittCore
import SwiftUI

/// Depth in one place. One light, from above, and three heights: sunken for what
/// holds something, raised for cards and keys, floating for a bar over content.
/// Screens use the styles below and never draw a shadow of their own.
extension Theme {
    /// The top of a raised surface, where the light lands. Its foot is `card`.
    static let cardTop = Color(hex: 0x1C2029)
    /// The floor of a sunken surface.
    static let sunken = Color(hex: 0x0E1014)
    /// The faint light at the top of the canvas. It stays darker than `card`, or
    /// the first section of a list would melt into it.
    static let canvasTop = Color(hex: 0x0F1216)

    /// A dark key: its lit top, its foot, and the side under it.
    static let keyTop = Color(hex: 0x2C323E)
    static let key = Color(hex: 0x20252F)
    static let keySide = Color(hex: 0x0A0C10)
    /// The same for the accent key. Its foot is `accent`.
    static let accentTop = Color(hex: 0xDCFF5C)
    static let accentSide = Color(hex: 0x7FA300)

    /// How far a key stands out, which is how far it sinks under the finger.
    static let keyTravel: CGFloat = 4

    /// Takes the place of every soft edge under Increase Contrast.
    static let hardEdge = Color.white.opacity(0.55)
}

/// A light that fades from the top edge of a surface to its foot.
private struct LitEdge<S: InsettableShape>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S
    var top: Double = 0.16

    var body: some View {
        if contrast == .increased {
            shape.strokeBorder(Theme.hardEdge, lineWidth: 1)
        } else {
            shape.strokeBorder(
                LinearGradient(colors: [.white.opacity(top), .white.opacity(0.02)], startPoint: .top, endPoint: .bottom),
                lineWidth: 1)
        }
    }
}

/// A card: lighter at the top, a light edge, and one soft shadow below.
struct RaisedSurface<S: InsettableShape>: View {
    let shape: S

    var body: some View {
        shape
            .fill(LinearGradient(colors: [Theme.cardTop, Theme.card], startPoint: .top, endPoint: .bottom)
                .shadow(.drop(color: .black.opacity(0.5), radius: 9, y: 6)))
            .overlay { LitEdge(shape: shape) }
    }
}

/// A hollow: dark, shaded at the top, with the light caught on its lower lip.
struct SunkenSurface<S: InsettableShape>: View {
    @Environment(\.colorSchemeContrast) private var contrast
    let shape: S

    var body: some View {
        shape
            .fill(Theme.sunken.shadow(.inner(color: .black.opacity(0.7), radius: 3, y: 2)))
            .overlay {
                if contrast == .increased {
                    shape.strokeBorder(Theme.hardEdge, lineWidth: 1)
                } else {
                    shape.strokeBorder(
                        LinearGradient(colors: [.clear, .white.opacity(0.1)], startPoint: .center, endPoint: .bottom),
                        lineWidth: 1)
                }
            }
    }
}

/// The canvas with the light falling on its top.
struct LitCanvas: View {
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        if contrast == .increased {
            Theme.canvas
        } else {
            LinearGradient(
                stops: [.init(color: Theme.canvasTop, location: 0), .init(color: Theme.canvas, location: 0.45)],
                startPoint: .top, endPoint: .bottom)
        }
    }
}

/// A key that stands out from its surface and sinks under the finger. Under
/// Reduce Motion it stays where it is and only dims.
struct KeySurface<S: InsettableShape>: ViewModifier {
    enum Tone { case dark, accent }

    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let shape: S
    let tone: Tone
    let isPressed: Bool

    private var sink: CGFloat { Self.sink(isPressed: isPressed, isEnabled: isEnabled, reduceMotion: reduceMotion) }

    /// Only the finger moves a key. One that is off dims where it is: keys go off
    /// and on with every set that is saved, and would all jump if they sank.
    nonisolated static func sink(isPressed: Bool, isEnabled: Bool, reduceMotion: Bool) -> CGFloat {
        isPressed && isEnabled && !reduceMotion ? Theme.keyTravel : 0
    }

    func body(content: Content) -> some View {
        content
            .background {
                shape.fill(LinearGradient(
                    colors: tone == .accent ? [Theme.accentTop, Theme.accent] : [Theme.keyTop, Theme.key],
                    startPoint: .top, endPoint: .bottom))
                    .overlay { LitEdge(shape: shape, top: tone == .accent ? 0.5 : 0.16) }
            }
            .offset(y: sink)
            .background {
                shape
                    .fill((tone == .accent ? Theme.accentSide : Theme.keySide)
                        .shadow(.drop(color: .black.opacity(0.4), radius: 4, y: 3)))
                    .offset(y: Theme.keyTravel)
            }
            .padding(.bottom, Theme.keyTravel)
            .opacity(isEnabled ? (isPressed && reduceMotion ? 0.8 : 1) : 0.4)
            .animation(Theme.animation(Theme.quick, reduceMotion: reduceMotion), value: isPressed)
    }
}

private struct FloatingBar: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    private let shape = RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)

    func body(content: Content) -> some View {
        surface(content)
            .padding(.horizontal, Theme.Space.m)
            .padding(.bottom, Theme.Space.s)
    }

    @ViewBuilder
    private func surface(_ content: Content) -> some View {
        if #available(iOS 26.0, macOS 26.0, *), !reduceTransparency {
            // The tint keeps the small label readable when a bright key scrolls under it.
            content
                .glassEffect(.regular.tint(Theme.card.opacity(0.88)), in: shape)
                .overlay { if contrast == .increased { LitEdge(shape: shape) } }
        } else {
            content
                .background { shape.fill(Theme.card.shadow(.drop(color: .black.opacity(0.5), radius: 18, y: 8))) }
                .overlay { LitEdge(shape: shape) }
        }
    }
}

extension View {
    /// A bar that floats over content with space around it, such as the rest
    /// bar: Liquid Glass where the system has it, a solid surface elsewhere.
    func floatingBar() -> some View {
        modifier(FloatingBar())
    }
}

#if DEBUG
/// Every height and every key on one screen.
private struct DepthPreview: View {
    var body: some View {
        VStack(spacing: Theme.Space.xl) {
            VStack(alignment: .leading, spacing: Theme.Space.m) {
                Text("Next up").sectionLabel()
                Text("Push").heroMetric()
                ProgressBar(fraction: 0.4)
                HStack {
                    Text("Set 1")
                    Spacer()
                    Text("80 kg × 8").monospacedDigit()
                }
                .tile()
            }
            .card()
            HStack {
                Button {} label: { Image(systemName: "minus") }.buttonStyle(StepButtonStyle())
                Button {} label: { Image(systemName: "plus") }.buttonStyle(StepButtonStyle())
                Spacer()
                Button("Log 80 kg × 8") {}.buttonStyle(PillButtonStyle())
            }
            Button("Start Workout") {}.buttonStyle(PrimaryButtonStyle())
            Button("Start Workout") {}.buttonStyle(PrimaryButtonStyle()).disabled(true)
            Spacer()
        }
        .padding(Theme.Space.l)
        .fittTheme()
        .safeAreaInset(edge: .bottom) {
            RestBar(timer: RestTimer(length: 90, now: .now), addTime: {}, skip: {})
        }
    }
}

#Preview("Depth") { DepthPreview() }
#Preview("Depth, largest text") { DepthPreview().environment(\.dynamicTypeSize, .accessibility3) }
#endif
