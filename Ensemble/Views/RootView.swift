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
    @State private var dropTarget: UUID?
    @State private var navDropTarget: Destination?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 10) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable()
                    .frame(width: 34, height: 34)
                if !compact {
                    Text("Ensemble")
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                        .foregroundStyle(Theme.gradient)
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                }
            }
            .frame(maxWidth: .infinity, alignment: compact ? .center : .leading)
            .padding(.top, 38)
            .padding(.horizontal, compact ? 0 : 18)
            .padding(.bottom, 22)

            VStack(spacing: 6) {
                navRow("Your Music", icon: "", glyph: "\u{1D11E}", target: .library)   // treble clef
                navRow("Cover Art", icon: "photo.on.rectangle", target: .coverArt)
                navRow("Canvas", icon: "film", target: .canvas)
                navRow("Upload", icon: "arrow.right", bold: true, target: .upload)
                navRow("Sample Finder", icon: "custom.ear", target: .samples)
                navRow("Master", icon: "star.fill", target: .master)
            }
            .padding(.horizontal, 10)

            HStack {
                if !compact {
                    Text("PLAYLISTS")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(Theme.textSecondary)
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
            .padding(.top, 26)
            .padding(.bottom, 8)

            ScrollView {
                VStack(spacing: 2) {
                    ForEach(library.playlists) { playlist in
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
            Spacer(minLength: 0)
        }
        .background(Theme.sidebar)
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
                        target: Destination) -> some View {
        let selected = destination == target
        return Button { destination = target } label: {
            HStack(spacing: 12) {
                // The icon sits directly on the tab square (no second box around it).
                Group {
                    if let glyph {
                        // The clef's text box sits low, so lift it to the visual center.
                        Text(glyph).font(.system(size: 38, weight: .regular))
                            .offset(y: -4)
                    } else if icon == "custom.ear" {
                        EarShape()
                            .stroke(style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                            .frame(width: 28, height: 28)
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
                    .fill(navDropTarget == target ? Theme.cyan.opacity(0.28)
                          : (selected ? Theme.blue.opacity(0.50) : Theme.blue.opacity(0.07)))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(selected ? Theme.cyan : Theme.cyan.opacity(0.28), lineWidth: selected ? 2 : 1)
            )
            .shadow(color: selected ? Theme.cyan.opacity(0.35) : .clear, radius: 6)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(selected ? Theme.textPrimary : Theme.textSecondary)
        .help(title)
        .onDrop(of: [.plainText], isTargeted: Binding(
            get: { navDropTarget == target },
            set: { navDropTarget = $0 ? target : (navDropTarget == target ? nil : navDropTarget) }
        )) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? String, let songID = UUID(uuidString: text) else { return }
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
        .onDrop(of: [.plainText], isTargeted: Binding(
            get: { dropTarget == playlist.id },
            set: { dropTarget = $0 ? playlist.id : (dropTarget == playlist.id ? nil : dropTarget) }
        )) { providers in
            guard let provider = providers.first else { return false }
            _ = provider.loadObject(ofClass: NSString.self) { object, _ in
                guard let text = object as? String, let songID = UUID(uuidString: text) else { return }
                Task { @MainActor in library.add(songID, toPlaylist: playlist.id) }
            }
            return true
        }
        .contextMenu {
            Button("Rename…") {
                renameText = playlist.name
                renaming = playlist
            }
            Button("Delete Playlist", role: .destructive) {
                if destination == target { destination = .library }
                library.deletePlaylist(playlist.id)
            }
        }
    }
}


/// A drawn ear: the outer rim with the lobe, and the inner curl.
struct EarShape: Shape {
    func path(in rect: CGRect) -> Path {
        func p(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: rect.minX + rect.width * x, y: rect.minY + rect.height * y)
        }
        var path = Path()
        // Outer rim and lobe
        path.move(to: p(0.40, 0.94))
        path.addCurve(to: p(0.13, 0.46), control1: p(0.22, 0.90), control2: p(0.12, 0.70))
        path.addCurve(to: p(0.52, 0.06), control1: p(0.14, 0.20), control2: p(0.30, 0.06))
        path.addCurve(to: p(0.86, 0.46), control1: p(0.76, 0.06), control2: p(0.90, 0.24))
        path.addCurve(to: p(0.64, 0.82), control1: p(0.83, 0.64), control2: p(0.66, 0.68))
        path.addCurve(to: p(0.40, 0.94), control1: p(0.62, 0.92), control2: p(0.52, 0.97))
        // Inner curl
        path.move(to: p(0.40, 0.66))
        path.addCurve(to: p(0.45, 0.30), control1: p(0.30, 0.56), control2: p(0.30, 0.36))
        path.addCurve(to: p(0.66, 0.46), control1: p(0.58, 0.25), control2: p(0.70, 0.34))
        path.addCurve(to: p(0.55, 0.50), control1: p(0.64, 0.52), control2: p(0.58, 0.54))
        return path
    }
}
