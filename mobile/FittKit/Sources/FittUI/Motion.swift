import SwiftUI

/// Motion in one place. Every animated change in the app goes through `motion`,
/// `entrance`, or `Theme.animation(_:reduceMotion:)`, so the Reduce Motion
/// setting is honored by all of them and no screen has to remember it.
extension Theme {
    /// For a tap answering back: a press, a toggle, a number that ticks.
    static let quick = Animation.spring(response: 0.24, dampingFraction: 0.86)

    /// What every animation becomes under Reduce Motion: a short fade, nothing travels.
    static let calm = Animation.easeOut(duration: 0.18)

    /// The animation to hand to `withAnimation` from an action.
    static func animation(_ animation: Animation = Theme.spring, reduceMotion: Bool) -> Animation {
        reduceMotion ? calm : animation
    }
}

private struct Motion<Value: Equatable>: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let animation: Animation
    let value: Value

    func body(content: Content) -> some View {
        content.animation(Theme.animation(animation, reduceMotion: reduceMotion), value: value)
    }
}

/// Keeps the rows of a list in place under Reduce Motion. A list slides its rows
/// on any animated change, however calm the animation, so there it gets none and
/// they change at once. What a row animates inside itself, and the fade of a whole
/// screen, still play.
struct StillRows: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content.transaction { if reduceMotion { $0.animation = nil } }
    }
}

private struct Entrance: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let transition: AnyTransition

    func body(content: Content) -> some View {
        content.transition(reduceMotion ? .opacity : transition)
    }
}

extension AnyTransition {
    /// A new row or card: it fades in while it grows the last few points to full size.
    static var settle: AnyTransition { .opacity.combined(with: .scale(scale: 0.94)) }

    /// The next step of a flow: it comes in from the side the text runs to, and
    /// the step before leaves the other way.
    static var forward: AnyTransition {
        .asymmetric(insertion: .move(edge: .trailing), removal: .move(edge: .leading)).combined(with: .opacity)
    }

    /// The first step of a flow: nothing came before it, so it only fades in.
    static var firstStep: AnyTransition {
        .asymmetric(insertion: .opacity, removal: .move(edge: .leading).combined(with: .opacity))
    }
}

extension View {
    /// Animates this view when `value` changes. Under Reduce Motion the change fades.
    /// To fade one screen into another, put it on a `ZStack` around both: a `Group`
    /// hands it to each of them, and the swap itself is then a hard cut.
    func motion<Value: Equatable>(_ animation: Animation = Theme.spring, value: Value) -> some View {
        modifier(Motion(animation: animation, value: value))
    }

    /// How this view arrives and leaves. Under Reduce Motion it only fades.
    func entrance(_ transition: AnyTransition = .settle) -> some View {
        modifier(Entrance(transition: transition))
    }
}

/// The main action of a screen: a wide accent key that sinks under the finger.
struct PrimaryButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundStyle(Theme.canvas)
            .frame(maxWidth: .infinity, minHeight: 50)
            .modifier(KeySurface(
                shape: RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous),
                tone: .accent, isPressed: configuration.isPressed))
    }
}

/// Stands in for a list that is still loading: the outline of its rows, breathing
/// slowly. Under Reduce Motion the outline holds still.
struct SkeletonList: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var dimmed = false
    var rows = 4

    var body: some View {
        VStack(spacing: Theme.Space.m) {
            ForEach(0..<rows, id: \.self) { _ in
                RoundedRectangle(cornerRadius: Theme.cardRadius, style: .continuous)
                    .fill(Theme.card)
                    .frame(height: 64)
            }
            Spacer(minLength: 0)
        }
        .padding(Theme.Space.l)
        .opacity(dimmed ? 0.45 : 1)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) {
                dimmed = true
            }
        }
        .accessibilityElement()
        .accessibilityLabel("Loading")
    }
}

/// A small accent key inside a row, such as Log beside the fields of a set.
struct PillButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundStyle(Theme.canvas)
            .padding(.horizontal, Theme.Space.m)
            .padding(.vertical, 6)
            .modifier(KeySurface(shape: Capsule(), tone: .accent, isPressed: configuration.isPressed))
    }
}

/// How far along something is: a sunken track filling from the left.
/// The fill grows from nothing when the bar first shows, and glides on a change.
struct ProgressBar: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// From 0 to 1. Anything outside is clamped.
    let fraction: Double
    /// White for a second bar beside the accent one.
    var color = Theme.accent
    @State private var shown: Double = 0

    var body: some View {
        // One reader for one bar. It is never used inside a repeated row.
        GeometryReader { proxy in
            Capsule()
                .fill(color)
                .frame(width: max(proxy.size.height, proxy.size.width * shown))
                .opacity(shown > 0 ? 1 : 0)
        }
        .frame(height: 6)
        .background(SunkenSurface(shape: Capsule()))
        .onAppear { set(fraction) }
        .onChange(of: fraction) { _, new in set(new) }
        .accessibilityHidden(true)
    }

    private func set(_ value: Double) {
        withAnimation(Theme.animation(reduceMotion: reduceMotion)) {
            shown = min(max(value, 0), 1)
        }
    }
}

private struct Ticking: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .monospacedDigit()
            .contentTransition(reduceMotion ? .opacity : .numericText())
    }
}

extension View {
    /// A number that rolls to its new value when it changes inside an animation.
    /// Under Reduce Motion the digits fade.
    func ticking() -> some View {
        modifier(Ticking())
    }

    /// A row that stands on the canvas with no card behind it, for a card or a
    /// button that brings its own surface. The list clips a row, so the space
    /// under it is where its shadow falls. Text with no shadow needs none.
    func bareRow(shadow: Bool = true) -> some View {
        self
            .listRowInsets(EdgeInsets(top: 0, leading: 0, bottom: shadow ? Theme.Space.m : 0, trailing: 0))
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
    }

    /// A section of cards, as near to its neighbors as cards are. Goes on a `Section`.
    func closeToNext() -> some View {
        #if os(iOS)
        listSectionSpacing(Theme.Space.s)
        #else
        self
        #endif
    }
}
