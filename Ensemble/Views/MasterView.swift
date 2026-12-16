import SwiftUI
import UniformTypeIdentifiers

/// The Master tab: drop in a song to see a graph of its mix and a score out of 10 for the mix and master.
struct MasterView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var master: MasterStore
    @EnvironmentObject private var player: PlayerService
    @State private var search = ""
    @State private var dropTargeted = false
    @State private var paneSpace = 800.0
    private var maxListWidth: Double { max(160, min(520, paneSpace - 16 - 520)) }
    @AppStorage("masterListWidth") private var listWidth = 280.0

    private var songs: [Song] {
        guard !search.isEmpty else { return library.songs }
        return library.songs.filter {
            $0.displayName.localizedCaseInsensitiveContains(search) ||
            $0.originalName.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        mainBody
            .onReceive(library.$masterSongID) { id in
                guard let id, let song = library.song(id) else { return }
                master.select(song)
                library.masterSongID = nil
            }
            .alert("Couldn't enhance", isPresented: Binding(get: { master.enhanceError != nil },
                                                              set: { if !$0 { master.enhanceError = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(master.enhanceError ?? "")
            }
            .onChange(of: master.swapCount) { _, _ in player.forgetSpectrums() }
            .onAppear {
                master.learnLibrary(library.songs)
                followPlayingSong()
            }
            .onChange(of: player.currentID) { _, _ in followPlayingSong() }
            .onChange(of: player.selectedSongID) { _, id in
                // Up/Down arrows move the highlight; follow it.
                if let id, id != master.selectedID, let song = library.song(id) { master.select(song) }
            }
    }

    private var mainBody: some View {
        HStack(spacing: 0) {
            songList
                .frame(width: min(listWidth, maxListWidth))
                .background(Theme.sidebar.opacity(0.6))
            PaneDivider(width: $listWidth, minWidth: 160, maxWidth: maxListWidth, defaultWidth: 280)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .background(GeometryReader { g in
            Color.clear
                .onAppear { paneSpace = g.size.width }
                .onChange(of: g.size.width) { _, w in paneSpace = w }
        })
        .background(
            LinearGradient(colors: [Theme.blue.opacity(0.20), Theme.background],
                           startPoint: .top, endPoint: .init(x: 0.5, y: 0.35))
                .ignoresSafeArea()
        )
        .overlay {
            if dropTargeted {
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(Theme.cyan, style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                    .background(Theme.cyan.opacity(0.06))
                    .padding(10)
                    .allowsHitTesting(false)
                    .overlay {
                        Text("Drop a song to score its mix and master")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.cyan)
                    }
            }
        }
        .onDrop(of: [.fileURL, .plainText], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
    }

    /// Landing on this tab (or the music moving to the next song) jumps to the song that's playing.
    private func followPlayingSong() {
        guard let id = player.currentID, let song = library.song(id), master.external == nil || player.isPlaying else { return }
        master.select(song)
    }

    /// True when the song on screen is the one playing, so its panels can glow with the music.
    private var glowing: Bool { master.selectedID != nil && master.selectedID == player.currentID }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        if let file = providers.first(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            DropLoader.fileURLs(from: [file]) { urls in
                if let url = urls.first(where: { LibraryStore.audioExtensions.contains($0.pathExtension.lowercased()) }) {
                    master.analyzeExternal(url)
                } else {
                    library.message = "Drop an audio file (WAV, MP3, AIFF, M4A, FLAC…) to score it."
                }
            }
            return true
        }
        if let text = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) {
            _ = text.loadObject(ofClass: NSString.self) { object, _ in
                guard let string = object as? String, let id = UUID(uuidString: string) else { return }
                Task { @MainActor in
                    if let song = library.song(id) { master.select(song) }
                }
            }
            return true
        }
        return false
    }

    // MARK: - Song list

    private var songList: some View {
        VStack(alignment: .leading, spacing: 10) {
            Spacer().frame(height: 30)
            Text("Pick a song, or drop one in")
                .font(.system(size: 13, weight: .semibold))
                .padding(.horizontal, 16)
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.textSecondary)
                TextField("Search", text: $search).textFieldStyle(.plain)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
            .glassPanel(radius: 18)
            .padding(.horizontal, 16)

            if master.learnTotal > 0 {
                HStack(spacing: 6) {
                    ProgressView().controlSize(.small)
                    Text("Learning your library \(master.learnDone)/\(master.learnTotal)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(.horizontal, 16)
            }

            ScrollView {
                LazyVStack(spacing: 0) {
                    if library.songs.isEmpty {
                        Text("Import music in Your Music first, or drop a song file here.")
                            .foregroundStyle(Theme.textSecondary)
                            .padding(16)
                    }
                    ForEach(songs) { song in
 Group {
                        Button {
                            master.select(song)
                            player.select(song, in: songs)
                        } label: {
                            HStack(spacing: 10) {
                                PlayableArt(song: song, queue: songs, size: 36, radius: 5)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(song.displayName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .lineLimit(1)
                                    Text(song.originalName)
                                        .font(.system(size: 11))
                                        .foregroundStyle(Theme.textSecondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                if let report = master.reports[song.id] {
                                    let stars = MasterScorer.stars(MasterScorer.score(report).overall)
                                    Text(String(format: "%.1f", stars))
                                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                                        .foregroundStyle(MasterScorer.color(forStars: stars))
                                } else if master.busy.contains(song.id) {
                                    ProgressView().controlSize(.small)
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 6)
                            .background(master.selectedID == song.id ? Theme.blue.opacity(0.28) : .clear)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        // Double-click plays the song; the score then follows it live.
                        .simultaneousGesture(TapGesture(count: 2).onEnded {
                            player.play(song, in: songs)
                        })
                    
 }
 .songContextMenu(song)
}
                }
            }
        }
    }

    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if let external = master.external {
            if let report = external.report {
                reportView(for: external.name, subtitle: "Dropped in from your Mac", report: report, songID: nil, song: nil)
            } else if external.failed {
                message(icon: "exclamationmark.triangle", text: "Couldn't read that file. Try a WAV, AIFF, MP3 or M4A.")
            } else {
                analyzing(external.name)
            }
        } else if let id = master.selectedID, let song = library.song(id) {
            if let report = master.reports[id] {
                reportView(for: song.displayName, subtitle: song.originalName, report: report, songID: id, song: song)
            } else if master.failed.contains(id) {
                message(icon: "exclamationmark.triangle", text: "Couldn't read this song's audio.")
            } else {
                analyzing(song.displayName)
            }
        } else {
            VStack(spacing: 14) {
                Image(systemName: "star.leadinghalf.filled")
                    .font(.system(size: 54))
                    .foregroundStyle(Theme.gradient)
                Text("Drag a song here to score it")
                    .font(.title3.weight(.semibold))
                Text("Ensemble listens to the whole song, graphs the mix, and rates the mix and master from 1 to 5 stars. Play a song and the score updates live as you listen.")
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
    }

    private func enhancedCard(_ summary: EnhanceSummary) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("ENHANCED")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.cyan)
            Text(String(format: "Loudness %.1f → %.1f LUFS   ·   Peaks %.1f → %.1f dB",
                        summary.beforeLUFS, summary.afterLUFS, summary.beforePeak, summary.afterPeak))
                .font(.system(size: 14, weight: .semibold))
            ForEach(summary.changes, id: \.self) { change in
                HStack(alignment: .top, spacing: 8) {
                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.cyan)
                    Text(change).font(.system(size: 13))
                    Spacer(minLength: 0)
                }
            }
            Text("This song now plays the enhanced version, and the score below is for it. Your original is kept: press Revert to Original to switch back.")
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(radius: 14)
    }

    /// Clicking or dragging the loudness graph: start the song if needed, then jump to that spot.
    private func scrub(_ song: Song, to fraction: Double, duration: Double) {
        let target = min(1, max(0, fraction)) * duration
        if player.currentID != song.id {
            player.play(song, in: library.songs)
        } else if !player.isPlaying {
            player.togglePlay()
        }
        player.seek(to: target)
    }

    private func analyzing(_ name: String) -> some View {
        VStack(spacing: 14) {
            ProgressView()
            Text("Listening to \(name)…")
                .font(.title3.weight(.semibold))
            Text("This takes a few seconds.")
                .foregroundStyle(Theme.textSecondary)
        }
    }

    private func message(icon: String, text: String) -> some View {
        VStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 40)).foregroundStyle(Theme.textSecondary)
            Text(text).foregroundStyle(Theme.textSecondary)
        }
    }

    private func reportView(for title: String, subtitle: String, report: MasterReport,
                        songID: UUID?, song: Song?) -> some View {
        let score = MasterScorer.score(report)
        let comparison = master.comparison(excluding: songID)
        return ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                // Title and big score
                HStack(alignment: .top, spacing: 18) {
                    if let song { PlayableArt(song: song, queue: library.songs, size: 96, radius: 12) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MIX & MASTER")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.cyan)
                        Text(title)
                            .font(.system(size: 30, weight: .heavy))
                            .lineLimit(2)
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    .frame(minWidth: 110, alignment: .leading)
                    Spacer(minLength: 8)
                    if let song {
                        headerButtons(song).layoutPriority(1)
                    }
                }

                if let song, let summary = master.enhanceResults[song.id] {
                    enhancedCard(summary)
                }

                // Live and whole-song scores sit side by side in one row.
                HStack(alignment: .top, spacing: 16) {
                    liveCard(report: report, song: song)
                    scoreCard(score, title: "WHOLE SONG")
                }
                .fixedSize(horizontal: false, vertical: true)

                miniRow(report: report, score: score, song: song)

                graphCard("Frequency balance", "The line is your song. The shaded band is where released music sits. While it plays, the bright line is what you're hearing right now.", glows: true) {
                    liveWrap(songID != nil && songID == player.currentID) { time in
                        FrequencyGraph(report: report, library: comparison,
                                       live: time.flatMap { MasterScorer.liveReport(from: report, at: $0) })
                    }
                }
                graphCard("Loudness through the song", "Short-term loudness. The shaded zone is where most releases sit (-14 to -8 LUFS). Click or drag along it to jump through the song and hear that part.", glows: true) {
                    liveWrap(songID != nil && songID == player.currentID) { time in
                        LoudnessGraph(report: report,
                                      playhead: time.map { report.duration > 0 ? min(1, max(0, $0 / report.duration)) : 0 },
                                      onScrub: song == nil ? nil : { fraction in
                                          if let song { scrub(song, to: fraction, duration: report.duration) }
                                      })
                    }
                }

                metrics(report)

                if !score.notes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("WHAT TO FIX AND WHAT'S WORKING")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.textSecondary)
                        ForEach(score.notes) { note in
                            HStack(alignment: .top, spacing: 10) {
                                Image(systemName: note.good ? "checkmark.circle.fill" : "exclamationmark.circle.fill")
                                    .foregroundStyle(note.good ? Theme.cyan : Color.white.opacity(0.7))
                                Text(note.text).font(.system(size: 13))
                                Spacer(minLength: 0)
                            }
                        }
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .glassPanel(radius: 14)
                }

                libraryCard(report, comparison: comparison, excluding: songID)

                Text("The star rating compares your song with typical numbers for finished, released music (streaming loudness targets, peak limits, tonal balance, stereo and bass rules). It's built into Ensemble and is a guide, not a verdict. The \"your library\" comparison uses only the songs in Ensemble.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(28)
        }
    }

    /// Enhance / Revert and Re-check. As the space shrinks: icon and text, then icons only, then
    /// the buttons disappear until there is room again.
    private func headerButtons(_ song: Song) -> some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                enhanceButton(song, compact: false)
                recheckButton(song, compact: false)
            }
            HStack(spacing: 8) {
                enhanceButton(song, compact: true)
                recheckButton(song, compact: true)
            }
        }
    }

    private func buttonLabel(_ icon: String, _ text: String, compact: Bool, busy: Bool = false) -> some View {
        HStack(spacing: 6) {
            if busy {
                ProgressView().controlSize(.small)
            } else {
                Image(systemName: icon)
            }
            if !compact {
                Text(text).lineLimit(1).fixedSize()
            }
        }
    }

    @ViewBuilder
    private func enhanceButton(_ song: Song, compact: Bool) -> some View {
        let busy = master.enhancing.contains(song.id)
        if song.originalAudioFile != nil {
            Button {
                master.revert(song, library: library)
            } label: {
                buttonLabel("arrow.uturn.backward", "Revert to Original", compact: compact)
            }
            .buttonStyle(PrimaryButtonStyle())
            .help("Switch this song back to your original, unenhanced audio.")
        } else {
            Button {
                master.enhance(song, library: library)
            } label: {
                buttonLabel("wand.and.stars", busy ? "Enhancing…" : "Enhance", compact: compact, busy: busy)
            }
            .buttonStyle(PrimaryButtonStyle())
            .disabled(busy)
            .help("Master this song: fix the tonal balance, raise the loudness and limit the peaks. Your original is kept, and you can revert any time.")
        }
    }

    private func recheckButton(_ song: Song, compact: Bool) -> some View {
        Button {
            master.analyze(song, force: true)
        } label: {
            buttonLabel("arrow.counterclockwise", "Re-check", compact: compact)
        }
        .buttonStyle(PrimaryButtonStyle())
        .help("Measure this song again and refresh its score.")
    }

    /// The big number with its stars. When the window gets narrow the stars move under the number
    /// (and shrink a little) instead of the number breaking apart.
    private func scoreHeader(_ stars: Double, color: Color) -> some View {
        let number = HStack(alignment: .firstTextBaseline, spacing: 6) {
            Text(String(format: "%.1f", stars))
                .font(.system(size: 44, weight: .heavy).monospacedDigit())
                .foregroundStyle(color)
                .lineLimit(1)
                .fixedSize()
            Text("/ 5")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.textSecondary)
                .lineLimit(1)
                .fixedSize()
        }
        return ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 8) {
                number
                Spacer(minLength: 4)
                StarsView(stars: stars, size: 22)
            }
            VStack(alignment: .leading, spacing: 6) {
                number
                StarsView(stars: stars, size: 22)
            }
            VStack(alignment: .leading, spacing: 4) {
                number
                StarsView(stars: stars, size: 16)
            }
        }
    }

    private func scoreCard(_ score: MasterScore, title: String? = nil) -> some View {
        let stars = MasterScorer.stars(score.overall)
        let color = MasterScorer.color(forStars: stars)
        return VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.textSecondary)
            }
            scoreHeader(stars, color: color)
            Text(score.verdict.title)
                .font(.system(size: 13, weight: .bold))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Capsule().fill(color.opacity(0.22)))
                .foregroundStyle(color)
            Text(score.verdict.detail)
                .font(.system(size: 11))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glassPanel(radius: 16)
    }

    /// Live score while the song plays: it follows what's playing right now (about the last 10 seconds).
    @ViewBuilder
    private func liveCard(report: MasterReport, song: Song?) -> some View {
        if let song, song.id == player.currentID {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let time = player.liveTime()
                if let live = MasterScorer.liveReport(from: report, at: time) {
                    let score = MasterScorer.score(live)
                    let stars = MasterScorer.stars(score.overall)
                    let color = MasterScorer.color(forStars: stars)
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 8) {
                            PulsingDot(active: player.isPlaying)
                            Text(player.isPlaying ? "LIVE" : "PAUSED")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.cyan)
                            Text(formatTime(time))
                                .font(.system(size: 11).monospacedDigit())
                                .foregroundStyle(Theme.textSecondary)
                            Spacer()
                        }
                        scoreHeader(stars, color: color)
                        Text("What you're hearing right now (the last 10 seconds).")
                            .font(.system(size: 11))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    .padding(16)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .glassPanel(radius: 16)
                }
            }
        } else if let song {
            VStack(alignment: .leading, spacing: 12) {
                Text("LIVE")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.cyan)
                Text("Play the song to see its score update as you listen.")
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.textSecondary)
                Button {
                    player.play(song, in: library.songs)
                } label: {
                    ActionLabel("Play", icon: "play.fill")
                }
                .buttonStyle(PrimaryButtonStyle())
            }
            .padding(16)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .glassPanel(radius: 16)
        }
    }

    @ViewBuilder
    private func liveWrap<Content: View>(_ live: Bool,
                                         @ViewBuilder content: @escaping (Double?) -> Content) -> some View {
        if live {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in content(player.liveTime()) }
        } else {
            content(nil)
        }
    }

    /// The Mix and Master cards. While the song plays, each shows LIVE and WHOLE SONG side by side.
    @ViewBuilder
    private func miniRow(report: MasterReport, score: MasterScore, song: Song?) -> some View {
        let mixHelp = "MIX: how well the sounds sit together. It looks at the tonal balance from bass to treble, the stereo width and image, and how much the song moves and breathes."
        let masterHelp = "MASTER: the final polish. It looks at loudness (LUFS), the highest peak level (dB) and the dynamics (PLR), plus any clipping. A streaming-ready master is loud enough without distorting or sounding crushed."
        if let song, song.id == player.currentID {
            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                let live = MasterScorer.liveReport(from: report, at: player.liveTime()).map { MasterScorer.score($0) }
                HStack(alignment: .top, spacing: 16) {
                    miniScore("Mix", whole: score.mix, live: live?.mix,
                              caption: "Balance, stereo image, movement", help: mixHelp)
                    miniScore("Master", whole: score.master, live: live?.master,
                              caption: "Loudness, peaks, dynamics", help: masterHelp)
                }
            }
        } else {
            HStack(alignment: .top, spacing: 16) {
                miniScore("Mix", whole: score.mix, live: nil,
                          caption: "Balance, stereo image, movement", help: mixHelp)
                miniScore("Master", whole: score.master, live: nil,
                          caption: "Loudness, peaks, dynamics", help: masterHelp)
            }
        }
    }

    private func miniColumn(_ label: String, _ score: Double) -> some View {
        let value = MasterScorer.stars(score)
        return VStack(alignment: .leading, spacing: 4) {
            Text(label)
                .font(.system(size: 10, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
            Text(String(format: "%.1f", value))
                .font(.system(size: 22, weight: .bold).monospacedDigit())
                .foregroundStyle(MasterScorer.color(forStars: value))
                .lineLimit(1)
                .fixedSize()
            StarsView(stars: value, size: 13)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func miniScore(_ title: String, whole: Double, live: Double?,
                           caption: String, help: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(title).font(.system(size: 14, weight: .semibold))
            ViewThatFits(in: .horizontal) {
                HStack(alignment: .top, spacing: 12) {
                    if let live { miniColumn("LIVE", live) }
                    miniColumn("WHOLE SONG", whole)
                }
                VStack(alignment: .leading, spacing: 8) {
                    if let live { miniColumn("LIVE", live) }
                    miniColumn("WHOLE SONG", whole)
                }
            }
            Text(caption).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(radius: 14)
        .hoverHint(help, radius: 14)
    }

    private func graphCard<Content: View>(_ title: String, _ caption: String,
                                          bands: Range<Int> = 0..<48,
                                          glows: Bool = false,
                                          @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(caption).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(radius: 14)
        .musicGlow(active: glowing && glows, bands: bands, radius: 14)
    }

    private func metrics(_ r: MasterReport) -> some View {
        let items: [(String, String, String)] = [
            ("Loudness", String(format: "%.1f LUFS", r.lufs),
             "LUFS = Loudness Units relative to Full Scale. How loud the whole song feels on average, not just its peaks. Streaming services turn music to about -14 LUFS; most releases sit between -14 and -8."),
            ("Peak", String(format: "%.1f dB", r.truePeakDB),
             "True peak, in dB. The highest level the audio reaches, including peaks between samples. Keep it under -1 dB so streaming conversion doesn't distort it."),
            ("Dynamics (PLR)", String(format: "%.1f dB", r.plr),
             "PLR = Peak-to-Loudness Ratio. The gap between the loudest peak and the average loudness. A small gap means squashed and loud; a big gap means open but quiet. About 8 to 14 dB is typical."),
            ("Loudness range", String(format: "%.1f LU", r.loudnessRange),
             "LRA = Loudness Range, in LU (Loudness Units). How much the loudness changes between the quiet and loud parts of the song. Higher means more dynamic."),
            ("Stereo match", r.isStereo ? String(format: "%.2f", r.correlation) : "mono",
             "Left/right correlation, from -1 to +1. Near +1 the sides are very similar and the song holds up in mono; near 0 it is wide; below 0 there are phase problems that can cancel out in mono."),
            ("Bass centered", r.isStereo ? String(format: "%.2f", r.lowCorrelation) : "mono",
             "The same left/right check for the low end (below about 120 Hz). Bass should be near +1, meaning centered, so it stays strong on phones and club systems.")
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                VStack(alignment: .leading, spacing: 4) {
                    Text(item.0.uppercased())
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                    Text(item.1)
                        .font(.system(size: 18, weight: .semibold).monospacedDigit())
                }
                .padding(14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .glassPanel(radius: 12)
                .hoverHint(item.2, radius: 12)
            }
        }
    }

    @ViewBuilder
    private func libraryCard(_ r: MasterReport, comparison: LibraryComparison?, excluding id: UUID?) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("COMPARED WITH YOUR LIBRARY")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
            if let comparison {
                let share = master.louderThanShare(r, excluding: id) ?? 0
                line(String(format: "Louder than %.0f%% of your other %d songs (your average is %.1f LUFS).",
                            share * 100, comparison.count, comparison.averageLUFS))
                ForEach(0..<min(10, r.bandDB.count), id: \.self) { i in
                    let delta = r.bandDB[i] - comparison.averageBands[i]
                    if abs(delta) >= 2.5 {
                        line(String(format: "%@ Hz is %.0f dB %@ than your usual sound.",
                                    MasterAnalyzer.bandLabels[i], abs(delta), delta > 0 ? "stronger" : "weaker"))
                    }
                }
            } else {
                line("Add at least three songs to Ensemble and this will compare the song with your own sound.")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(radius: 14)
    }

    private func line(_ text: String) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Image(systemName: "waveform").foregroundStyle(Theme.cyan)
            Text(text).font(.system(size: 13))
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Stars

/// Five stars, filled up to the rating (1...5). The color follows the window's theme and
/// brightens as the rating rises.
struct StarsView: View {
    let stars: Double
    let size: CGFloat

    var body: some View {
        let color = MasterScorer.color(forStars: stars)
        HStack(spacing: size * 0.18) {
            ForEach(0..<5, id: \.self) { i in
                let fill = min(1, max(0, stars - Double(i)))
                Image(systemName: "star.fill")
                    .font(.system(size: size))
                    .foregroundStyle(Color.white.opacity(0.14))
                    .overlay(alignment: .leading) {
                        Image(systemName: "star.fill")
                            .font(.system(size: size))
                            .foregroundStyle(color)
                            .mask(alignment: .leading) {
                                Rectangle().frame(width: size * 1.1 * fill)
                            }
                    }
            }
        }
    }
}

// MARK: - Graphs

struct FrequencyGraph: View {
    let report: MasterReport
    let library: LibraryComparison?
    var live: MasterReport? = nil

    private let low = -26.0
    private let high = 10.0
    /// Space at each side for the first and last points; the lines and shading run on to the edges.
    private static let margin: CGFloat = 14

    var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                let count = 10
                func x(_ i: Int) -> CGFloat {
                    Self.margin + CGFloat(i) / CGFloat(count - 1) * (size.width - 2 * Self.margin)
                }
                func y(_ db: Double) -> CGFloat {
                    let t = (min(max(db, low), high) - low) / (high - low)
                    return size.height * (1 - CGFloat(t))
                }
                /// A line through the points that also runs flat out to the left and right edges.
                func edgeLine(_ n: Int, _ value: (Int) -> Double) -> Path {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: y(value(0))))
                    for i in 0..<n { path.addLine(to: CGPoint(x: x(i), y: y(value(i)))) }
                    path.addLine(to: CGPoint(x: size.width, y: y(value(n - 1))))
                    return path
                }

                // Grid
                for db in stride(from: -24.0, through: 6.0, by: 6.0) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y(db)))
                    line.addLine(to: CGPoint(x: size.width, y: y(db)))
                    context.stroke(line, with: .color(.white.opacity(0.07)), lineWidth: 1)
                }

                // Where released music sits
                var band = edgeLine(count) { MasterScorer.targetBands[$0] + MasterScorer.tolerance[$0] }
                func lower(_ i: Int) -> Double { MasterScorer.targetBands[i] - MasterScorer.tolerance[i] }
                band.addLine(to: CGPoint(x: size.width, y: y(lower(count - 1))))
                for i in stride(from: count - 1, through: 0, by: -1) {
                    band.addLine(to: CGPoint(x: x(i), y: y(lower(i))))
                }
                band.addLine(to: CGPoint(x: 0, y: y(lower(0))))
                band.closeSubpath()
                context.fill(band, with: .color(Theme.blue.opacity(0.30)))

                // Your library's average sound
                if let library, library.averageBands.count == count {
                    let avg = edgeLine(count) { library.averageBands[$0] }
                    context.stroke(avg, with: .color(.white.opacity(0.5)),
                                   style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                }

                // This song
                let curve = edgeLine(min(count, report.bandDB.count)) { report.bandDB[$0] }
                var fill = curve
                fill.addLine(to: CGPoint(x: size.width, y: size.height))
                fill.addLine(to: CGPoint(x: 0, y: size.height))
                fill.closeSubpath()
                context.fill(fill, with: .linearGradient(
                    Gradient(colors: [Theme.cyan.opacity(0.35), Theme.blue.opacity(0.05)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(curve, with: .color(Theme.cyan.opacity(live == nil ? 1 : 0.45)), lineWidth: live == nil ? 2.5 : 1.5)
                if live == nil {
                    for i in 0..<min(count, report.bandDB.count) {
                        let p = CGPoint(x: x(i), y: y(report.bandDB[i]))
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)),
                                     with: .color(Theme.cyan))
                    }
                }

                // What's playing right now
                if let live {
                    let now = edgeLine(min(count, live.bandDB.count)) { live.bandDB[$0] }
                    context.stroke(now, with: .color(.white), lineWidth: 3)
                    for i in 0..<min(count, live.bandDB.count) {
                        let p = CGPoint(x: x(i), y: y(live.bandDB[i]))
                        context.fill(Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8)),
                                     with: .color(.white))
                    }
                }
            }
            .frame(height: 170)

            GeometryReader { geo in
                ForEach(Array(MasterAnalyzer.bandLabels.enumerated()), id: \.offset) { index, label in
                    let fraction = CGFloat(index) / CGFloat(MasterAnalyzer.bandLabels.count - 1)
                    Text(label)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textSecondary)
                        .position(x: Self.margin + fraction * (geo.size.width - 2 * Self.margin), y: 7)
                }
            }
            .frame(height: 14)
            HStack(spacing: 14) {
                legend(Theme.cyan, "This song")
                legend(Theme.blue.opacity(0.7), "Typical released music")
                if live != nil { legend(.white, "Playing now") }
                if library != nil { legend(.white.opacity(0.6), "Your library (dashed)") }
                Spacer()
                Text("Hz").font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func legend(_ color: Color, _ text: String) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(text).font(.system(size: 10)).foregroundStyle(Theme.textSecondary)
        }
    }
}

struct LoudnessGraph: View {
    let report: MasterReport
    var playhead: Double? = nil
    /// Called with 0...1 when you click or drag across the graph (jumps to that part of the song).
    var onScrub: ((Double) -> Void)? = nil

    private let low = -30.0
    private let high = -4.0

    var body: some View {
        Canvas { context, size in
            func y(_ lufs: Double) -> CGFloat {
                let t = (min(max(lufs, low), high) - low) / (high - low)
                return size.height * (1 - CGFloat(t))
            }
            // Where most releases sit
            let zone = CGRect(x: 0, y: y(-8), width: size.width, height: y(-14) - y(-8))
            context.fill(Path(zone), with: .color(Theme.blue.opacity(0.30)))

            for lufs in stride(from: -28.0, through: -4.0, by: 6.0) {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: y(lufs)))
                line.addLine(to: CGPoint(x: size.width, y: y(lufs)))
                context.stroke(line, with: .color(.white.opacity(0.07)), lineWidth: 1)
                context.draw(Text(String(format: "%.0f", lufs)).font(.system(size: 9))
                    .foregroundColor(.white.opacity(0.4)), at: CGPoint(x: 12, y: y(lufs) - 7))
            }

            let values = report.timeline
            guard values.count > 1 else { return }
            var curve = Path()
            for (i, v) in values.enumerated() {
                let p = CGPoint(x: CGFloat(i) / CGFloat(values.count - 1) * size.width, y: y(v))
                if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
            }
            var fill = curve
            fill.addLine(to: CGPoint(x: size.width, y: size.height))
            fill.addLine(to: CGPoint(x: 0, y: size.height))
            fill.closeSubpath()
            context.fill(fill, with: .linearGradient(
                Gradient(colors: [Theme.cyan.opacity(0.35), Theme.blue.opacity(0.03)]),
                startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
            context.stroke(curve, with: .color(Theme.cyan), lineWidth: 2)

            // Average loudness line
            var avg = Path()
            avg.move(to: CGPoint(x: 0, y: y(report.lufs)))
            avg.addLine(to: CGPoint(x: size.width, y: y(report.lufs)))
            context.stroke(avg, with: .color(.white.opacity(0.55)),
                           style: StrokeStyle(lineWidth: 1, dash: [5, 4]))

            // Where the song is right now
            if let playhead {
                let px = CGFloat(playhead) * size.width
                var line = Path()
                line.move(to: CGPoint(x: px, y: 0))
                line.addLine(to: CGPoint(x: px, y: size.height))
                context.stroke(line, with: .color(.white), lineWidth: 2)
            }
        }
        .frame(height: 140)
        .overlay(
            GeometryReader { geo in
                Color.clear
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { drag in
                                guard geo.size.width > 0 else { return }
                                onScrub?(Double(drag.location.x / geo.size.width))
                            }
                    )
            }
        )
    }
}


/// The LIVE light: pulses while the song plays, still when paused.
private struct PulsingDot: View {
    let active: Bool
    @State private var big = false

    var body: some View {
        Circle()
            .fill(active ? Theme.cyan : Theme.textSecondary)
            .frame(width: 9, height: 9)
            .scaleEffect(active && big ? 1.5 : 1.0)
            .opacity(active && big ? 0.55 : 1.0)
            .shadow(color: active ? Theme.cyan.opacity(0.8) : .clear, radius: active && big ? 6 : 1)
            .onAppear {
                withAnimation(.easeInOut(duration: 0.9).repeatForever(autoreverses: true)) { big = true }
            }
    }
}

/// Hover help for the Master tab. The area lights up in the theme color the moment the mouse
/// arrives (brightest for about a second), and a short explanation appears just below it after a
/// brief pause.
private struct HoverHint: ViewModifier {
    let text: String
    let radius: CGFloat
    @State private var hovering = false
    @State private var strong = false
    @State private var showHint = false
    @State private var token = 0

    func body(content: Content) -> some View {
        content
            .overlay(
                RoundedRectangle(cornerRadius: radius)
                    .fill(Theme.cyan.opacity(strong ? 0.22 : (hovering ? 0.07 : 0)))
                    .overlay(
                        RoundedRectangle(cornerRadius: radius)
                            .strokeBorder(Theme.cyan.opacity(strong ? 1.0 : (hovering ? 0.6 : 0)),
                                          lineWidth: strong ? 2 : 1.5)
                    )
                    .shadow(color: Theme.cyan.opacity(strong ? 0.6 : 0), radius: 10)
                    .allowsHitTesting(false)
            )
            .overlay(alignment: .bottom) {
                if showHint {
                    Text(text)
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textPrimary)
                        .multilineTextAlignment(.leading)
                        .padding(8)
                        .frame(width: 220, alignment: .leading)
                        .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.93)))
                        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(Theme.cyan.opacity(0.6), lineWidth: 1))
                        .fixedSize(horizontal: false, vertical: true)
                        .alignmentGuide(.bottom) { d in d[.top] - 6 }
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
            .zIndex(hovering ? 10 : 0)
            .onHover { inside in
                token += 1
                let mine = token
                if inside {
                    withAnimation(.easeOut(duration: 0.15)) {
                        hovering = true
                        strong = true
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) {
                        if token == mine && hovering {
                            withAnimation(.easeOut(duration: 0.15)) { showHint = true }
                        }
                    }
                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.0) {
                        if token == mine {
                            withAnimation(.easeInOut(duration: 0.5)) { strong = false }
                        }
                    }
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        hovering = false
                        strong = false
                        showHint = false
                    }
                }
            }
    }
}

private extension View {
    func hoverHint(_ text: String, radius: CGFloat) -> some View {
        modifier(HoverHint(text: text, radius: radius))
    }
}
