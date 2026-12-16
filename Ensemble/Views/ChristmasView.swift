import SwiftUI

/// The Christmas theme's extra: soft snow falling over the window.
/// Clicks, drags and drops pass straight through it.
struct ChristmasOverlay: View {
    var body: some View {
        SnowfallView().allowsHitTesting(false)
    }
}

/// Faint snowflakes that start at the top of the window, drift down, and fade out as they
/// reach the bottom. Small and see-through so songs and text stay easy to read.
struct SnowfallView: View {
    private struct Flake {
        let x, speed, size, phase, offset, opacity, spin: Double
    }

    private let flakes: [Flake] = (0..<90).map { i -> Flake in
        func r(_ k: Double) -> Double {
            let v = sin(Double(i) * 12.9898 + k * 78.233) * 43758.5453
            return v - v.rounded(.down)
        }
        return Flake(x: r(1), speed: 16 + r(2) * 26, size: 4 + r(3) * 6,
                     phase: r(4) * 6.28, offset: r(5), opacity: 0.25 + r(6) * 0.25,
                     spin: (r(7) - 0.5) * 0.8)
    }

    /// A six-armed snowflake with a pair of little branches on each arm, radius 1.
    private static let unit: Path = {
        var path = Path()
        for k in 0..<6 {
            let a = Double(k) * .pi / 3
            let tip = CGPoint(x: cos(a), y: sin(a))
            path.move(to: .zero)
            path.addLine(to: tip)
            let mid = CGPoint(x: tip.x * 0.6, y: tip.y * 0.6)
            for side in [-1.0, 1.0] {
                let b = a + side * .pi / 4
                path.move(to: mid)
                path.addLine(to: CGPoint(x: mid.x + cos(b) * 0.38, y: mid.y + sin(b) * 0.38))
            }
        }
        return path
    }()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                for f in flakes {
                    // 0 at the top of the window, 1 at the bottom; then it starts over at the top.
                    let progress = ((t * f.speed) / size.height + f.offset).truncatingRemainder(dividingBy: 1)
                    let y = progress * size.height
                    let x = f.x * size.width + sin(t * 0.7 + f.phase) * 14
                    // Fade out over the last stretch so flakes vanish before the bottom edge.
                    let fade = progress < 0.82 ? 1.0 : max(0, (1 - progress) / 0.18)
                    var c = context
                    c.translateBy(x: x, y: y)
                    c.rotate(by: .radians(t * f.spin + f.phase))
                    c.stroke(Self.unit.applying(CGAffineTransform(scaleX: f.size, y: f.size)),
                             with: .color(.white.opacity(f.opacity * fade)),
                             style: StrokeStyle(lineWidth: max(0.8, f.size / 9), lineCap: .round))
                }
            }
        }
    }
}
