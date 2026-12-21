import SwiftUI
import UniformTypeIdentifiers

/// The Cover Art tab: a gallery of artwork, every picture converted to 3000x3000 and ready to upload,
/// plus an inspector to name it and assign it to a song.
struct CoverArtView: View {
    @EnvironmentObject private var library: LibraryStore
    @EnvironmentObject private var artwork: ArtworkStore

    @State private var selectedID: UUID?
    @State private var dropTargeted = false
    @State private var focusSongID: UUID?
    @State private var songSearch = ""
    @State private var paneSpace = 800.0
    @State private var copying = false          // "Copy to Song" is armed: the photo follows the mouse
    @State private var mouse = CGPoint.zero
    @State private var grabbedAt: Date?         // when the inspector picture was picked up to drag
    @State private var hoveredSongID: UUID?
    private var maxInspector: Double { max(240, min(520, paneSpace - 16 - 420)) }
    @AppStorage("coverInspectorWidth") private var inspectorWidth = 330.0

    private var selected: ArtworkItem? { artwork.item(selectedID) }

    private func selectFirstIfNeeded() {
        if selectedID == nil || artwork.item(selectedID) == nil {
            selectedID = artwork.items.first?.id
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            gallery
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            PaneDivider(width: Binding(get: { inspectorWidth }, set: { inspectorWidth = $0 }),
                        minWidth: 240, maxWidth: maxInspector, defaultWidth: 330,
                        invert: true)
            inspector
                .frame(width: min(inspectorWidth, maxInspector))
                .background(Theme.sidebar.opacity(0.6))
        }
        .coordinateSpace(name: "coverRoot")
        .onContinuousHover(coordinateSpace: .named("coverRoot")) { phase in
            if case .active(let point) = phase {
                mouse = point
                if let t = grabbedAt, Date().timeIntervalSince(t) > 0.6 { grabbedAt = nil }
            }
        }
        .overlay(alignment: .topLeading) {
            if copying, let item = selected, let image = NSImage(contentsOf: item.thumbURL) {
                Image(nsImage: image)
                    .resizable()
                    .scaledToFill()
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Theme.cyan, lineWidth: 2))
                    .shadow(color: Theme.cyan.opacity(0.9), radius: 10)
                    .shadow(color: .black.opacity(0.4), radius: 6, y: 3)
                    .offset(x: mouse.x + 12, y: mouse.y + 12)
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: selectedID) { _, _ in copying = false }
        // The inspector is always open, starting with the first picture selected.
        .onAppear { selectFirstIfNeeded() }
        .onChange(of: artwork.items.map(\.id)) { _, _ in selectFirstIfNeeded() }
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
                        Text("Drop photos to add them as 3000×3000 cover art")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(Theme.cyan)
                    }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $dropTargeted) { providers in
            DropLoader.fileURLs(from: providers) { urls in
                Task { await artwork.add(urls) }
            }
            return true
        }
        .onReceive(library.$artSongID) { id in
            guard let id else { return }
            focusSongID = id
            library.artSongID = nil
        }
        .alert("Cover Art", isPresented: Binding(get: { artwork.message != nil },
                                                  set: { if !$0 { artwork.message = nil } })) {
            Button("OK", role: .cancel) {}
        } message: {
            Text(artwork.message ?? "")
        }
    }

    // MARK: - Gallery

    private var gallery: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                Spacer().frame(height: 22)
                HStack(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text("ARTWORK")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(Theme.cyan)
                        Text("Cover Art")
                            .font(.system(size: 34, weight: .heavy))
                        Text("\(artwork.items.count) picture\(artwork.items.count == 1 ? "" : "s") · every photo is converted to 3000 × 3000")
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.textSecondary)
                    }
                    Spacer()
                    Button {
                        chooseImages()
                    } label: { ActionLabel("Add Photos", icon: "plus") }
                        .buttonStyle(PrimaryButtonStyle())
                }
                if let focus = library.song(focusSongID) {
                    HStack(spacing: 8) {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(Theme.cyan)
                        Text("Choosing art for \"\(focus.displayName)\". Double-click a picture to use it.")
                            .font(.system(size: 12))
                        Spacer()
                        Button { focusSongID = nil } label: { ActionLabel("Done", icon: "checkmark") }.buttonStyle(PrimaryButtonStyle())
                    }
                    .padding(10)
                    .glassPanel(radius: 10)
                }
            }
            .padding(.horizontal, 28)
            .padding(.bottom, 16)

            if artwork.items.isEmpty {
                VStack(spacing: 14) {
                    Spacer()
                    Image(systemName: "photo.on.rectangle")
                        .font(.system(size: 54))
                        .foregroundStyle(Theme.gradient)
                    Text("Drop photos here")
                        .font(.title3.weight(.semibold))
                    Text("JPEG, PNG, HEIC, TIFF, GIF, BMP, WebP and camera RAW all work. Videos don't.\nEach one is saved as a 3000 × 3000 JPEG, ready to upload.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(Theme.textSecondary)
                    Button { chooseImages() } label: { ActionLabel("Add Photos", icon: "plus") }.buttonStyle(PrimaryButtonStyle())
                    Spacer()
                }
                .frame(maxWidth: .infinity)
            } else {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 16), count: 4), spacing: 18) {
                        ForEach(artwork.items) { item in
                            tile(item)
                        }
                    }
                    .padding(.horizontal, 28)
                    .padding(.bottom, 28)
                }
            }
        }
    }

    private func tile(_ item: ArtworkItem) -> some View {
        let isSelected = selectedID == item.id
        let assigned = library.song(item.songID)
        return VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let image = NSImage(contentsOf: item.thumbURL) {
                        Image(nsImage: image).resizable().scaledToFill()
                    } else {
                        Theme.panel
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(isSelected ? Theme.cyan : Theme.hairline, lineWidth: isSelected ? 2.5 : 1))
                if assigned != nil {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(Theme.cyan)
                        .background(Circle().fill(Color.black))
                        .padding(8)
                }
            }
            Text(item.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Text(assigned?.displayName ?? "Not assigned")
                .font(.system(size: 11))
                .foregroundStyle(assigned == nil ? Theme.textSecondary : Theme.cyan)
                .lineLimit(1)
        }
        .contentShape(Rectangle())
        .onTapGesture(count: 2) {
            if let focus = library.song(focusSongID) {
                artwork.assign(item.id, to: focus, library: library)
            }
            selectedID = item.id
        }
        .onTapGesture { selectedID = item.id }
        // Drag a picture onto any song to make it that song's cover ("art:" marks it as artwork).
        .onDrag({
            selectedID = item.id
            return NSItemProvider(object: ("art:" + item.id.uuidString) as NSString)
        }, preview: {
            Group {
                if let image = NSImage(contentsOf: item.thumbURL) {
                    Image(nsImage: image).resizable().scaledToFill()
                } else {
                    Theme.panel
                }
            }
            .frame(width: 90, height: 90)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        })
        .contextMenu {
            Button("Export 3000×3000…") { artwork.export(item.id) }
            if item.songID != nil { Button("Remove from Song") { artwork.unassign(item.id) } }
            Divider()
            Button("Delete", role: .destructive) {
                if selectedID == item.id { selectedID = nil }
                artwork.delete(item.id)
            }
        }
    }

    private func chooseImages() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = true
        panel.message = "Choose photos. Each is converted to 3000 × 3000."
        panel.begin { response in
            guard response == .OK else { return }
            let urls = panel.urls
            Task { @MainActor in await artwork.add(urls) }
        }
    }

    // MARK: - Inspector

    @ViewBuilder
    private var inspector: some View {
        if let item = selected {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Spacer().frame(height: 22)
                    if let image = NSImage(contentsOf: item.thumbURL) {
                        Image(nsImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder((grabbedAt != nil || copying) ? Theme.cyan : Theme.hairline,
                                              lineWidth: (grabbedAt != nil || copying) ? 3 : 1))
                            .shadow(color: Theme.cyan.opacity((grabbedAt != nil || copying) ? 0.85 : 0),
                                    radius: (grabbedAt != nil || copying) ? 14 : 0)
                            .animation(.easeOut(duration: 0.2), value: grabbedAt != nil || copying)
                            // Drag this picture onto any song to make it that song's cover.
                            .onDrag({
                                grabbedAt = Date()
                                return NSItemProvider(object: ("art:" + item.id.uuidString) as NSString)
                            }, preview: {
                                Image(nsImage: image)
                                    .resizable()
                                    .scaledToFill()
                                    .frame(width: 90, height: 90)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                            })
                    }
                    EditableCell(placeholder: "Name", value: item.name) { artwork.rename(item.id, to: $0) }
                        .textFieldStyle(.plain)
                        .font(.system(size: 16, weight: .semibold))
                    Text("3000 × 3000 · JPEG · ready to upload")
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.textSecondary)
                    Button { copying.toggle() } label: {
                        HStack(spacing: 6) {
                            Image(systemName: copying ? "xmark" : "plus")
                            Text(copying ? "Cancel" : "Copy to Song")
                                .lineLimit(1)
                                .minimumScaleFactor(0.8)
                        }
                        .frame(maxWidth: .infinity)   // stretches across the whole sidebar, text in the middle
                    }
                    .buttonStyle(PrimaryButtonStyle())
                    .shadow(color: Theme.cyan.opacity(copying ? 0.8 : 0), radius: copying ? 10 : 0)
                    .animation(.easeOut(duration: 0.2), value: copying)
                    Text(copying
                         ? "The picture is following your mouse. Scroll the list below and click a song to give it this cover."
                         : "Drag the picture onto any song, or press Copy to Song and click a song in the list.")
                        .font(.system(size: 12))
                        .foregroundStyle(copying ? Theme.cyan : Theme.textSecondary)
                    Divider()
                    Text("USE AS COVER FOR")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(Theme.textSecondary)
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass").foregroundStyle(Theme.textSecondary)
                        TextField("Search songs", text: $songSearch).textFieldStyle(.plain)
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .glassPanel(radius: 18)
                    LazyVStack(spacing: 0) {
                        ForEach(filteredSongs) { song in
 Group {
                            Button {
                                artwork.assign(item.id, to: song, library: library)
                                copying = false
                            } label: {
                                HStack(spacing: 10) {
                                    ArtView(song: song, size: 34, radius: 5)
                                    Text(song.displayName)
                                        .font(.system(size: 13, weight: .semibold))
                                        .lineLimit(1)
                                    Spacer(minLength: 4)
                                    if item.songID == song.id {
                                        Image(systemName: "checkmark.circle.fill").foregroundStyle(Theme.cyan)
                                    }
                                }
                                .padding(.vertical, 5)
                                .padding(.horizontal, 6)
                                .background(song.id == focusSongID ? Theme.blue.opacity(0.28) : .clear)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            // Rows light up in the theme color as the mouse passes over them.
                            .background(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .fill(Theme.cyan.opacity(hoveredSongID == song.id ? (copying ? 0.30 : 0.18) : 0))
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    .strokeBorder(Theme.cyan.opacity(hoveredSongID == song.id ? 0.9 : 0), lineWidth: 1.5)
                            )
                            .shadow(color: Theme.cyan.opacity(hoveredSongID == song.id ? 0.55 : 0), radius: 6)
                            .animation(.easeOut(duration: 0.12), value: hoveredSongID)
                            .onHover { inside in
                                if inside { hoveredSongID = song.id }
                                else if hoveredSongID == song.id { hoveredSongID = nil }
                            }
                        
 }
 .songContextMenu(song)
}
                    }
                }
                .padding(.horizontal, 18)
                .padding(.bottom, 24)
            }
        } else {
            VStack(spacing: 10) {
                Image(systemName: "photo").font(.system(size: 40)).foregroundStyle(Theme.textSecondary)
                Text("Select a picture").font(.system(size: 14, weight: .semibold))
                Text("Click one to rename it and give it to a song.")
                    .font(.system(size: 12)).foregroundStyle(Theme.textSecondary)
                    .multilineTextAlignment(.center)
            }
            .padding(24)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    private var filteredSongs: [Song] {
        guard !songSearch.isEmpty else { return library.songs }
        return library.songs.filter {
            $0.displayName.localizedCaseInsensitiveContains(songSearch) ||
            $0.originalName.localizedCaseInsensitiveContains(songSearch)
        }
    }
}
