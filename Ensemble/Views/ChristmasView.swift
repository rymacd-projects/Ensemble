import SwiftUI

/// The Christmas theme's extras: falling snow, Santa flying past once a minute and, the minute
/// after, a cheeky green sprite who pops up in the corner (they take turns, one event a minute).
struct ChristmasOverlay: View {
    private enum Kind { case santa, sprite }
    private struct Event: Identifiable {
        let id = UUID()
        let kind: Kind
        let start = Date()
    }

    @State private var event: Event?

    var body: some View {
        ZStack {
            SnowfallView()
            if let event {
                switch event.kind {
                case .santa: SantaFlyBy(start: event.start).id(event.id)
                case .sprite: SpritePopUp(start: event.start).id(event.id)
                }
            }
        }
        .allowsHitTesting(false)   // never gets in the way of clicks, drags or drops
        .task { await schedule() }
    }

    /// First visit after 10 seconds so the theme shows off right away, then one a minute, alternating.
    private func schedule() async {
        try? await Task.sleep(nanoseconds: 10_000_000_000)
        var next = Kind.santa
        while !Task.isCancelled {
            event = Event(kind: next)
            try? await Task.sleep(nanoseconds: 12_000_000_000)
            event = nil
            next = (next == .santa) ? .sprite : .santa
            try? await Task.sleep(nanoseconds: 48_000_000_000)
        }
    }
}

/// Soft snowflakes drifting down the whole window.
struct SnowfallView: View {
    private struct Flake {
        let x, speed, size, phase, offset, opacity: Double
    }

    private let flakes: [Flake] = (0..<120).map { i -> Flake in
        func r(_ k: Double) -> Double {
            let v = sin(Double(i) * 12.9898 + k * 78.233) * 43758.5453
            return v - v.rounded(.down)
        }
        return Flake(x: r(1), speed: 18 + r(2) * 38, size: 2 + r(3) * 4,
                     phase: r(4) * 6.28, offset: r(5), opacity: 0.45 + r(6) * 0.5)
    }

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            Canvas { context, size in
                let t = timeline.date.timeIntervalSinceReferenceDate
                let span = size.height + 20
                for f in flakes {
                    let y = (t * f.speed + f.offset * span).truncatingRemainder(dividingBy: span) - 10
                    let x = f.x * size.width + sin(t * 0.7 + f.phase) * 16
                    context.fill(Path(ellipseIn: CGRect(x: x, y: y, width: f.size, height: f.size)),
                                 with: .color(.white.opacity(f.opacity)))
                }
            }
        }
    }
}

/// Santa, his sleigh and two reindeer crossing the top of the window.
struct SantaFlyBy: View {
    let start: Date

    var body: some View {
        GeometryReader { geo in
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
                let p = min(max(timeline.date.timeIntervalSince(start) / 9, 0), 1)
                let x = -260 + (geo.size.width + 520) * p
                let y = 80 + sin(p * 9) * 18
                HStack(spacing: -6) {
                    Text("🦌").font(.system(size: 46))
                    Text("🦌").font(.system(size: 46))
                    ZStack {
                        Text("🛷").font(.system(size: 54))
                        Text("🎅").font(.system(size: 30)).offset(x: 2, y: -18)
                    }
                }
                .shadow(color: .white.opacity(0.5), radius: 6)
                .position(x: x, y: y)
            }
        }
    }
}

/// A little green sprite that pops up in the bottom-right corner, grumbles, and ducks away.
struct SpritePopUp: View {
    let start: Date

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30)) { timeline in
            let d = timeline.date.timeIntervalSince(start)
            let rise = min(max(d / 0.7, 0), 1)
            let fall = min(max((7 - d) / 0.7, 0), 1)
            let k = min(rise, fall)
            VStack(spacing: 2) {
                Text("Bah, humbug!")
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .foregroundStyle(Color(red: 0.02, green: 0.26, blue: 0.10))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(Capsule().fill(Color.white))
                    .opacity(k)
                Text("🧌").font(.system(size: 76))
            }
            .offset(y: (1 - k) * 200)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .padding(.trailing, 28)
            .padding(.bottom, 96)
        }
    }
}
