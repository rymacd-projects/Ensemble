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
        let x, speed, size, phase, offset, opacity: Double
    }

    private let flakes: [Flake] = (0..<90).map { i -> Flake in
        func r(_ k: Double) -> Double {
            let v = sin(Double(i) * 12.9898 + k * 78.233) * 43758.5453
            return v - v.rounded(.down)
        }
        return Flake(x: r(1), speed: 16 + r(2) * 26, size: 1.5 + r(3) * 3,
                     phase: r(4) * 6.28, offset: r(5), opacity: 0.18 + r(6) * 0.22)
    }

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
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: f.size, height: f.size)),
                                 with: .color(.white.opacity(f.opacity * fade)))
                }
            }
        }
    }
}
