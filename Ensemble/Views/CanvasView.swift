import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

/// The Canvas tab: build a Spotify Canvas (a short vertical loop) from a photo or a video.
/// Pick the file, position and zoom it inside the 9:16 frame, trim a video to 3-8 seconds,
/// choose a song, and Ensemble exports it at 1080 x 1920.
struct CanvasView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var canvasStore: CanvasStore

    @State private var source: CanvasSource?
    @State private var zoom = 1.0
    @State private var offset = CGSize.zero
    @State private var dragStart = CGSize.zero
    @State private var trimStart = 0.0
    @State private var trimLength = 8.0
    @State private var name = ""
    @State private var songID: UUID?
    @State private var busy = false
    @State private var dropTargeted = false

    private let frameW: CGFloat = 270
    private let frameH: CGFloat = 480

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 24) {
                header
                HStack(alignment: .top, spacing: 28) {
                    editor
                    gallery
                }
            }
            .padding(28)
            .padding(.top, 6)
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
                        Text("Drop a photo or video to start a Canvas")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.cyan)
                    }
            }
        }
        .onDrop(of: [.fileURL, .plainText], isTargeted: $dropTargeted) { providers in
            handleDrop(providers)
        }
        .onReceive(library.$canvasSongID) { id in
            guard let id else { return }
            songID = id
            library.canvasSongID = nil
        }
        .alert("Canvas", isPresented: Binding(get: { canvasStore.message != nil },
                                              set: { if !$0 { canvasStore.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(canvasStore.message ?? "")
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 6) {
                Text("SPOTIFY")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Theme.cyan)
                Text("Canvas")
                    .font(.system(size: 34, weight: .heavy))
                Text("Vertical 9:16 · 1080 × 1920 · 3 to 8 seconds · no sound")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
            }
            Spacer()
            Button { chooseFile() } label: { ActionLabel("Add Photo or Video", icon: "plus") }
                .buttonStyle(PrimaryButtonStyle())
        }
    }

    // MARK: - Editor

    private var editor: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let source {
                preview(source)
                controls(source)
            } else {
                VStack(spacing: 12) {
                    Image(systemName: "film")
                        .font(.system(size: 44))
                        .foregroundStyle(Theme.gradient)
                    Text("Add a photo or video")
                        .font(.system(size: 15, weight: .semibold))
                    Text("Drop one here or use the button above. You'll position it in the Spotify frame, trim a video, and pick the song.")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                        .multilineTextAlignment(.center)
                    Button { chooseFile() } label: { ActionLabel("Choose File…", icon: "folder") }.buttonStyle(PrimaryButtonStyle())
                }
                .padding(20)
                .frame(width: frameW, height: frameH)
                .glassPanel(radius: 18)
            }
        }
        .frame(width: 300, alignment: .leading)
    }

    private func baseScale(_ source: CanvasSource) -> CGFloat {
        max(frameW / source.pixelSize.width, frameH / source.pixelSize.height)
    }

    private func contentSize(_ source: CanvasSource) -> CGSize {
        let s = baseScale(source) * CGFloat(zoom)
        return CGSize(width: source.pixelSize.width * s, height: source.pixelSize.height * s)
    }

    private func clamp(_ proposed: CGSize, _ source: CanvasSource) -> CGSize {
        let content = contentSize(source)
        let maxX = max(0, (content.width - frameW) / 2)
        let maxY = max(0, (content.height - frameH) / 2)
        return CGSize(width: min(max(proposed.width, -maxX), maxX),
                      height: min(max(proposed.height, -maxY), maxY))
    }

    private func preview(_ source: CanvasSource) -> some View {
        let content = contentSize(source)
        return ZStack {
            Color.black
            Group {
                if source.isVideo {
                    LoopingVideo(url: source.url, start: trimStart, length: trimLength)
                } else if let image = source.image {
                    Image(nsImage: image).resizable()
                }
            }
            .frame(width: content.width, height: content.height)
            .offset(offset)
            .allowsHitTesting(false)
        }
        .frame(width: frameW, height: frameH)
        .clipped()
        .contentShape(Rectangle())
        .gesture(
            DragGesture()
                .onChanged { drag in
                    offset = clamp(CGSize(width: dragStart.width + drag.translation.width,
                                          height: dragStart.height + drag.translation.height), source)
                }
                .onEnded { _ in dragStart = offset }
        )
        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Theme.cyan.opacity(0.7), lineWidth: 1.5))
        .overlay(alignment: .bottom) {
            Text("Drag to move")
                .font(.system(size: 10, weight: .semibold))
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(Capsule().fill(Color.black.opacity(0.55)))
                .padding(8)
                .allowsHitTesting(false)
        }
    }

    private func controls(_ source: CanvasSource) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Image(systemName: "minus.magnifyingglass").foregroundStyle(Theme.textSecondary)
                Slider(value: $zoom, in: 1...4)
                    .onChange(of: zoom) { _, _ in
                        offset = clamp(offset, source)
                        dragStart = offset
                    }
                Image(systemName: "plus.magnifyingglass").foregroundStyle(Theme.textSecondary)
            }

            if source.isVideo {
                let maxLength = min(8.0, source.duration)
                if source.duration < 3 {
                    Text("This video is only \(String(format: "%.1f", source.duration)) seconds. Spotify needs at least 3.")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.cyan)
                } else {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(String(format: "Length: %.1f s", trimLength))
                            .font(.system(size: 12, weight: .semibold))
                        Slider(value: $trimLength, in: 3...maxLength)
                            .onChange(of: trimLength) { _, newValue in
                                trimStart = min(trimStart, max(0, source.duration - newValue))
                            }
                        Text(String(format: "Start at: %.1f s", trimStart))
                            .font(.system(size: 12, weight: .semibold))
                        Slider(value: $trimStart, in: 0...max(0.1, source.duration - trimLength))
                    }
                }
            }

            TextField("Name", text: $name)
                .textFieldStyle(.plain)
                .padding(.horizontal, 10).padding(.vertical, 7)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.white.opacity(0.06)))

            Picker("Song", selection: $songID) {
                Text("No song yet").tag(UUID?.none)
                ForEach(library.songs) { song in
                    Text(song.displayName).tag(Optional(song.id))
                }
            }

            HStack {
                Button { create(source) } label: { ActionLabel(busy ? "Creating…" : "Create Canvas", icon: "film") }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                Button { clearEditor() } label: { ActionLabel("Cancel", icon: "xmark") }
                    .buttonStyle(PrimaryButtonStyle())
                    .disabled(busy)
                if busy { ProgressView().controlSize(.small) }
            }
        }
    }

    // MARK: - Gallery

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("YOUR CANVASES")
                .font(.system(size: 11, weight: .bold))
                .foregroundStyle(Theme.textSecondary)
            if canvasStore.items.isEmpty {
                Text("Finished Canvases show up here, ready to save and upload to Spotify.")
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.textSecondary)
                    .padding(.top, 4)
            } else {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 170), spacing: 16)], spacing: 18) {
                    ForEach(canvasStore.items) { item in
                        card(item)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func card(_ item: CanvasItem) -> some View {
        let song = library.song(item.songID)
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let image = NSImage(contentsOf: item.thumbURL) {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        Theme.panel
                    }
                }
                .aspectRatio(9.0 / 16.0, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Theme.hairline))
                if item.isVideo {
                    Image(systemName: "play.rectangle.fill")
                        .foregroundStyle(.white)
                        .padding(6)
                        .shadow(radius: 2)
                }
            }
            Text(item.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(song?.displayName ?? "Not assigned")
                .font(.system(size: 11))
                .foregroundStyle(song == nil ? Theme.textSecondary : Theme.cyan)
                .lineLimit(1)
            HStack(spacing: 6) {
                Menu {
                    ForEach(library.songs) { s in
                        Button(s.displayName) { canvasStore.assign(item.id, to: s.id) }
                    }
                    if item.songID != nil {
                        Divider()
                        Button("Remove from Song") { canvasStore.assign(item.id, to: nil) }
                    }
                } label: { Text("Assign") }
                    .menuStyle(.borderlessButton)
                    .fixedSize()
                Button { canvasStore.saveAs(item.id) } label: { ActionLabel("Save…", icon: "square.and.arrow.down") }
                    .buttonStyle(PrimaryButtonStyle())
            }
        }
        .contextMenu {
            Button("Save As…") { canvasStore.saveAs(item.id) }
            Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([item.fileURL]) }
            Divider()
            Button("Delete", role: .destructive) { canvasStore.delete(item.id) }
        }
    }

    // MARK: - Actions

    private func chooseFile() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image, .movie]
        panel.allowsMultipleSelection = false
        panel.message = "Choose a photo or a video for your Canvas."
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in await open(url) }
        }
    }

    private func open(_ url: URL) async {
        guard let loaded = await canvasStore.loadSource(from: url) else { return }
        if let old = source { canvasStore.discard(old) }
        source = loaded
        zoom = 1
        offset = .zero
        dragStart = .zero
        trimStart = 0
        trimLength = loaded.isVideo ? min(8, max(loaded.duration, 0.5)) : 8
        name = loaded.originalName
    }

    private func clearEditor() {
        if let source { canvasStore.discard(source) }
        source = nil
    }

    private func create(_ source: CanvasSource) {
        // Where the frame sits on the picture, in the picture's own pixels.
        let content = contentSize(source)
        let scale = baseScale(source) * CGFloat(zoom)
        let x = (content.width / 2 - frameW / 2 - offset.width) / scale
        let y = (content.height / 2 - frameH / 2 - offset.height) / scale
        let crop = CGRect(x: x, y: y, width: frameW / scale, height: frameH / scale)
        busy = true
        Task { @MainActor in
            let ok = await canvasStore.create(name: name, source: source, crop: crop,
                                              start: trimStart, length: trimLength, songID: songID)
            busy = false
            if ok { clearEditor() }
        }
    }

    private func handleDrop(_ providers: [NSItemProvider]) -> Bool {
        if providers.contains(where: { $0.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) }) {
            DropLoader.fileURLs(from: providers) { urls in
                guard let url = urls.first else { return }
                Task { @MainActor in await open(url) }
            }
            return true
        }
        if let text = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) {
            _ = text.loadObject(ofClass: NSString.self) { object, _ in
                guard let string = object as? String, let id = UUID(uuidString: string) else { return }
                Task { @MainActor in songID = id }
            }
            return true
        }
        return false
    }
}

// MARK: - Muted looping preview

final class PlayerLayerView: NSView {
    let playerLayer = AVPlayerLayer()

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        playerLayer.videoGravity = .resize
        layer?.addSublayer(playerLayer)
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func layout() {
        super.layout()
        playerLayer.frame = bounds
    }
}

/// Plays the chosen part of a video over and over, with the sound off.
struct LoopingVideo: NSViewRepresentable {
    let url: URL
    let start: Double
    let length: Double

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView(frame: .zero)
        let coordinator = context.coordinator
        coordinator.player = AVPlayer(url: url)
        coordinator.player.isMuted = true
        view.playerLayer.player = coordinator.player
        coordinator.start = start
        coordinator.length = length
        coordinator.observer = coordinator.player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.05, preferredTimescale: 600), queue: .main
        ) { [weak coordinator] time in
            guard let coordinator else { return }
            if time.seconds >= coordinator.start + coordinator.length - 0.03 || time.seconds < coordinator.start - 0.5 {
                coordinator.restart()
            }
        }
        coordinator.restart()
        return view
    }

    func updateNSView(_ view: PlayerLayerView, context: Context) {
        let coordinator = context.coordinator
        if coordinator.start != start || coordinator.length != length {
            coordinator.start = start
            coordinator.length = length
            coordinator.restart()
        }
    }

    static func dismantleNSView(_ view: PlayerLayerView, coordinator: Coordinator) {
        coordinator.player.pause()
        if let observer = coordinator.observer { coordinator.player.removeTimeObserver(observer) }
    }

    final class Coordinator {
        var player = AVPlayer()
        var observer: Any?
        var start = 0.0
        var length = 8.0

        func restart() {
            player.seek(to: CMTime(seconds: start, preferredTimescale: 600),
                        toleranceBefore: .zero, toleranceAfter: .zero)
            player.play()
        }
    }
}
