import SwiftUI

/// Receives audio files opened from Finder ("Open With" or double-click) once Ensemble is the default.
final class EnsembleAppDelegate: NSObject, NSApplicationDelegate {
    static var pending: [URL] = []

    func application(_ application: NSApplication, open urls: [URL]) {
        Self.pending.append(contentsOf: urls)
        NotificationCenter.default.post(name: .ensembleOpenFiles, object: nil)
    }
}

extension Notification.Name {
    static let ensembleOpenFiles = Notification.Name("ensembleOpenFiles")
}

@main
struct EnsembleApp: App {
    @NSApplicationDelegateAdaptor(EnsembleAppDelegate.self) private var appDelegate
    @StateObject private var library = LibraryStore()
    @StateObject private var player = PlayerService()
    @StateObject private var uploader = UploadService()
    @StateObject private var themes = ThemeStore.shared
    @StateObject private var columns = ColumnLayout()
    @StateObject private var bounce = BounceWatcher()
    @StateObject private var master = MasterStore()
    @StateObject private var artwork = ArtworkStore()
    @StateObject private var canvasStore = CanvasStore()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(library)
                .environmentObject(player)
                .environmentObject(uploader)
                .environmentObject(themes)
                .environmentObject(columns)
                .environmentObject(master)
                .environmentObject(artwork)
                .environmentObject(canvasStore)
                .frame(minWidth: 800, minHeight: 560)
                .preferredColorScheme(.dark)
                .onAppear {
                    bounce.start(library: library, player: player)
                    openPendingFiles()
                }
                .onReceive(NotificationCenter.default.publisher(for: .ensembleOpenFiles)) { _ in
                    openPendingFiles()
                }
                .onReceive(NotificationCenter.default.publisher(for: NSApplication.willTerminateNotification)) { _ in
                    library.saveNow()
                }
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("Import Music…") { library.showImporter = true }
                    .keyboardShortcut("o")
                Button("Show Bounce Folder (Ableton Exports)") { BounceWatcher.showInFinder() }
                    .keyboardShortcut("b", modifiers: [.command, .shift])
            }
            CommandMenu("Playback") {
                Button("Play / Pause") { player.spaceBar() }
                Button("Next Song") { player.next() }
                Button("Previous Song") { player.previous() }
                Divider()
                Button("Shuffle") { player.shuffle.toggle() }
                    .keyboardShortcut("s", modifiers: .command)
                Button("Repeat") { player.repeatMode = player.repeatMode == .off ? .all : (player.repeatMode == .all ? .one : .off) }
                    .keyboardShortcut("r", modifiers: .command)
            }
            CommandMenu("Theme") {
                Picker("Theme", selection: $themes.selectedID) {
                    ForEach(Palette.blues) { Text($0.name).tag($0.id) }
                    Divider()
                    ForEach(Palette.reds) { Text($0.name).tag($0.id) }
                    Divider()
                    ForEach(Palette.greens) { Text($0.name).tag($0.id) }
                    Divider()
                    ForEach(Palette.festive) { Text("🎄 " + $0.name).tag($0.id) }
                }
                .pickerStyle(.inline)
            }
        }

        Settings {
            SettingsView()
                .preferredColorScheme(.dark)
        }
    }

    private func openPendingFiles() {
        let urls = EnsembleAppDelegate.pending
        EnsembleAppDelegate.pending = []
        guard !urls.isEmpty else { return }
        Task { @MainActor in
            await library.importFiles(urls)
            if let first = library.songs.first { player.play(first, in: library.songs) }
        }
    }
}
