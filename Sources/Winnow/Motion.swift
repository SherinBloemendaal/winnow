import SwiftUI

/// The entrance of a row: it rises a little and fades in, each row a beat after the one
/// before. Only the first rows of a list take part; with Reduce Motion nothing moves.
struct Staggered: ViewModifier {
    var index: Int
    /// False once the list has made its entrance, so rows that scroll back in just appear.
    var isActive: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    private var takesPart: Bool { isActive && !reduceMotion && index < 14 }

    func body(content: Content) -> some View {
        content
            .opacity(isShown || !takesPart ? 1 : 0)
            .offset(y: isShown || !takesPart ? 0 : 10)
            .onAppear {
                guard takesPart, !isShown else { return }
                withAnimation(Theme.curve.delay(0.045 * Double(index))) { isShown = true }
            }
    }
}

extension View {
    func staggered(_ index: Int, isActive: Bool = true) -> some View {
        modifier(Staggered(index: index, isActive: isActive))
    }

    /// A single element that rises in after a delay.
    func rises(after delay: Double) -> some View {
        modifier(Rise(delay: delay))
    }
}

private struct Rise: ViewModifier {
    var delay: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isShown = false

    func body(content: Content) -> some View {
        content
            .opacity(isShown || reduceMotion ? 1 : 0)
            .offset(y: isShown || reduceMotion ? 0 : 10)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(Theme.curve.delay(delay)) { isShown = true }
            }
    }
}

/// Keeps track of whether a list has made its entrance.
struct EntranceClock {
    private(set) var isRunning = true

    /// Call from a `.task`: the entrance is over after the last row came in.
    mutating func finish() {
        isRunning = false
    }

    static let duration: Duration = .milliseconds(1300)
}

/// A number that counts up to its value when it appears. With Reduce Motion it just shows.
struct CountUp: View {
    var value: Double
    var delay: Double = 0
    var duration: Double = 0.9
    var format: (Double) -> String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown: Double = 0

    var body: some View {
        CountingText(value: reduceMotion ? value : shown, format: format)
            .onAppear { run() }
            .onChange(of: value) { run() }
            .accessibilityLabel(format(value))
    }

    private func run() {
        guard !reduceMotion else { return }
        withAnimation(.easeOut(duration: duration).delay(delay)) { shown = value }
    }
}

private struct CountingText: View, Animatable {
    var value: Double
    var format: (Double) -> String

    var animatableData: Double {
        get { value }
        set { value = newValue }
    }

    var body: some View {
        Text(format(value)).monospacedDigit()
    }
}

/// A circle and a check mark that draw themselves.
struct DrawnCheck: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var ring: CGFloat = 0
    @State private var tick: CGFloat = 0
    @State private var isShown = false

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: reduceMotion ? 1 : ring)
                .stroke(Theme.success, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(-90))
            CheckShape()
                .trim(from: 0, to: reduceMotion ? 1 : tick)
                .stroke(Theme.success, style: StrokeStyle(lineWidth: 4, lineCap: .round, lineJoin: .round))
        }
        .frame(width: 60, height: 60)
        .padding(12)
        .background(Theme.card, in: Circle())
        .scaleEffect(isShown || reduceMotion ? 1 : 0.6)
        .opacity(isShown || reduceMotion ? 1 : 0)
        .onAppear {
            guard !reduceMotion else { return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.6)) { isShown = true }
            withAnimation(.easeOut(duration: 0.7).delay(0.15)) { ring = 1 }
            withAnimation(.easeOut(duration: 0.35).delay(0.75)) { tick = 1 }
        }
        .accessibilityHidden(true)
    }
}

private nonisolated struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        // The check of the design, on its 64 point grid.
        let scale = min(rect.width, rect.height) / 64
        var path = Path()
        path.move(to: CGPoint(x: 21 * scale, y: 33 * scale))
        path.addLine(to: CGPoint(x: 29 * scale, y: 41 * scale))
        path.addLine(to: CGPoint(x: 44 * scale, y: 24 * scale))
        return path
    }
}

/// Paper snippets that fall once over the whole view. Never shown with Reduce Motion; the
/// caller also leaves it out when the user turned confetti off.
struct Confetti: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var start = Date.now
    @State private var isDone = false

    private struct Piece {
        var x: Double
        var width: Double
        var height: Double
        var color: Color
        var duration: Double
        var delay: Double
    }

    /// The same 48 pieces every time, spread by a fixed formula rather than by chance.
    private static let pieces: [Piece] = (0..<48).map { index in
        func spread(_ n: Double) -> Double {
            let x = sin(Double(index) * 12.9898 + n * 78.233) * 43758.5453
            return x - x.rounded(.down)
        }
        return Piece(
            x: spread(1),
            width: 6 + spread(2) * 6,
            height: 8 + spread(3) * 10,
            color: Theme.confetti[index % Theme.confetti.count],
            duration: 1.8 + spread(4) * 1.6,
            delay: 0.7 + spread(5) * 0.9
        )
    }

    var body: some View {
        if !reduceMotion && !isDone {
            TimelineView(.animation) { timeline in
                Canvas { context, size in
                    let elapsed = timeline.date.timeIntervalSince(start)
                    for piece in Self.pieces {
                        let progress = (elapsed - piece.delay) / piece.duration
                        guard progress > 0, progress < 1 else { continue }
                        var layer = context
                        layer.translateBy(x: piece.x * size.width, y: -24 + progress * (size.height + 48))
                        layer.rotate(by: .degrees(progress * 720))
                        let rect = CGRect(x: -piece.width / 2, y: -piece.height / 2, width: piece.width, height: piece.height)
                        layer.fill(Path(roundedRect: rect, cornerRadius: 2), with: .color(piece.color))
                    }
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
            .task {
                // The last piece lands within 5.1 seconds.
                try? await Task.sleep(for: .milliseconds(5200))
                isDone = true
            }
        }
    }
}
