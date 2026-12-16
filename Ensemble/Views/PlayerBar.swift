import SwiftUI

/// The Spotify-style bar pinned to the bottom of the window.
struct PlayerBar: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerService

    private var song: Song? { library.song(player.currentID) }

    var body: some View {
        HStack(spacing: 20) {
            // Now playing
            HStack(spacing: 12) {
                if let song {
                    PlayableArt(song: song, queue: [song], size: 54, radius: 8)
                        .songContextMenu(song)
                } else {
                    ArtView(song: nil, size: 54, radius: 8)
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(song?.displayName ?? "Nothing playing")
                        .font(.system(size: 14, weight: .semibold))
                        .lineLimit(1)
                    Text(subtitle)
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .frame(width: 280)

            // Controls and scrub bar
            VStack(spacing: 6) {
                HStack(spacing: 26) {
                    Button { player.shuffle.toggle() } label: {
                        Image(systemName: "shuffle")
                            .foregroundStyle(player.shuffle ? Theme.cyan : Theme.textSecondary)
                    }
                    .help("Shuffle")

                    Button { player.previous() } label: {
                        Image(systemName: "backward.fill")
                    }
                    .help("Previous (or restart)")

                    Button { player.togglePlay() } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.black)
                            .frame(width: 38, height: 38)
                            .background(Circle().fill(Theme.gradient))
                    }
                    .help("Play / pause (Space)")

                    Button { player.next() } label: {
                        Image(systemName: "forward.fill")
                    }
                    .help("Next")

                    Button { player.repeatMode = player.repeatMode.next } label: {
                        Image(systemName: player.repeatMode == .one ? "repeat.1" : "repeat")
                            .foregroundStyle(player.repeatMode == .off ? Theme.textSecondary : Theme.cyan)
                    }
                    .help("Repeat: \(player.repeatMode.rawValue)")
                }
                .buttonStyle(.plain)
                .font(.system(size: 15))
                .disabled(song == nil)

                HStack(spacing: 10) {
                    Text(formatTime(player.currentTime))
                        .frame(width: 40, alignment: .trailing)
                    ScrubBar(value: player.currentTime, total: player.duration) { player.seek(to: $0) }
                    Text(formatTime(player.duration))
                        .frame(width: 40, alignment: .leading)
                }
                .font(.system(size: 11).monospacedDigit())
                .foregroundStyle(Theme.textSecondary)
                .opacity(song == nil ? 0.4 : 1)
                .allowsHitTesting(song != nil)
            }
            .frame(maxWidth: .infinity)

            // Volume
            HStack(spacing: 8) {
                Spacer(minLength: 0)
                Image(systemName: player.volume == 0 ? "speaker.slash.fill" : "speaker.wave.2.fill")
                    .foregroundStyle(Theme.textSecondary)
                    .frame(width: 20)
                ScrubBar(value: player.volume, total: 1, live: true) { player.volume = $0 }
                    .frame(width: 110)
            }
            .frame(width: 220)
        }
        .padding(.horizontal, 22)
        .padding(.vertical, 12)
        .frame(height: 84)
        .background(
            ZStack {
                LinearGradient(colors: [Theme.panel, Theme.background], startPoint: .top, endPoint: .bottom)
                WaveBackground(isPlaying: player.isPlaying, spectrum: player.spectrum, player: player,
                               songID: player.currentID)
                    .allowsHitTesting(false)
            }
        )
    }

    private var subtitle: String {
        guard let song else { return "Space plays/pauses · Enter restarts · ←/→ skip 5s" }
        if song.bpm != nil { return "\(song.bpmText) BPM · \(song.originalName)" }
        return song.originalName
    }
}

/// The song drawn across the bottom bar. Every column is one moment of the song; the columns rise
/// from the bottom edge (left to right) when a song starts, stand as tall as the music is loud at
/// that moment, and then drop away behind the playhead as the song plays out.
struct WaveBackground: View {
    let isPlaying: Bool
    let spectrum: SpectrumData?
    let player: PlayerService
    let songID: UUID?

    @State private var startedAt = Date()

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !isPlaying && riseDone)) { timeline in
            let time = player.liveTime()
            let rise = min(1, max(0, timeline.date.timeIntervalSince(startedAt) / 1.3))
            Canvas { context, size in
                let barWidth: CGFloat = 3
                let step: CGFloat = 7
                let count = max(2, Int(size.width / step))
                let upcoming = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [Theme.blue.opacity(0.30), Theme.cyan.opacity(0.34)]),
                    startPoint: CGPoint(x: 0, y: size.height), endPoint: CGPoint(x: 0, y: 0))
                let played = GraphicsContext.Shading.color(Theme.blue.opacity(0.20))
                let head = GraphicsContext.Shading.color(Theme.cyan.opacity(0.85))

                var total = 0.0
                if let spectrum { total = Double(spectrum.frameCount) / spectrum.fps }
                let progress = total > 0 ? min(1, max(0, time / total)) : 0

                for i in 0..<count {
                    let f = Double(i) / Double(count - 1)
                    var level: CGFloat = 0
                    if let spectrum, total > 0 {
                        // Loudness of this part of the song, averaged over the pitch bands.
                        let t = f * total
                        var sum: Float = 0
                        var used: Float = 0
                        var band = 0
                        while band < spectrum.bands {
                            sum += spectrum.level(at: t, band: band)
                            used += 1
                            band += 4
                        }
                        level = CGFloat(min(1, sum / max(used, 1) * 1.6))
                    }
                    var height = 4 + level * size.height * 0.85

                    // Rising in from the bottom when the song starts.
                    let grow = min(1, max(0, (rise * 1.6 - f) / 0.6))
                    height = 3 + (height - 3) * CGFloat(grow)

                    // Dropping away once the playhead has passed.
                    let behind = progress - f
                    var shading = upcoming
                    if behind > 0 {
                        let drop = min(1, behind / 0.06)
                        height = 3 + (height - 3) * CGFloat(1 - 0.85 * drop)
                        shading = played
                    }
                    if abs(behind) < 0.006 {
                        shading = head
                        height = max(height, 6)
                    }

                    let x = CGFloat(i) * step
                    let rect = CGRect(x: x, y: size.height - height, width: barWidth, height: height)
                    context.fill(Path(roundedRect: rect, cornerRadius: barWidth / 2), with: shading)
                }
            }
        }
        .onAppear { startedAt = Date() }
        .onChange(of: songID) { _, _ in startedAt = Date() }
    }

    private var riseDone: Bool { Date().timeIntervalSince(startedAt) > 1.4 }
}
