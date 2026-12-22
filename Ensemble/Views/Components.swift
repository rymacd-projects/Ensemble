import SwiftUI
import UniformTypeIdentifiers

/// Cover art thumbnail with a black/blue placeholder.
struct ArtView: View {
    let song: Song?
    var size: CGFloat = 40
    var radius: CGFloat = 6

    var body: some View {
        ZStack {
            if let song, let image = ThumbnailCache.image(for: song) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                LinearGradient(colors: [Theme.blue.opacity(0.55), Color.black],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note")
                    .font(.system(size: size * 0.38, weight: .semibold))
                    .foregroundStyle(Theme.cyan.opacity(0.9))
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: radius, style: .continuous).strokeBorder(Theme.hairline))
    }
}

/// Cover art with a play/pause button that is always visible on the square. Clicking it plays the
/// song, or pauses/resumes it when it's the one already loaded. Used on every tab.
struct PlayableArt: View {
    let song: Song
    let queue: [Song]
    var size: CGFloat = 40
    var radius: CGFloat = 6

    @EnvironmentObject private var player: PlayerService

    private var isCurrent: Bool { player.currentID == song.id }
    private var showsPause: Bool { isCurrent && player.isPlaying }

    var body: some View {
        ZStack {
            ArtView(song: song, size: size, radius: radius)
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Color.black.opacity(isCurrent ? 0.45 : 0.30))
                .frame(width: size, height: size)
            Image(systemName: showsPause ? "pause.fill" : "play.fill")
                .font(.system(size: max(10, size * 0.34), weight: .bold))
                .foregroundStyle(isCurrent ? Theme.cyan : Color.white)
                .shadow(color: .black.opacity(0.5), radius: 2)
        }
        .frame(width: size, height: size)
        .contentShape(Rectangle())
        .onTapGesture {
            if isCurrent {
                player.togglePlay()
            } else {
                player.select(song, in: queue)
                player.play(song, in: queue)
            }
        }
        .help(showsPause ? "Pause" : "Play")
    }
}

/// Click or drag anywhere on the bar to jump to that point.
struct ScrubBar: View {
    var value: Double
    var total: Double
    /// When true, `onSeek` fires continuously while dragging (used for volume), not just on release.
    var live = false
    var onSeek: (Double) -> Void

    @State private var dragFraction: Double?
    @State private var hovering = false

    private var fraction: Double {
        if let dragFraction { return dragFraction }
        guard total > 0 else { return 0 }
        return min(max(value / total, 0), 1)
    }

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.16)).frame(height: 4)
                Capsule().fill(Theme.gradient)
                    .frame(width: max(4, geo.size.width * fraction), height: 4)
                Circle()
                    .fill(Color.white)
                    .frame(width: 12, height: 12)
                    .offset(x: max(0, geo.size.width * fraction - 6))
                    .opacity(hovering || dragFraction != nil ? 1 : 0)
            }
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { drag in
                        let f = min(max(drag.location.x / geo.size.width, 0), 1)
                        dragFraction = f
                        if live { onSeek(f * total) }
                    }
                    .onEnded { drag in
                        let end = min(max(drag.location.x / geo.size.width, 0), 1)
                        dragFraction = nil
                        onSeek(end * total)
                    }
            )
            .onHover { hovering = $0 }
        }
        .frame(height: 16)
    }
}

// MARK: - Drag and drop helpers

enum DropLoader {
    /// Brings Ensemble to the front when files are dragged over it, so they can be dropped cleanly.
    @MainActor static func bringToFront() {
        if !NSApp.isActive { NSApp.activate(ignoringOtherApps: true) }
        if let window = NSApp.windows.first(where: { $0.isVisible || $0.isMiniaturized }) {
            if window.isMiniaturized { window.deminiaturize(nil) }
            window.makeKeyAndOrderFront(nil)
        }
    }

    /// What counts as files coming from outside the app (Finder, the Desktop, Apple Music...).
    static let types: [UTType] = [.fileURL, .audio]

    /// Marks a drag that starts inside Ensemble (a song row). Those carry an audio file too, so
    /// without this marker a reorder would look like files from outside and import a copy.
    static let internalMarker = UTType(exportedAs: "com.ensemble.internal-drag", conformingTo: .data)

    /// Songs dragged inside Ensemble are sent as one UUID per line.
    static func songIDs(from text: String) -> [UUID] {
        text.split(whereSeparator: \.isNewline).compactMap { UUID(uuidString: String($0)) }
    }

    static let songsPasteboardType = NSPasteboard.PasteboardType("com.ensemble.songs")

    /// Set the moment a song row is picked up inside Ensemble. The marker type above is not
    /// declared in the app's Info.plist, so macOS may not report it; this flag is the reliable
    /// signal. It is cleared when any drop finishes.
    static var internalDragStarted: Date?

    static var internalDragActive: Bool {
        guard let started = internalDragStarted else { return false }
        return Date().timeIntervalSince(started) < 300
    }

    static func endInternalDrag() { internalDragStarted = nil }

    /// True only for files dragged in from outside the app.
    static func isExternal(_ info: DropInfo) -> Bool {
        guard info.hasItemsConforming(to: types) else { return false }
        if info.hasItemsConforming(to: [internalMarker]) { return false }
        // Our own song drags also carry text (the song ids); files from other apps don't.
        if internalDragActive && info.hasItemsConforming(to: [.plainText]) { return false }
        return true
    }

    static func isExternal(_ providers: [NSItemProvider]) -> Bool {
        providers.contains { p in
            if p.hasItemConformingToTypeIdentifier(internalMarker.identifier) { return false }
            if internalDragActive && p.hasItemConformingToTypeIdentifier(UTType.plainText.identifier) { return false }
            return types.contains { p.hasItemConformingToTypeIdentifier($0.identifier) }
        }
    }

    /// Reads file URLs out of dropped items (from Finder, for example). Items that only offer
    /// audio data (some players) are copied to a temporary file first.
    static func fileURLs(from providers: [NSItemProvider], completion: @escaping ([URL]) -> Void) {
        var urls: [URL] = []
        let lock = NSLock()
        let group = DispatchGroup()
        let providers = providers.filter { !$0.hasItemConformingToTypeIdentifier(internalMarker.identifier) }
        for provider in providers where !provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier)
            && provider.hasItemConformingToTypeIdentifier(UTType.audio.identifier) {
            group.enter()
            provider.loadFileRepresentation(forTypeIdentifier: UTType.audio.identifier) { url, _ in
                if let url {
                    let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
                    try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                    let copy = dir.appendingPathComponent(url.lastPathComponent)
                    if (try? FileManager.default.copyItem(at: url, to: copy)) != nil {
                        lock.lock(); urls.append(copy); lock.unlock()
                    }
                }
                group.leave()
            }
        }
        for provider in providers where provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                var found: URL?
                if let data = item as? Data {
                    found = URL(dataRepresentation: data, relativeTo: nil)
                } else if let url = item as? URL {
                    found = url
                }
                if let found {
                    lock.lock(); urls.append(found); lock.unlock()
                }
                group.leave()
            }
        }
        group.notify(queue: .main) { completion(urls) }
    }
}

/// Dropping on a song row: songs reorder (landing just above this row), images become
/// cover art, audio files import.
struct RowDropDelegate: DropDelegate {
    let songID: UUID
    let playlistID: UUID?
    let canReorder: Bool
    let library: LibraryStore
    let artwork: ArtworkStore
    @Binding var targeted: Bool

    func validateDrop(info: DropInfo) -> Bool {
        // Files, or text: a song being moved, or a cover-art picture being dropped onto this song.
        DropLoader.isExternal(info) || info.hasItemsConforming(to: [.plainText])
    }

    func dropEntered(info: DropInfo) {
        if DropLoader.isExternal(info) {
            DropLoader.bringToFront()
            targeted = true
        } else if info.hasItemsConforming(to: [.plainText]) {
            targeted = true
        }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: DropLoader.isExternal(info) ? .copy : .move)
    }

    func dropExited(info: DropInfo) { targeted = false }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        defer { DropLoader.endInternalDrag() }
        if DropLoader.isExternal(info) {
            DropLoader.fileURLs(from: info.itemProviders(for: DropLoader.types)) { urls in
                // Lands just above the row it was dropped on (and joins the playlist if one is open).
                Task { await library.handleDrop(urls, target: songID, playlist: playlistID, before: songID) }
            }
            return true
        }
        guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let text = object as? String else { return }
            Task { @MainActor in
                if text.hasPrefix("art:"), let artID = UUID(uuidString: String(text.dropFirst(4))) {
                    // A cover-art picture dropped on this song becomes its cover.
                    if let song = library.song(songID) { artwork.assign(artID, to: song, library: library) }
                } else if canReorder {
                    let dragged = DropLoader.songIDs(from: text)
                    if !dragged.isEmpty { library.move(dragged, before: songID, in: playlistID) }
                }
            }
        }
        return true
    }
}

/// The empty strip under the last song: drop here to move a song to the very bottom.
struct EndDropDelegate: DropDelegate {
    let playlistID: UUID?
    let canReorder: Bool
    let library: LibraryStore
    @Binding var targeted: Bool

    func validateDrop(info: DropInfo) -> Bool {
        DropLoader.isExternal(info) || (canReorder && info.hasItemsConforming(to: [.plainText]))
    }

    func dropEntered(info: DropInfo) {
        if DropLoader.isExternal(info) { DropLoader.bringToFront() }
        targeted = true
    }
    func dropExited(info: DropInfo) { targeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: DropLoader.isExternal(info) ? .copy : .move)
    }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        defer { DropLoader.endInternalDrag() }
        if DropLoader.isExternal(info) {
            DropLoader.fileURLs(from: info.itemProviders(for: DropLoader.types)) { urls in
                Task { await library.handleDrop(urls, target: nil, playlist: playlistID, toEnd: true) }
            }
            return true
        }
        guard canReorder else { return false }
        guard let provider = info.itemProviders(for: [.plainText]).first else { return false }
        _ = provider.loadObject(ofClass: NSString.self) { object, _ in
            guard let text = object as? String else { return }
            let dragged = DropLoader.songIDs(from: text)
            guard !dragged.isEmpty else { return }
            Task { @MainActor in library.move(dragged, before: nil, in: playlistID) }
        }
        return true
    }
}

/// Dropping on the library background: audio files and folders import.
struct LibraryDropDelegate: DropDelegate {
    let library: LibraryStore
    let selected: UUID?
    var playlistID: UUID? = nil
    @Binding var targeted: Bool

    func validateDrop(info: DropInfo) -> Bool { DropLoader.isExternal(info) }
    func dropEntered(info: DropInfo) {
        DropLoader.bringToFront()
        targeted = true
    }
    func dropExited(info: DropInfo) { targeted = false }
    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .copy) }

    func performDrop(info: DropInfo) -> Bool {
        targeted = false
        DropLoader.fileURLs(from: info.itemProviders(for: DropLoader.types)) { urls in
            Task { await library.handleDrop(urls, target: selected, playlist: playlistID) }
        }
        return true
    }
}

/// Sits over the whole window: the moment files are dragged in from another app, Ensemble
/// comes to the front. It never takes the drop itself; the playlists, rows and lists do.
struct BringToFrontDropDelegate: DropDelegate {
    func validateDrop(info: DropInfo) -> Bool { info.hasItemsConforming(to: DropLoader.types) }
    func dropEntered(info: DropInfo) { DropLoader.bringToFront() }
    func performDrop(info: DropInfo) -> Bool { false }
}

/// A divider between two panes that you can drag to resize them (like a Mac window split view).
/// Double-click it to snap back to the normal width.
struct PaneDivider: View {
    @Binding var width: Double
    var minWidth: Double
    var maxWidth: Double
    var defaultWidth: Double
    /// Dragging narrower than this snaps the pane to `minWidth` (used to collapse the sidebar to icons).
    var collapseBelow: Double? = nil
    /// Set for a pane on the right: dragging left makes it wider.
    var invert = false

    @State private var startWidth: Double?
    @State private var hovering = false

    var body: some View {
        let active = hovering || startWidth != nil
        ZStack {
            Rectangle().fill(active ? Theme.cyan.opacity(0.85) : Theme.hairline)
                .frame(width: active ? 3 : 1)
        }
        .frame(width: 16)
        .frame(maxHeight: .infinity)
        .contentShape(Rectangle())
            .onHover { inside in
                if inside && !hovering {
                    NSCursor.resizeLeftRight.push()
                } else if !inside && hovering {
                    NSCursor.pop()
                }
                hovering = inside
            }
            .onDisappear {
                if hovering { NSCursor.pop(); hovering = false }
            }
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .global)
                    .onChanged { drag in
                        if startWidth == nil { startWidth = width }
                        var proposed = (startWidth ?? width) + (invert ? -drag.translation.width : drag.translation.width)
                        if let collapseBelow, proposed < collapseBelow { proposed = minWidth }
                        width = min(max(proposed, minWidth), maxWidth)
                    }
                    .onEnded { _ in startWidth = nil }
            )
            .onTapGesture(count: 2) {
                withAnimation(.easeOut(duration: 0.15)) {
                    width = abs(width - defaultWidth) < 1 && collapseBelow != nil ? minWidth : defaultWidth
                }
            }
            // Runs up through the (hidden) title bar so the line reaches the very top of the window.
            .ignoresSafeArea(.container, edges: .top)
            .zIndex(1)
            .help("Drag to resize. Double-click to reset.")
    }
}

/// A soft glow around a panel that follows the music: brighter on louder moments in the
/// frequency range it's tied to. Kept subtle on purpose. Does nothing unless `active` and playing.
struct MusicGlow: ViewModifier {
    @EnvironmentObject private var player: PlayerService
    let active: Bool
    let bands: Range<Int>
    let radius: CGFloat

    private func level() -> Double {
        guard let spectrum = player.spectrum, !bands.isEmpty else { return 0 }
        let time = player.liveTime()
        var sum: Float = 0
        var count: Float = 0
        for band in bands where band >= 0 && band < spectrum.bands {
            sum += spectrum.level(at: time, band: band)
            count += 1
        }
        guard count > 0 else { return 0 }
        return Double(min(1, sum / count * 1.5))
    }

    func body(content: Content) -> some View {
        let running = active && player.isPlaying
        TimelineView(.animation(minimumInterval: 1.0 / 20.0, paused: !running)) { _ in
            let l = running ? level() : 0
            content
                .overlay(
                    RoundedRectangle(cornerRadius: radius)
                        .strokeBorder(Theme.cyan.opacity(running ? 0.10 + 0.40 * l : 0), lineWidth: 1.2)
                        .allowsHitTesting(false)
                )
                .background(
                    RoundedRectangle(cornerRadius: radius)
                        .fill(Theme.cyan.opacity(running ? 0.015 + 0.07 * l : 0))
                        .shadow(color: Theme.cyan.opacity(running ? 0.04 + 0.22 * l : 0), radius: 4 + 10 * l)
                        .allowsHitTesting(false)
                )
                .animation(.easeOut(duration: 0.14), value: l)
        }
    }
}

extension View {
    func musicGlow(active: Bool, bands: Range<Int> = 0..<48, radius: CGFloat = 14) -> some View {
        modifier(MusicGlow(active: active, bands: bands, radius: radius))
    }
}


/// Right-click menu for a song anywhere in the app: add it to a playlist or delete it from Ensemble.
struct SongContextMenu: ViewModifier {
    let song: Song
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var player: PlayerService
    @EnvironmentObject private var master: MasterStore
    @EnvironmentObject private var artwork: ArtworkStore
    @State private var confirmDelete = false
    @State private var artTargeted = false

    func body(content: Content) -> some View {
        content
            // A cover-art picture dragged onto this song anywhere in the app becomes its cover.
            .onDrop(of: [.plainText], isTargeted: $artTargeted) { providers in
                guard let provider = providers.first(where: { $0.canLoadObject(ofClass: NSString.self) }) else { return false }
                _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                    guard let text = object as? String, text.hasPrefix("art:"),
                          let artID = UUID(uuidString: String(text.dropFirst(4))) else { return }
                    Task { @MainActor in artwork.assign(artID, to: song, library: library) }
                }
                return true
            }
            .overlay(
                RoundedRectangle(cornerRadius: 6)
                    .strokeBorder(Theme.cyan, lineWidth: artTargeted ? 2 : 0)
                    .allowsHitTesting(false)
            )
            .contextMenu {
                Menu("Add to Playlist") {
                    ForEach(library.playlists) { playlist in
                        Button(playlist.name) { library.requestAdd([song.id], toPlaylist: playlist.id) }
                    }
                    if !library.playlists.isEmpty { Divider() }
                    Button("New Playlist…") {
                        let playlist = library.createPlaylist(named: "New Playlist")
                        library.add(song.id, toPlaylist: playlist.id)
                    }
                }
                Divider()
                Button("Delete from Ensemble…", role: .destructive) { confirmDelete = true }
            }
            .alert("Delete this song?", isPresented: $confirmDelete) {
                Button("Delete", role: .destructive) {
                    player.stopIfNeeded(removed: [song.id])
                    library.delete([song.id])
                    master.forget([song.id])
                }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("\"\(song.displayName)\" will be removed from Ensemble and all playlists. Your original file is not touched.")
            }
    }
}

extension View {
    func songContextMenu(_ song: Song) -> some View { modifier(SongContextMenu(song: song)) }
}
