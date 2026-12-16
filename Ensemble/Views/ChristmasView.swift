import SwiftUI

/// The Christmas theme's extra: a strand of white lights across the top, with soft snow falling from it.
/// Clicks, drags and drops pass straight through it.
struct ChristmasOverlay: View {
    var body: some View {
        SnowfallView()
            .ignoresSafeArea(edges: .top)   // the strand hangs from the very top edge
            .allowsHitTesting(false)
    }
}

/// A strand of white lights across the top edge. Faint snowflakes drift out of the bulbs and fade
/// out as they reach the bottom. Small and see-through so songs and text stay easy to read.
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

    private static let bulbSpacing = 44.0
    private static let swag = 220.0

    /// Height of the wire at a given x: scallops that hang from the top edge.
    private static func wireY(_ x: Double) -> Double {
        let u = x.truncatingRemainder(dividingBy: swag) / swag
        return 6 + 14 * sin(.pi * u)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let count = max(1, Int(size.width / Self.bulbSpacing))

                // The wire.
                var wire = Path()
                wire.move(to: CGPoint(x: 0, y: Self.wireY(0)))
                var wx = 2.0
                while wx <= size.width {
                    wire.addLine(to: CGPoint(x: wx, y: Self.wireY(wx)))
                    wx += 2
                }
                context.stroke(wire, with: .color(Color(red: 0.02, green: 0.20, blue: 0.08)),
                               style: StrokeStyle(lineWidth: 1.6, lineCap: .round))

                // The bulbs, with a soft glow and a gentle twinkle.
                for i in 0..<count {
                    let bx = (Double(i) + 0.5) * size.width / Double(count)
                    let by = Self.wireY(bx) + 5
                    let twinkle = 0.78 + 0.22 * sin(t * 2.2 + Double(i) * 1.7)
                    for (radius, alpha) in [(11.0, 0.10), (7.0, 0.18)] {
                        context.fill(Path(ellipseIn: CGRect(x: bx - radius, y: by - radius,
                                                            width: radius * 2, height: radius * 2)),
                                     with: .color(.white.opacity(alpha * twinkle)))
                    }
                    context.fill(Path(ellipseIn: CGRect(x: bx - 3, y: by - 3, width: 6, height: 7)),
                                 with: .color(Color(red: 1.0, green: 0.98, blue: 0.90).opacity(twinkle)))
                }

                for f in flakes {
                    // 0 at the top of the window, 1 at the bottom; then it starts over at the top.
                    let progress = ((t * f.speed) / size.height + f.offset).truncatingRemainder(dividingBy: 1)
                    // Each flake leaves from one of the bulbs and falls to the bottom of the window.
                    let bulb = min(count - 1, Int(f.x * Double(count)))
                    let startX = (Double(bulb) + 0.5) * size.width / Double(count)
                    let startY = Self.wireY(startX) + 8
                    let y = startY + progress * (size.height - startY)
                    let x = startX + sin(t * 0.7 + f.phase) * 14 * min(1, progress * 6)
                    // Fade out over the last stretch so flakes vanish before the bottom edge.
                    let fade = min(1, progress / 0.04) * (progress < 0.82 ? 1.0 : max(0, (1 - progress) / 0.18))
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
