import SwiftUI
import UniformTypeIdentifiers

/// The Master tab: drop in a song to see a graph of its mix and a score out of 10 for the mix and master.
struct MasterView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var master: MasterStore
    @State private var search = ""
    @State private var dropTargeted = false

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
            .onAppear { master.learnLibrary(library.songs) }
    }

    private var mainBody: some View {
        HStack(spacing: 0) {
            songList
                .frame(width: 280)
                .background(Theme.sidebar.opacity(0.6))
            Rectangle().fill(Theme.hairline).frame(width: 1)
            detail
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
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
                        Button { master.select(song) } label: {
                            HStack(spacing: 10) {
                                ArtView(song: song, size: 36, radius: 5)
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
                                    let score = MasterScorer.score(report).overall
                                    Text(String(format: "%.1f", score))
                                        .font(.system(size: 12, weight: .bold).monospacedDigit())
                                        .foregroundStyle(MasterScorer.color(for: score))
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
                Text("Ensemble listens to the whole song, graphs the mix, and gives the mix and master a score out of 10.")
                    .foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: 420)
            }
        }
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
                    if let song { ArtView(song: song, size: 96, radius: 12) }
                    VStack(alignment: .leading, spacing: 6) {
                        Text("MIX & MASTER")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.cyan)
                        Text(title)
                            .font(.system(size: 30, weight: .heavy, design: .rounded))
                            .lineLimit(2)
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    if let song {
                        Button("Re-check") { master.analyze(song, force: true) }
                            .buttonStyle(GhostButtonStyle())
                    }
                }

                scoreCard(score)

                HStack(alignment: .top, spacing: 16) {
                    miniScore("Mix", score.mix, "Balance, stereo image, movement")
                    miniScore("Master", score.master, "Loudness, peaks, dynamics")
                }

                graphCard("Frequency balance", "Bars are your song. The shaded band is where released music sits.") {
                    FrequencyGraph(report: report, library: comparison)
                }
                graphCard("Loudness through the song", "Short-term loudness. The green zone is where most releases sit (-14 to -8 LUFS).") {
                    LoudnessGraph(report: report)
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
                                    .foregroundStyle(note.good ? Color.green : Color.orange)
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

                Text("The score compares your song with typical numbers for finished, released music (streaming loudness targets, peak limits, tonal balance, stereo and bass rules). It's built into Ensemble and is a guide, not a verdict. The \"your library\" comparison uses only the songs in Ensemble.")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.textSecondary)
            }
            .padding(28)
        }
    }

    private func scoreCard(_ score: MasterScore) -> some View {
        let color = MasterScorer.color(for: score.overall)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(String(format: "%.1f", score.overall))
                    .font(.system(size: 54, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(color)
                Text("/ 10")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(Theme.textSecondary)
                Spacer()
                Text(score.verdict.title)
                    .font(.system(size: 15, weight: .bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Capsule().fill(color.opacity(0.22)))
                    .foregroundStyle(color)
            }
            StarsView(score: score.overall, size: 30)
            Text(score.verdict.detail)
                .font(.system(size: 13))
                .foregroundStyle(Theme.textSecondary)
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(radius: 16)
    }

    private func miniScore(_ title: String, _ value: Double, _ caption: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(title).font(.system(size: 14, weight: .semibold))
                Spacer()
                Text(String(format: "%.1f", value))
                    .font(.system(size: 18, weight: .bold).monospacedDigit())
                    .foregroundStyle(MasterScorer.color(for: value))
            }
            StarsView(score: value, size: 14)
            Text(caption).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(radius: 14)
    }

    private func graphCard<Content: View>(_ title: String, _ caption: String,
                                          @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.system(size: 14, weight: .semibold))
            Text(caption).font(.system(size: 11)).foregroundStyle(Theme.textSecondary)
            content()
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glassPanel(radius: 14)
    }

    private func metrics(_ r: MasterReport) -> some View {
        let items: [(String, String)] = [
            ("Loudness", String(format: "%.1f LUFS", r.lufs)),
            ("Peak", String(format: "%.1f dB", r.truePeakDB)),
            ("Dynamics (PLR)", String(format: "%.1f dB", r.plr)),
            ("Loudness range", String(format: "%.1f LU", r.loudnessRange)),
            ("Stereo match", r.isStereo ? String(format: "%.2f", r.correlation) : "mono"),
            ("Bass centered", r.isStereo ? String(format: "%.2f", r.lowCorrelation) : "mono")
        ]
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 12)], spacing: 12) {
            ForEach(items, id: \.0) { item in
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

/// Ten stars, filled up to the score, in a color that moves from red to green as the score rises.
struct StarsView: View {
    let score: Double
    let size: CGFloat

    var body: some View {
        let color = MasterScorer.color(for: score)
        HStack(spacing: size * 0.12) {
            ForEach(0..<10, id: \.self) { i in
                let fill = min(1, max(0, score - Double(i)))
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

    private let low = -26.0
    private let high = 10.0

    var body: some View {
        VStack(spacing: 4) {
            Canvas { context, size in
                let count = 10
                func x(_ i: Int) -> CGFloat { (CGFloat(i) + 0.5) / CGFloat(count) * size.width }
                func y(_ db: Double) -> CGFloat {
                    let t = (min(max(db, low), high) - low) / (high - low)
                    return size.height * (1 - CGFloat(t))
                }

                // Grid
                for db in stride(from: -24.0, through: 6.0, by: 6.0) {
                    var line = Path()
                    line.move(to: CGPoint(x: 0, y: y(db)))
                    line.addLine(to: CGPoint(x: size.width, y: y(db)))
                    context.stroke(line, with: .color(.white.opacity(0.07)), lineWidth: 1)
                }

                // Where released music sits
                var band = Path()
                for i in 0..<count {
                    let p = CGPoint(x: x(i), y: y(MasterScorer.targetBands[i] + MasterScorer.tolerance[i]))
                    if i == 0 { band.move(to: p) } else { band.addLine(to: p) }
                }
                for i in stride(from: count - 1, through: 0, by: -1) {
                    band.addLine(to: CGPoint(x: x(i), y: y(MasterScorer.targetBands[i] - MasterScorer.tolerance[i])))
                }
                band.closeSubpath()
                context.fill(band, with: .color(Color.green.opacity(0.18)))

                // Your library's average sound
                if let library, library.averageBands.count == count {
                    var avg = Path()
                    for i in 0..<count {
                        let p = CGPoint(x: x(i), y: y(library.averageBands[i]))
                        if i == 0 { avg.move(to: p) } else { avg.addLine(to: p) }
                    }
                    context.stroke(avg, with: .color(.white.opacity(0.5)),
                                   style: StrokeStyle(lineWidth: 1.5, dash: [4, 4]))
                }

                // This song
                var curve = Path()
                for i in 0..<min(count, report.bandDB.count) {
                    let p = CGPoint(x: x(i), y: y(report.bandDB[i]))
                    if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                }
                var fill = curve
                fill.addLine(to: CGPoint(x: x(count - 1), y: size.height))
                fill.addLine(to: CGPoint(x: x(0), y: size.height))
                fill.closeSubpath()
                context.fill(fill, with: .linearGradient(
                    Gradient(colors: [Theme.cyan.opacity(0.35), Theme.blue.opacity(0.05)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height)))
                context.stroke(curve, with: .color(Theme.cyan), lineWidth: 2.5)
                for i in 0..<min(count, report.bandDB.count) {
                    let p = CGPoint(x: x(i), y: y(report.bandDB[i]))
                    context.fill(Path(ellipseIn: CGRect(x: p.x - 3.5, y: p.y - 3.5, width: 7, height: 7)),
                                 with: .color(Theme.cyan))
                }
            }
            .frame(height: 170)

            HStack(spacing: 0) {
                ForEach(MasterAnalyzer.bandLabels, id: \.self) { label in
                    Text(label)
                        .font(.system(size: 10))
                        .foregroundStyle(Theme.textSecondary)
                        .frame(maxWidth: .infinity)
                }
            }
            HStack(spacing: 14) {
                legend(Theme.cyan, "This song")
                legend(Color.green.opacity(0.6), "Typical released music")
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
            context.fill(Path(zone), with: .color(Color.green.opacity(0.16)))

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
        }
        .frame(height: 140)
    }
}
