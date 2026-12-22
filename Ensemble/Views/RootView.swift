import SwiftUI
import UniformTypeIdentifiers

enum Destination: Hashable {
    case library
    case playlist(UUID)
    case upload
    case samples
    case master
    case coverArt
    case canvas
}

struct RootView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var themes: ThemeStore
    @State private var destination: Destination = .library
    @AppStorage("sidebarWidth") private var sidebarWidth = 232.0

    var body: some View {
        VStack(spacing: 0) {
            GeometryReader { geo in
                // The sidebar can be dragged wider or narrower; the content always keeps room.
                let maxSidebar = max(72, min(380, geo.size.width - 520))
                let width = min(max(sidebarWidth, 72), maxSidebar)
                let compact = width < 150   // narrow: icons only
                HStack(spacing: 0) {
                    SidebarView(destination: $destination, compact: compact)
                        .frame(width: width)
                    PaneDivider(width: $sidebarWidth, minWidth: 72, maxWidth: maxSidebar,
                                defaultWidth: 232, collapseBelow: 120)
                    content
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
            }
            Rectangle().fill(Theme.hairline).frame(height: 1)
            PlayerBar()
        }
        .id(themes.selectedID)   // redraw everything in the new colors
        .background(Theme.background)
        // Christmas: evergreen default text, plus snow, Santa and the sprite on top (clicks pass through).
        .foregroundStyle(themes.current.christmas ? AnyShapeStyle(Theme.textPrimary) : AnyShapeStyle(.primary))
        .overlay { if themes.current.christmas { ChristmasOverlay() } }
        .onDrop(of: DropLoader.types, delegate: BringToFrontDropDelegate())
        .onAppear {
            // Lets the background updater close Ensemble safely (it saves first).
            QuitSignal.install { library.saveNow() }
        }
        .fileImporter(isPresented: $library.showImporter,
                      allowedContentTypes: [.audio, .folder],
                      allowsMultipleSelection: true) { result in
            if case .success(let urls) = result {
                Task { await library.importFiles(urls) }
            }
        }
        .alert("Ensemble", isPresented: Binding(get: { library.message != nil },
                                                 set: { if !$0 { library.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(library.message ?? "")
        }
    }

    @ViewBuilder
    private var content: some View {
        switch destination {
        case .library:
            LibraryView(playlistID: nil)
        case .playlist(let id):
            LibraryView(playlistID: id).id(id)
        case .upload:
            UploadView()
        case .samples:
            SamplesView()
        case .master:
            MasterView()
        case .coverArt:
            CoverArtView()
        case .canvas:
            CanvasView()
        }
    }
}

// MARK: - Sidebar

struct SidebarView: View {
    @Binding var destination: Destination
    var compact = false
    @EnvironmentObject private var library: LibraryStore

    @State private var showNewPlaylist = false
    @State private var newPlaylistName = ""
    @State private var renaming: Playlist?
    @State private var renameText = ""
    @State private var sortedAZ = false
    @State private var deleting: Playlist?
    @State private var dropTarget: UUID?
    @State private var navDropTarget: Destination?
    @State private var draggingTab: String?
    @State private var hoveredTab: String?
    @AppStorage("tabOrder") private var tabOrderRaw = ""

    private struct TabInfo {
        let key: String
        let title: String
        let icon: String
        var glyph: String? = nil
        var bold = false
        let target: Destination
    }

    /// Default order. Upload sits at the bottom; drag any tab to rearrange (saved).
    private static let tabs: [TabInfo] = [
        TabInfo(key: "library", title: "Your Music", icon: "", glyph: "\u{1D11E}", target: .library),   // treble clef
        TabInfo(key: "coverArt", title: "Cover Art", icon: "photo.on.rectangle", target: .coverArt),
        TabInfo(key: "canvas", title: "Canvas", icon: "film", target: .canvas),
        TabInfo(key: "samples", title: "Sample Finder", icon: "custom.vinyl", target: .samples),
        TabInfo(key: "master", title: "Master", icon: "star.fill", target: .master),
        TabInfo(key: "upload", title: "Upload", icon: "arrow.right", bold: true, target: .upload)
    ]

    private var orderedTabs: [TabInfo] {
        let saved = tabOrderRaw.split(separator: ",").map(String.init)
        var list = saved.compactMap { key in Self.tabs.first { $0.key == key } }
        for tab in Self.tabs where !list.contains(where: { $0.key == tab.key }) { list.append(tab) }
        return list
    }

    /// True when the dragged tab would land above `key` (it is coming from below).
    private func insertAtTop(_ key: String) -> Bool {
        let keys = orderedTabs.map(\.key)
        guard let d = draggingTab, let from = keys.firstIndex(of: d), let to = keys.firstIndex(of: key) else { return true }
        return from > to
    }

    /// Dropping a tab on another tab puts it in that spot.
    private func moveTab(_ key: String, before targetKey: String) {
        var keys = orderedTabs.map(\.key)
        guard key != targetKey, let from = keys.firstIndex(of: key), let to = keys.firstIndex(of: targetKey) else { return }
        keys.remove(at: from)
        keys.insert(key, at: to)
        tabOrderRaw = keys.joined(separator: ",")
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            // Logo block: big icon with the title under it, centered, with a shimmer when the app opens.
            VStack(spacing: compact ? 0 : -6) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .scaledToFit()
                    .frame(width: compact ? 52 : 116, height: compact ? 52 : 116)
                    .shimmer()
                if !compact {
                    Text("Ensemble")
                        .font(.system(size: 40, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.gradient)
                        .lineLimit(1)
                        .minimumScaleFactor(0.5)
                        .shimmer()
                }
            }
            .frame(maxWidth: .infinity)
            .padding(.top, 0)
            .padding(.horizontal, compact ? 0 : 8)
            .padding(.bottom, 14)

            // Thin line so the logo reads as its own area, apart from the tabs.
            Rectangle()
                .fill(Theme.cyan.opacity(0.22))
                .frame(height: 1)
                .padding(.horizontal, compact ? 8 : 16)
                .padding(.bottom, 16)

            VStack(spacing: 6) {
                ForEach(orderedTabs, id: \.key) { tab in
                    navRow(tab.title, icon: tab.icon, glyph: tab.glyph, bold: tab.bold,
                           key: tab.key, target: tab.target)
                }
            }
            .padding(.horizontal, 10)

            HStack {
                if !compact {
                    Button { sortedAZ.toggle() } label: {
                        HStack(spacing: 6) {
                            Text("PLAYLISTS")
                                .font(.system(size: 15, weight: .bold))
                            if sortedAZ {
                                Image(systemName: "arrow.down")
                                    .font(.system(size: 11, weight: .bold))
                            }
                        }
                        .foregroundStyle(Theme.cyan)
                    }
                    .buttonStyle(.plain)
                    .help(sortedAZ ? "Sorted A to Z. Click for your original order." : "Click to sort A to Z")
                    Spacer()
                }
                Button {
                    newPlaylistName = ""
                    showNewPlaylist = true
                } label: {
                    Image(systemName: "plus")
                        .font(.system(size: 12, weight: .bold))
                }
                .buttonStyle(.plain)
                .foregroundStyle(Theme.cyan)
                .help("New playlist")
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, compact ? 0 : 18)
            .padding(.top, 14)
            .padding(.bottom, 6)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(sortedAZ
                            ? library.playlists.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
                            : library.playlists) { playlist in
                        playlistRow(playlist)
                    }
                    if library.playlists.isEmpty && !compact {
                        Text("Create a playlist with +, then drag songs onto it.")
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.textSecondary)
                            .padding(.horizontal, 10)
                            .padding(.top, 4)
                    }
                }
                .padding(.horizontal, 10)
            }
            .contextMenu {
                Button("New Playlist…") {
                    newPlaylistName = ""
                    showNewPlaylist = true
                }
            }
            Spacer(minLength: 0)
        }
        .background(Theme.sidebar)
        .alert("Already in this playlist",
               isPresented: Binding(get: { library.pendingAdd != nil },
                                    set: { if !$0 { library.pendingAdd = nil } })) {
            Button("Add Anyway") {
                if let p = library.pendingAdd { library.add(p.ids, toPlaylist: p.playlistID) }
                library.pendingAdd = nil
            }
            Button("Cancel", role: .cancel) { library.pendingAdd = nil }
        } message: {
            let p = library.pendingAdd
            let many = (p?.names.count ?? 1) > 1
            Text("\(p?.names.joined(separator: ", ") ?? "That song") \(many ? "are" : "is") already in \"\(p?.playlistName ?? "this playlist")\". Do you want to add \(many ? "them" : "it") anyway?")
        }
        .alert("Are you sure?", isPresented: Binding(get: { deleting != nil },
                                                      set: { if !$0 { deleting = nil } })) {
            Button("Yes", role: .destructive) {
                if let p = deleting {
                    if destination == .playlist(p.id) { destination = .library }
                    library.deletePlaylist(p.id)
                }
                deleting = nil
            }
            Button("No", role: .cancel) { deleting = nil }
        } message: {
            Text("Delete the playlist \"\(deleting?.name ?? "")\"? Your songs stay in the library.")
        }
        .alert("New Playlist", isPresented: $showNewPlaylist) {
            TextField("Name", text: $newPlaylistName)
            Button("Create") {
                let playlist = library.createPlaylist(named: newPlaylistName)
                destination = .playlist(playlist.id)
            }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename Playlist", isPresented: Binding(get: { renaming != nil },
                                                        set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $renameText)
            Button("Save") {
                if let renaming { library.renamePlaylist(renaming.id, to: renameText) }
                renaming = nil
            }
            Button("Cancel", role: .cancel) { renaming = nil }
        }
    }

    private func navRow(_ title: String, icon: String, glyph: String? = nil, bold: Bool = false,
                        key: String, target: Destination) -> some View {
        let selected = destination == target
        return Button { destination = target } label: {
            HStack(spacing: 12) {
                // The icon sits directly on the tab square (no second box around it).
                Group {
                    if let glyph {
                        // The clef's text box sits low, so lift it to the visual center.
                        Text(glyph).font(.system(size: 38, weight: .regular))
                            .offset(y: -4)
                    } else if icon == "custom.vinyl" {
                        VinylIcon()
                            .frame(width: 32, height: 32)
                    } else {
                        Image(systemName: icon)
                            .font(.system(size: 23, weight: bold ? .black : .semibold))
                    }
                }
                .foregroundStyle(selected ? Color.white : Theme.cyan)
                .frame(width: 44, height: 44)
                if !compact {
                    Text(title)
                        .font(.system(size: 15, weight: selected ? .bold : .semibold))
                        .lineLimit(1)
                    Spacer(minLength: 0)
                }
            }
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .padding(.horizontal, 8)
            .padding(.vertical, 5)
            // Every tab sits in its own bordered square; the tab you're on is filled and lit in the theme color.
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(navDropTarget == target && draggingTab == nil ? Theme.cyan.opacity(0.28)
                          : (selected ? Theme.blue.opacity(0.50) : Theme.blue.opacity(0.07)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Theme.cyan : Theme.cyan.opacity(0.28), lineWidth: selected ? 2 : 1)
            )
            .shadow(color: selected ? Theme.cyan.opacity(0.35) : .clear, radius: 6)
            .overlay(alignment: insertAtTop(key) ? .top : .bottom) {
                // Insertion line: shows where the dragged tab will land; gone as soon as it drops.
                if navDropTarget == target, let dragging = draggingTab, dragging != key {
                    Capsule().fill(Theme.cyan)
                        .frame(height: 3)
                        .padding(.horizontal, 4)
                        .offset(y: insertAtTop(key) ? -4.5 : 4.5)
                        .shadow(color: Theme.cyan.opacity(0.8), radius: 4)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
        // Pops up a little under the mouse and settles back when it leaves.
        .scaleEffect(hoveredTab == key ? 1.05 : 1.0)
        .offset(y: hoveredTab == key ? -2 : 0)
        .zIndex(hoveredTab == key ? 1 : 0)
        .animation(.spring(response: 0.25, dampingFraction: 0.7), value: hoveredTab)
        .onHover { inside in
            if inside {
                hoveredTab = key
            } else if hoveredTab == key {
                hoveredTab = nil
            }
        }
        .onDrag {
            draggingTab = key
            return NSItemProvider(object: "tab:\(key)" as NSString)
        } preview: {
            // Fully opaque drag image (the default one is see-through).
            HStack(spacing: 10) {
                if let glyph { Text(glyph).font(.system(size: 30)) }
                else if icon == "custom.vinyl" { VinylIcon().frame(width: 26, height: 26) }
                else { Image(systemName: icon).font(.system(size: 20, weight: .bold)) }
                Text(title).font(.system(size: 15, weight: .bold)).lineLimit(1)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minWidth: 150, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.blue))
            )
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Theme.cyan, lineWidth: 2))
        }
        .onDrop(of: [.plainText] + DropLoader.types, isTargeted: Binding(
            get: { navDropTarget == target },
            set: { navDropTarget = $0 ? target : (navDropTarget == target ? nil : navDropTarget) }
        )) { providers in
            // Files dropped on "Your Music" are added to the library.
            if target == .library,
               DropLoader.isExternal(providers) {
                DropLoader.fileURLs(from: providers) { urls in
                    Task { await library.handleDrop(urls, target: nil) }
                }
                return true
            }
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? String else { return }
                if text.hasPrefix("tab:") {
                    let moved = String(text.dropFirst(4))
                    Task { @MainActor in
                        moveTab(moved, before: key)
                        draggingTab = nil
                        navDropTarget = nil
                    }
                    return
                }
                Task { @MainActor in draggingTab = nil }
                guard let songID = DropLoader.songIDs(from: text).first else { return }
                Task { @MainActor in
                    switch target {
                    case .upload: library.uploadQueue.insert(songID)
                    case .samples: library.sampleSongID = songID
                    case .master: library.masterSongID = songID
                    case .coverArt: library.artSongID = songID
                    case .canvas: library.canvasSongID = songID
                    default: break
                    }
                    destination = target
                }
            }
            return true
        }
    }

    private func playlistRow(_ playlist: Playlist) -> some View {
        let target = Destination.playlist(playlist.id)
        let selected = destination == target
        let hovering = dropTarget == playlist.id
        return Button { destination = target } label: {
            HStack(spacing: 10) {
                Image(systemName: "music.note.list")
                    .frame(width: 22)
                    .foregroundStyle(selected ? Theme.cyan : Theme.textSecondary)
                if !compact {
                    Text(playlist.name)
                        .font(.system(size: 13, weight: selected ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer()
                    Text("\(playlist.songIDs.count)")
                        .font(.system(size: 11))
                        .foregroundStyle(Theme.textSecondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(RoundedRectangle(cornerRadius: 8)
                .fill(hovering ? Theme.cyan.opacity(0.28) : (selected ? Theme.blue.opacity(0.22) : .clear)))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
        .help(playlist.name)
        .onDrop(of: [.plainText] + DropLoader.types, isTargeted: Binding(
            get: { dropTarget == playlist.id },
            set: {
                dropTarget = $0 ? playlist.id : (dropTarget == playlist.id ? nil : dropTarget)
                if $0 { DropLoader.bringToFront() }
            }
        )) { providers in
            // Files from the Desktop, Finder or another player: import them and add them all to this playlist.
            if DropLoader.isExternal(providers) {
                DropLoader.fileURLs(from: providers) { urls in
                    Task { await library.handleDrop(urls, target: nil, playlist: playlist.id) }
                }
                return true
            }
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? String else { return }
                let ids = DropLoader.songIDs(from: text)
                guard !ids.isEmpty else { return }
                // Every dragged song is added (once) to this playlist; one with the same name asks first.
                Task { @MainActor in library.requestAdd(ids, toPlaylist: playlist.id) }
            }
            return true
        }
        .contextMenu {
            Button("Rename…") {
                renameText = playlist.name
                renaming = playlist
            }
            Button("Delete Playlist…", role: .destructive) {
                deleting = playlist
            }
        }
    }
}


/// A solid vinyl record: one solid disc in the tab's color, with a smaller, darker label and a spindle dot.
struct VinylIcon: View {
    var body: some View {
        GeometryReader { geo in
            let size = min(geo.size.width, geo.size.height)
            ZStack {
                Circle().fill()
                Circle().fill(Color.black.opacity(0.5))
                    .frame(width: size * 0.38, height: size * 0.38)
                Circle().fill()
                    .frame(width: size * 0.07, height: size * 0.07)
            }
            .frame(width: size, height: size)
        }
    }
}


/// A soft band of light that sweeps across the view when it first appears.
private struct ShimmerModifier: ViewModifier {
    @State private var phase: CGFloat = -0.6

    func body(content: Content) -> some View {
        content
            .overlay(
                GeometryReader { geo in
                    LinearGradient(
                        colors: [.clear, Color.white.opacity(0.75), .clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(width: geo.size.width * 0.5)
                    .rotationEffect(.degrees(20))
                    .offset(x: geo.size.width * phase)
                    .blendMode(.plusLighter)
                }
                .allowsHitTesting(false)
                .mask(content)
            )
            .onAppear {
                phase = -0.6
                withAnimation(.easeInOut(duration: 1.4).delay(0.35)) { phase = 1.2 }
            }
    }
}

extension View {
    func shimmer() -> some View { modifier(ShimmerModifier()) }
}
