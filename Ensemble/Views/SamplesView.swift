import SwiftUI
import WebKit

struct SamplesView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerService
    @StateObject private var finder = SampleFinder()
    @State private var selectedID: UUID?
    @State private var search = ""
    @State private var webQuery: String?
    @StateObject private var web = WebController()
    @State private var paneSpace = 800.0
    private var maxListWidth: Double { max(160, min(520, paneSpace - 16 - 520)) }
    @AppStorage("samplesListWidth") private var listWidth = 300.0

    private var selected: Song? { library.song(selectedID) }

    private var songs: [Song] {
        guard !search.isEmpty else { return library.songs }
        return library.songs.filter {
            $0.displayName.localizedCaseInsensitiveContains(search) ||
            $0.originalName.localizedCaseInsensitiveContains(search)
        }
    }

    var body: some View {
        mainBody
            .onAppear { selectFirstIfNeeded() }
            .onChange(of: library.songs.count) { _, _ in selectFirstIfNeeded() }
            // Listen automatically once a song has been selected for a moment.
            .task(id: selectedID) {
                guard let song = selected else { return }
                webQuery = nil
                finder.reset()
                try? await Task.sleep(nanoseconds: 700_000_000)
                if Task.isCancelled { return }
                finder.scan(song)
            }
            .onReceive(library.$sampleSongID) { id in
                guard let id else { return }
                selectedID = id
                library.sampleSongID = nil
            }
            .onChange(of: player.selectedSongID) { _, id in
                // Up/Down arrows move the highlight; follow it.
                if let id, id != selectedID, library.song(id) != nil {
                    selectedID = id
                    finder.reset()
                }
            }
    }

    /// The page opens on the first song in the list.
    private func selectFirstIfNeeded() {
        if selectedID == nil || library.song(selectedID) == nil {
            selectedID = songs.first?.id ?? library.songs.first?.id
        }
    }

    private var mainBody: some View {
        HStack(spacing: 0) {
            VStack(alignment: .leading, spacing: 10) {
                Spacer().frame(height: 30)
                Text("Pick a song")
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

                ScrollView {
                    LazyVStack(spacing: 0) {
                        if library.songs.isEmpty {
                            Text("Import music in Your Music first.")
                                .foregroundStyle(Theme.textSecondary)
                                .padding(16)
                        }
                        ForEach(songs) { song in
 Group {
                            Button {
                                selectedID = song.id
                                finder.reset()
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
                                    Spacer()
                                }
                                .padding(.horizontal, 16)
                                .padding(.vertical, 6)
                                .background(selectedID == song.id ? Theme.blue.opacity(0.28) : .clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            // Double-click plays the song.
                            .simultaneousGesture(TapGesture(count: 2).onEnded {
                                player.play(song, in: songs)
                            })
                        
 }
 .songContextMenu(song)
}
                    }
                }
            }
            .frame(width: min(listWidth, maxListWidth))
            .background(Theme.sidebar.opacity(0.6))

            PaneDivider(width: $listWidth, minWidth: 160, maxWidth: maxListWidth, defaultWidth: 300)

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
    }

    @ViewBuilder
    private var detail: some View {
        if let song = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .bottom, spacing: 18) {
                        PlayableArt(song: song, queue: library.songs, size: 120, radius: 12)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("SAMPLE FINDER")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.cyan)
                            Text(song.displayName)
                                .font(.system(size: 30, weight: .heavy))
                                .lineLimit(2)
                            Text(song.originalName)
                                .font(.system(size: 13))
                                .foregroundStyle(Theme.textSecondary)
                        }
                        Spacer()
                    }

                    HStack(spacing: 10) {
                        if finder.isScanning {
                            Button { finder.cancel() } label: { ActionLabel("Stop", icon: "stop.fill") }.buttonStyle(PrimaryButtonStyle())
                        } else {
                            Button {
                                finder.scan(song)
                            } label: {
                                ActionLabel("Listen for samples", icon: "waveform.badge.magnifyingglass")
                            }
                            .buttonStyle(PrimaryButtonStyle())
                        }
                        Button {
                            webQuery = song.displayName
                        } label: { ActionLabel("Search WhoSampled", icon: "magnifyingglass") }
                            .buttonStyle(PrimaryButtonStyle())
                        Button {
                            SampleLinks.open(SampleLinks.google("\(song.displayName) sample"))
                        } label: { ActionLabel("Search Google", icon: "globe") }
                            .buttonStyle(PrimaryButtonStyle())
                    }

                    if finder.isScanning {
                        VStack(alignment: .leading, spacing: 6) {
                            ProgressView(value: finder.progress)
                                .tint(Theme.cyan)
                            Text("Listening… \(Int(finder.progress * 100))%")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                        }
                    }

                    if let error = finder.errorText {
                        Text(error)
                            .font(.system(size: 13))
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .glassPanel()
                    }

                    if !finder.matches.isEmpty {
                        Text("Possible matches")
                            .font(.system(size: 15, weight: .semibold))
                        ForEach(finder.matches) { match in
                            matchCard(match)
                        }
                    } else if finder.finished && finder.errorText == nil {
                        VStack(spacing: 12) {
                            AnimatedCheckmark()
                                .frame(width: 84, height: 84)
                            Text("No samples were found in this song")
                                .font(.system(size: 17, weight: .semibold))
                            Text("That doesn't prove there are none: chopped, pitched or heavily layered samples are often missed. Check WhoSampled below too.")
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                                .multilineTextAlignment(.center)
                        }
                        .frame(maxWidth: .infinity)
                        .padding(20)
                        .glassPanel(radius: 16)
                    }

                    // WhoSampled, right inside the window.
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("WHOSAMPLED")
                                .font(.system(size: 11, weight: .bold))
                                .foregroundStyle(Theme.cyan)
                            Text(webQuery ?? song.displayName)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.textSecondary)
                                .lineLimit(1)
                            Spacer()
                            Button { web.goBack() } label: { ActionLabel("Back", icon: "chevron.left") }
                                .buttonStyle(PrimaryButtonStyle())
                            Button { web.reload() } label: { ActionLabel("Reload", icon: "arrow.clockwise") }
                                .buttonStyle(PrimaryButtonStyle())
                            Button {
                                SampleLinks.open(SampleLinks.whoSampled(webQuery ?? song.displayName))
                            } label: { ActionLabel("Open in browser", icon: "safari") }
                            .buttonStyle(PrimaryButtonStyle())
                        }
                        WhoSampledWeb(url: SampleLinks.whoSampled(webQuery ?? song.displayName), controller: web)
                            .frame(height: 560)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).strokeBorder(Theme.hairline))
                    }

                    Text("Ensemble listens to short slices of your song and asks Shazam what they sound like, then lets you check each result on WhoSampled (shown above) and Google. WhoSampled has no public lookup service, so the embedded page is simply its search. Treat matches as leads to confirm, not as legal clearance.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
                .padding(28)
                .padding(.top, 14)
            }
        } else {
            VStack(spacing: 12) {
                Image(systemName: "waveform.badge.magnifyingglass")
                    .font(.system(size: 52))
                    .foregroundStyle(Theme.gradient)
                Text("Select a song to check it for samples")
                    .font(.title3.weight(.semibold))
                Text("Ensemble will listen to it and look for matches.")
                    .foregroundStyle(Theme.textSecondary)
            }
        }
    }

    private func matchCard(_ match: SampleMatch) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "music.quarternote.3")
                .font(.system(size: 20))
                .foregroundStyle(Theme.cyan)
                .frame(width: 40, height: 40)
                .background(Circle().fill(Theme.blue.opacity(0.18)))
            VStack(alignment: .leading, spacing: 3) {
                Text(match.title).font(.system(size: 14, weight: .semibold)).lineLimit(1)
                Text(match.artist).font(.system(size: 12)).foregroundStyle(Theme.textSecondary).lineLimit(1)
                Text("Heard in your song at \(formatTime(match.firstHeard))–\(formatTime(match.lastHeard))")
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.cyan)
            }
            Spacer()
            Button {
                webQuery = "\(match.title) \(match.artist)"
            } label: { ActionLabel("WhoSampled", icon: "magnifyingglass") }
            .buttonStyle(PrimaryButtonStyle())
            Button {
                SampleLinks.open(SampleLinks.google("\(match.title) \(match.artist) sample"))
            } label: { ActionLabel("Google", icon: "globe") }
            .buttonStyle(PrimaryButtonStyle())
            if let url = match.appleMusicURL ?? match.shazamURL {
                Button { SampleLinks.open(url) } label: { ActionLabel("Listen", icon: "play.fill") }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .padding(12)
        .glassPanel()
    }
}


// MARK: - WhoSampled in the window

/// Lets the buttons above drive the embedded web page.
@MainActor
final class WebController: ObservableObject {
    weak var webView: WKWebView?
    func goBack() { if webView?.canGoBack == true { webView?.goBack() } }
    func reload() { webView?.reload() }
}

struct WhoSampledWeb: NSViewRepresentable {
    let url: URL?
    let controller: WebController

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> WKWebView {
        let view = WKWebView(frame: .zero, configuration: WKWebViewConfiguration())
        view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 14_0) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Safari/605.1.15"
        controller.webView = view
        return view
    }

    func updateNSView(_ view: WKWebView, context: Context) {
        controller.webView = view
        guard let url, context.coordinator.lastURL != url else { return }
        context.coordinator.lastURL = url
        view.load(URLRequest(url: url))
    }

    final class Coordinator {
        var lastURL: URL?
    }
}

/// A circle that draws itself, then a check mark.
struct AnimatedCheckmark: View {
    @State private var circle: CGFloat = 0
    @State private var check: CGFloat = 0
    @State private var pop = false

    var body: some View {
        ZStack {
            Circle()
                .trim(from: 0, to: circle)
                .stroke(Theme.cyan, style: StrokeStyle(lineWidth: 5, lineCap: .round))
                .rotationEffect(.degrees(-90))
            CheckShape()
                .trim(from: 0, to: check)
                .stroke(Theme.cyan, style: StrokeStyle(lineWidth: 7, lineCap: .round, lineJoin: .round))
        }
        .scaleEffect(pop ? 1.0 : 0.9)
        .onAppear {
            withAnimation(.easeOut(duration: 0.55)) { circle = 1 }
            withAnimation(.easeOut(duration: 0.4).delay(0.5)) { check = 1 }
            withAnimation(.spring(response: 0.45, dampingFraction: 0.55).delay(0.5)) { pop = true }
        }
    }
}

struct CheckShape: Shape {
    func path(in rect: CGRect) -> Path {
        var path = Path()
        path.move(to: CGPoint(x: rect.minX + rect.width * 0.27, y: rect.minY + rect.height * 0.53))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.44, y: rect.minY + rect.height * 0.70))
        path.addLine(to: CGPoint(x: rect.minX + rect.width * 0.74, y: rect.minY + rect.height * 0.34))
        return path
    }
}
