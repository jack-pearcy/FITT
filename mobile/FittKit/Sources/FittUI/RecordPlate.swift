import SwiftUI
#if os(iOS)
import UIKit
#endif

/// A weight plate with a new record on it. It turns in once, a finger can turn
/// it, and it comes back to rest on the side that is nearer. A picture only: what
/// it says is also in the card below it.
struct RecordPlate: View {
    let weight: String
    let date: Date

    /// When to start the milestone, so its last and strongest tap meets the landing.
    static let leadIn: Duration = .milliseconds(450)
    /// Where the plate rests: turned a little, so its edge shows.
    nonisolated private static let restingTurn = -24.0
    /// Before it turned in: a whole turn back.
    @State private var turn = RecordPlate.restingTurn - 360
    @State private var isIn = false
    /// How far the plate was turned when the finger took it.
    @State private var held: Double?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // Under Reduce Motion it is already in place and only fades in.
        let isPlaced = isIn || reduceMotion
        Disc(turn: isPlaced && !isIn ? Self.restingTurn : turn, weight: weight, date: date.formatted(date: .abbreviated, time: .omitted))
            // As one picture, or its far side shines through while it fades in.
            .compositingGroup()
            .scaleEffect(isPlaced ? 1 : 0.7)
            .offset(y: isPlaced ? 0 : -40)
            .opacity(isIn ? 1 : 0)
            .frame(width: Disc.size + Disc.thickness, height: Disc.size)
            .background(alignment: .bottom) { Floor().offset(y: 22).opacity(isIn ? 1 : 0) }
            .padding(.bottom, Theme.Space.xl)
            #if os(iOS)
            .overlay {
                SidewaysDrag { moved in
                    let from = held ?? turn
                    held = from
                    turn = from + moved * 0.9
                } ended: {
                    held = nil
                    // Under Reduce Motion it is back at once: even a short ease would be a fast turn.
                    withAnimation(reduceMotion ? nil : .spring(response: 0.5, dampingFraction: 0.7)) {
                        turn = Self.rest(nearest: turn)
                    }
                }
            }
            #endif
            .onAppear {
                guard !reduceMotion else {
                    turn = Self.restingTurn
                    withAnimation(Theme.calm) { isIn = true }
                    return
                }
                withAnimation(.spring(response: 0.75, dampingFraction: 0.8).delay(0.1)) {
                    turn = Self.restingTurn
                    isIn = true
                }
            }
    }

    /// The nearest turn at which the front or the back faces the eye.
    nonisolated static func rest(nearest turn: Double) -> Double {
        ((turn - restingTurn) / 180).rounded() * 180 + restingTurn
    }

    /// The same turn, but never closer than a degree to edge on: there the flat
    /// slices have no width and the plate would be gone for a moment.
    nonisolated static func clearOfEdge(_ turn: Double) -> Double {
        let edge = ((turn - 90) / 180).rounded() * 180 + 90
        guard abs(turn - edge) < 1 else { return turn }
        return edge + (turn < edge ? -1 : 1)
    }
}

/// The plate at one moment of its turn: thin round slices beside each other, the
/// nearest drawn last. Cheaper than a 3D scene, and as sharp as any other shape.
private struct Disc: View, Animatable {
    /// Degrees around the upright axis. The front faces the eye at 0.
    var turn: Double
    let weight: String
    let date: String

    static let size: CGFloat = 190
    static let thickness: CGFloat = 22
    private static let slices = 12
    /// The plate leans back a little, so the light falls on its upper edge.
    private static let lean = 8.0 * .pi / 180

    nonisolated var animatableData: Double {
        get { turn }
        set { turn = newValue }
    }

    var body: some View {
        let angle = RecordPlate.clearOfEdge(turn) * .pi / 180
        let isFront = cos(angle) >= 0
        ZStack {
            // Near edge on the slices are so narrow that gaps show between them.
            Rectangle().fill(Self.rim)
                .frame(width: Self.thickness * abs(sin(angle)),
                       height: Self.size - Self.thickness * abs(cos(angle)) * sin(Self.lean))
            ForEach(0..<Self.slices, id: \.self) { index in
                // From the far side of the plate to the near one, whichever that is.
                let depth = (CGFloat(index) / CGFloat(Self.slices - 1) - 0.5) * Self.thickness * (isFront ? 1 : -1)
                slice(isNear: index == Self.slices - 1, isEdge: index == 0 || index >= Self.slices - 2, isFront: isFront)
                    .rotation3DEffect(.radians(angle), axis: (x: 0, y: 1, z: 0), perspective: 0.25)
                    .offset(x: depth * sin(angle), y: -depth * cos(angle) * sin(Self.lean))
            }
        }
        .frame(width: Self.size, height: Self.size)
    }

    @ViewBuilder
    private func slice(isNear: Bool, isEdge: Bool, isFront: Bool) -> some View {
        if isNear {
            face(isFront: isFront)
        } else {
            Circle().fill(isEdge ? Self.edge : Self.rim)
        }
    }

    private static let rim = LinearGradient(
        colors: [0xA3ADBD, 0x596272, 0x2F3540].map { Color(hex: $0) }, startPoint: .top, endPoint: .bottom)
    private static let edge = LinearGradient(colors: [Theme.accentTop, Theme.accentSide], startPoint: .top, endPoint: .bottom)

    /// Turned steel: the light fans out from the hub.
    private static let steel = AngularGradient(
        colors: [0x3D4553, 0x737D8F, 0x343B48, 0x535D6E, 0x8C96A8, 0x343B48, 0x5F697A, 0x3D4553].map { Color(hex: $0) },
        center: .center, angle: .degrees(-70))

    private func face(isFront: Bool) -> some View {
        ZStack {
            Circle().fill(Self.steel)
            // Darker toward the bottom, as the light comes from above.
            Circle().fill(LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom))
            Circle().strokeBorder(Color(hex: 0x7B8595), lineWidth: 6)
            Circle().strokeBorder(Theme.accent, lineWidth: 5).padding(6)
            Circle().strokeBorder(Theme.specular, lineWidth: 1.5)
            hub
            VStack {
                Text(isFront ? weight : "FITT")
                    .font(.system(size: 26, weight: .heavy, design: .rounded))
                    .monospacedDigit()
                    .lineLimit(1)
                    .minimumScaleFactor(0.5)
                    .frame(width: 120)
                Spacer()
                Text(isFront ? "New record" : date)
                    .font(.system(size: 13, weight: .bold))
            }
            .foregroundStyle(Theme.textPrimary)
            .shadow(color: .black.opacity(0.8), radius: 1, y: 1)
            .padding(.vertical, 27)
        }
        // The back is seen from behind, which would mirror its words.
        .scaleEffect(x: isFront ? 1 : -1)
    }

    private var hub: some View {
        ZStack {
            Circle().fill(Color(hex: 0x39404D)).frame(width: 46)
            Circle().fill(Color(hex: 0xAEB6C4)).frame(width: 33)
            Circle().fill(Theme.canvas).frame(width: 22)
        }
    }
}

#if os(iOS)
/// A drag to the left or right. One that starts up or down is left to the page:
/// SwiftUI's own drag would take that too, and the page could not be scrolled
/// from here.
private struct SidewaysDrag: UIViewRepresentable {
    /// How far the finger is from where it began, in points.
    let moved: (CGFloat) -> Void
    /// Also called when the system takes the touch away.
    let ended: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        let pan = UIPanGestureRecognizer(target: context.coordinator, action: #selector(Coordinator.panned))
        pan.delegate = context.coordinator
        view.addGestureRecognizer(pan)
        return view
    }

    func updateUIView(_ view: UIView, context: Context) { context.coordinator.drag = self }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var drag: SidewaysDrag

        init(_ drag: SidewaysDrag) { self.drag = drag }

        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return true }
            let speed = pan.velocity(in: pan.view)
            return abs(speed.x) > abs(speed.y)
        }

        @objc func panned(_ pan: UIPanGestureRecognizer) {
            switch pan.state {
            case .began, .changed: drag.moved(pan.translation(in: pan.view).x)
            case .ended, .cancelled, .failed: drag.ended()
            default: break
            }
        }
    }
}
#endif

/// The soft shadow the plate stands on.
private struct Floor: View {
    var body: some View {
        Ellipse()
            .fill(EllipticalGradient(colors: [.black.opacity(0.55), .clear]))
            .frame(width: 170, height: 22)
    }
}

#if DEBUG
#Preview("Record plate") {
    RecordPlate(weight: "104 kg", date: Date(timeIntervalSince1970: 1_790_000_000)).canvas().fittTheme()
}
#endif
