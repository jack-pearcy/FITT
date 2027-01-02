import FittCore
import SwiftUI

/// Sets a number by scrolling a ruler sideways under a fixed needle. It always
/// stops on a mark, and each mark that passes is a light step.
///
/// The number itself is shown and typed in a field beside it. A typed number
/// between two marks stays as typed: the ruler stands at the nearest mark and
/// changes the number only when a finger moves it.
///
/// It is an extra way in, never the only one. Before iOS 18 a scroll view does
/// not tell a finger from its own moves, and at accessibility sizes the field
/// needs the room, so there it takes no space at all.
struct RulerPicker: View {
    let scale: RulerScale
    /// The number as form text. Empty until there is one.
    @Binding var text: String
    /// Where the ruler stands while `text` holds no number.
    var resting: Decimal = 0
    /// What VoiceOver calls it, with the unit.
    let spokenName: String
    @Environment(\.dynamicTypeSize) private var typeSize

    var body: some View {
        if #available(iOS 18, macOS 15, *), !typeSize.isAccessibilitySize {
            Ruler(scale: scale, text: $text, resting: resting, spokenName: spokenName)
        }
    }
}

@available(iOS 18, macOS 15, *)
private struct Ruler: View {
    let scale: RulerScale
    @Binding var text: String
    let resting: Decimal
    let spokenName: String

    /// The mark under the needle.
    @State private var mark: Int?
    /// Lets through at most one step every 50 ms, so a fast throw is a row of
    /// steps and not one long buzz.
    @State private var gate = StepGate()
    /// Knows whether a finger or the ruler itself brought a mark to the needle.
    @State private var grip = RulerGrip()
    /// Nil in the previews, which then stay silent.
    @Environment(HapticEvents.self) private var haptics: HapticEvents?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private static let markWidth: CGFloat = 11
    private static let height: CGFloat = 60

    /// The mark the ruler should stand at for the text as it is.
    private var target: Int { scale.mark(for: text, resting: resting) }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(scale.marks, id: \.self) { mark in
                        RulerMark(name: scale.isNamed(mark) ? scale.text(at: mark) : nil)
                            .frame(width: Self.markWidth, height: Self.height)
                            .drum(width: width, flat: reduceMotion)
                    }
                }
                .scrollTargetLayout()
            }
            .contentMargins(.horizontal, max(0, (width - Self.markWidth) / 2), for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollTargetBehavior(StopOnMark(width: Self.markWidth))
            // Inside the margins there is room for one mark, so its leading edge is its
            // place. With `.center` the margin counts twice and the ruler stands beside it.
            .scrollPosition(id: $mark, anchor: .leading)
            .coordinateSpace(.named(Drum.space))
            .onScrollPhaseChange { _, phase in
                switch phase {
                case .tracking, .interacting: grip.hold = .finger
                // The throw and its stop on a mark still belong to the finger.
                case .decelerating: if grip.hold == .finger { grip.hold = .thrown }
                case .idle, .animating: grip.hold = .free
                @unknown default: grip.hold = .free
                }
            }
            .onScrollGeometryChange(for: Int.self) { [width = Self.markWidth] scroll in
                Int(((scroll.contentOffset.x + scroll.contentInsets.leading) / width).rounded())
            } action: { _, place in
                grip.stands(at: scale.marks.lowerBound + place)
            }
            .mask { SoftEnds() }
        }
        .frame(height: Self.height)
        .background { SunkenSurface(shape: shape) }
        .clipShape(shape)
        .overlay { Needle() }
        .onAppear {
            // A row that comes back may have left in the middle of a throw.
            grip = RulerGrip()
            mark = target
        }
        .onChange(of: mark) { _, new in
            guard let new, let passed = scale.text(arriving: new, over: text, resting: resting) else { return }
            guard grip.takes(at: .now) else {
                // The ruler was on its way to the number and is sent there again.
                mark = target
                return
            }
            text = passed
            if gate.opens(at: .now) { haptics?.play(.step) }
        }
        // A tap on plus or a typed number moves the ruler along.
        .onChange(of: target) { _, new in
            guard mark != new else { return }
            grip.sent(to: new, at: .now)
            // One mark glides. Further would pass marks that are not laid out yet,
            // and an animated scroll gets lost among them.
            let isNext = mark.map { abs(new - $0) == 1 } ?? false
            withAnimation(isNext ? Theme.animation(reduceMotion: reduceMotion) : nil) { mark = new }
        }
        // The margins of the scroll view count into its frame, which would put the
        // focus of VoiceOver past the edge of the screen.
        .contentShape(.accessibility, Rectangle())
        .accessibilityElement()
        .accessibilityLabel(spokenName)
        .accessibilityValue(text.isEmpty ? "Not set, starts at \(scale.text(at: target))" : text)
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: step(1)
            case .decrement: step(-1)
            @unknown default: break
            }
        }
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: Theme.rowRadius, style: .continuous) }

    private func step(_ by: Int) {
        let next = min(max(target + by, scale.marks.lowerBound), scale.marks.upperBound)
        guard next != target else { return }
        text = scale.text(at: next)
        haptics?.play(.step)
    }
}

/// Ends every scroll on a whole mark. `.viewAligned` guesses the place of marks it
/// has not drawn yet, so after a fast throw it came to rest between two.
struct StopOnMark: ScrollTargetBehavior {
    let width: CGFloat

    func updateTarget(_ target: inout ScrollTarget, context: TargetContext) {
        target.rect.origin.x = Self.stop(nearest: target.rect.origin.x, width: width)
    }

    nonisolated static func stop(nearest x: CGFloat, width: CGFloat) -> CGFloat { (x / width).rounded() * width }
}

/// Decides whether a mark under the needle sets the number. Only a finger sets it:
/// a ruler that moves by itself follows a number that is already there.
struct RulerGrip {
    enum Hold {
        /// Nobody moves the ruler, or it moves by itself.
        case free
        case finger
        /// The finger let go and the ruler still runs.
        case thrown
    }

    /// How long the ruler may take to reach a number. After that it counts as
    /// there, so a landing nobody reports cannot leave it dead.
    static let patience: Duration = .milliseconds(400)
    var hold = Hold.free
    private var awaited: (mark: Int, until: ContinuousClock.Instant)?

    /// The ruler goes to a mark by itself. A newer number ends the claim of a
    /// throw that still runs. A finger on the ruler keeps its own.
    mutating func sent(to mark: Int, at now: ContinuousClock.Instant) {
        awaited = (mark, now + Self.patience)
        if hold == .thrown { hold = .free }
    }

    /// The ruler stands at a mark.
    mutating func stands(at mark: Int) {
        if awaited?.mark == mark { awaited = nil }
    }

    /// Whether the mark that arrives now is the finger's.
    mutating func takes(at now: ContinuousClock.Instant) -> Bool {
        if let awaited, now < awaited.until { return false }
        awaited = nil
        return hold != .free
    }
}

/// Lets the marks melt away over the last points of both ends, so a number is
/// never cut.
private struct SoftEnds: View {
    var body: some View {
        HStack(spacing: 0) {
            LinearGradient(colors: [.clear, .black], startPoint: .leading, endPoint: .trailing).frame(width: Theme.Space.l)
            Color.black
            LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Theme.Space.l)
        }
    }
}

/// Opens at most once every 50 ms.
struct StepGate {
    static let gap: Duration = .milliseconds(50)
    private var last: ContinuousClock.Instant?

    mutating func opens(at now: ContinuousClock.Instant) -> Bool {
        if let last, now - last < Self.gap { return false }
        last = now
        return true
    }
}

/// One mark: short, or long with its number under it.
private struct RulerMark: View {
    let name: String?

    var body: some View {
        VStack(spacing: Theme.Space.xs) {
            Capsule()
                .fill(name == nil ? Theme.textSecondary.opacity(0.55) : Theme.textPrimary)
                .frame(width: 2, height: name == nil ? 14 : 24)
            if let name {
                Text(name)
                    .font(.caption2.weight(.semibold))
                    .dynamicTypeSize(...DynamicTypeSize.xxLarge)
                    .monospacedDigit()
                    .foregroundStyle(Theme.textSecondary)
                    .fixedSize()
                    // The number is wider than its mark and must not push the next one.
                    .frame(width: 0)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
        .padding(.top, Theme.Space.s)
    }
}

/// The accent line the marks pass under.
private struct Needle: View {
    var body: some View {
        Capsule()
            .fill(Theme.accent)
            .frame(width: 3, height: 32)
            .shadow(color: Theme.accent.opacity(0.5), radius: 4)
            .frame(maxHeight: .infinity, alignment: .top)
            .padding(.top, Theme.Space.xs)
            .allowsHitTesting(false)
    }
}

/// Where a mark of a flat row sits once the row is laid around a drum.
enum Drum {
    /// How far the drum is turned at the edge of the ruler, in radians. Below a
    /// quarter turn, so the marks reach the edge before they are gone.
    static let edge = 1.25
    /// The ruler from edge to edge. The space of a scroll view begins after its
    /// margins, so it has its zero at the needle and not at the left edge.
    static let space = "ruler"

    /// `place` runs from -1 at the left edge over 0 at the needle to 1 at the
    /// right edge. `shift` is how far to move the mark, in halves of the ruler.
    nonisolated static func look(at place: Double) -> (shift: Double, width: Double, opacity: Double) {
        let held = min(max(place, -1), 1)
        let angle = held * edge
        return (sin(angle) / sin(edge) - held, cos(angle), 0.15 + 0.85 * cos(angle))
    }
}

private extension View {
    /// Turns a mark with the drum: marks crowd together, narrow and fade toward
    /// the ends. Under Reduce Motion the ruler is flat.
    func drum(width: CGFloat, flat: Bool) -> some View {
        visualEffect { content, proxy in
            let half = max(1, width / 2)
            let place = Double((proxy.frame(in: .named(Drum.space)).midX - half) / half)
            let look = flat ? (shift: 0, width: 1, opacity: 1) : Drum.look(at: place)
            return content
                .scaleEffect(x: look.width)
                .opacity(look.opacity)
                .offset(x: look.shift * half)
        }
    }
}

#if DEBUG
private struct RulerPreview: View {
    let scale: RulerScale
    @State var text: String

    var body: some View {
        VStack(spacing: Theme.Space.l) {
            Text(text.isEmpty ? "-" : text).heroMetric()
            RulerPicker(scale: scale, text: $text, spokenName: "Weight")
        }
        .card()
        .padding()
        .fittTheme()
    }
}

#Preview("Ruler, lifting") { RulerPreview(scale: .lifting(units: .metric), text: "82.5") }
#Preview("Ruler, body weight") { RulerPreview(scale: .bodyWeight(units: .metric), text: "81.6") }
#endif
