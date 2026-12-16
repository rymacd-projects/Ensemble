import SwiftUI

/// The Christmas theme's extra: an icicle-style strand of warm white lights hanging from the top
/// edge, with faint snow drifting down from the bulbs. Clicks, drags and drops pass through it.
struct ChristmasOverlay: View {
    var body: some View {
        SnowfallView()
            .ignoresSafeArea(edges: .top)   // the strand hangs from the very top edge
            .allowsHitTesting(false)
    }
}

/// A white main wire along the top with twisted drop strands of different lengths. Each drop
/// has little cone-tipped bulbs sticking out at angles and one bulb pointing down at the end.
/// Faint six-armed snowflakes leave from the bulbs, fall, and fade out before the bottom edge.
struct SnowfallView: View {
    private struct Flake {
        let x, speed, size, phase, offset, opacity, spin: Double
    }

    private struct Bulb {
        let base: CGPoint
        let angle: Double   // 0 = pointing straight down; positive leans to the right
    }

    private struct Drop {
        let x, top, length: Double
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

    /// A small cone-tipped mini bulb in its own space: socket at the origin, glass pointing +y.
    private static let glass: Path = {
        var p = Path()
        p.move(to: CGPoint(x: -2.4, y: 3))
        p.addLine(to: CGPoint(x: 2.4, y: 3))
        p.addQuadCurve(to: CGPoint(x: 0, y: 12), control: CGPoint(x: 2.6, y: 9.5))
        p.addQuadCurve(to: CGPoint(x: -2.4, y: 3), control: CGPoint(x: -2.6, y: 9.5))
        return p
    }()
    private static let socket = Path(CGRect(x: -2.0, y: 0, width: 4.0, height: 3.4))

    private static let dropSpacing = 42.0
    private static let lengths: [Double] = [88, 54, 74, 40, 82, 60]
    private static let bulbScale = 0.68
    private static let warm = Color(red: 1.0, green: 0.93, blue: 0.70)

    /// Height of the main wire: a very gentle sag between drops.
    private static func wireY(_ x: Double) -> Double {
        let u = x.truncatingRemainder(dividingBy: 220) / 220
        return 1.5 + 2 * sin(.pi * u)
    }

    private static func layout(width: Double) -> (drops: [Drop], bulbs: [Bulb]) {
        let n = max(1, Int(width / dropSpacing))
        var drops: [Drop] = []
        var bulbs: [Bulb] = []
        for i in 0..<n {
            let x = (Double(i) + 0.5) * width / Double(n)
            let top = wireY(x)
            let length = lengths[i % lengths.count]
            drops.append(Drop(x: x, top: top, length: length))
            var y = top + 13
            var k = i   // vary which side the first bulb leans to
            while y < top + length - 11 {
                let side = k % 2 == 0 ? 1.0 : -1.0
                bulbs.append(Bulb(base: CGPoint(x: x, y: y), angle: side * 1.1))
                y += 21
                k += 1
            }
            bulbs.append(Bulb(base: CGPoint(x: x, y: top + length), angle: 0))
        }
        return (drops, bulbs)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let (drops, bulbs) = Self.layout(width: size.width)
                let wireColor = Color(red: 0.97, green: 0.96, blue: 0.93)

                // Main wire along the top, then the drop strands, each drawn as twisted white wire.
                var main = Path()
                main.move(to: CGPoint(x: 0, y: Self.wireY(0)))
                var wx = 2.0
                while wx <= size.width {
                    main.addLine(to: CGPoint(x: wx, y: Self.wireY(wx)))
                    wx += 2
                }
                var strands = Path()
                for d in drops {
                    strands.move(to: CGPoint(x: d.x, y: d.top))
                    strands.addLine(to: CGPoint(x: d.x, y: d.top + d.length))
                }
                for wire in [main, strands] {
                    context.stroke(wire, with: .color(wireColor.opacity(0.92)),
                                   style: StrokeStyle(lineWidth: 1.3, lineCap: .round))
                    context.stroke(wire, with: .color(Color(red: 0.72, green: 0.70, blue: 0.66).opacity(0.8)),
                                   style: StrokeStyle(lineWidth: 1.1, lineCap: .butt, dash: [1.2, 1.8]))
                }

                // The bulbs: warm glow behind, white socket, warm glass with a gentle flicker.
                for (i, b) in bulbs.enumerated() {
                    let twinkle = 0.82 + 0.18 * sin(t * 2.0 + Double(i) * 2.3)
                    var c = context
                    c.translateBy(x: b.base.x, y: b.base.y)
                    c.rotate(by: .radians(-b.angle))
                    c.scaleBy(x: Self.bulbScale, y: Self.bulbScale)
                    for (radius, alpha) in [(13.0, 0.10), (8.0, 0.18)] {
                        c.fill(Path(ellipseIn: CGRect(x: -radius, y: 7 - radius, width: radius * 2, height: radius * 2)),
                               with: .color(Self.warm.opacity(alpha * twinkle)))
                    }
                    c.fill(Self.socket, with: .color(wireColor))
                    c.fill(Self.glass, with: .color(Self.warm.opacity(0.55 + 0.45 * twinkle)))
                    c.fill(Path(ellipseIn: CGRect(x: -1.1, y: 4.5, width: 2.2, height: 4)),
                           with: .color(.white.opacity(0.9 * twinkle)))
                }

                // Snow: each flake starts at the top edge, in line with a drop strand, and falls to the bottom of the window.
                guard !bulbs.isEmpty else { return }
                for f in flakes {
                    let progress = ((t * f.speed) / size.height + f.offset).truncatingRemainder(dividingBy: 1)
                    let origin = bulbs[min(bulbs.count - 1, Int(f.x * Double(bulbs.count)))]
                    // Flakes begin at the very top edge of the window, above the lights' columns.
                    let startX = origin.base.x
                    let startY = 0.0
                    let y = startY + progress * (size.height - startY)
                    let x = startX + sin(t * 0.7 + f.phase) * 14 * min(1, progress * 6)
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
