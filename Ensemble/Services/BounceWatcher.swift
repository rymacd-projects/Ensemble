import Foundation
import AppKit

/// Watches ~/Music/Ensemble/Bounce. Export a song from Ableton (or anything else) into that folder
/// and Ensemble imports it, puts it at the top of the library and starts playing it.
/// Imported files are moved into Bounce/Imported so they are never imported twice.
@MainActor
final class BounceWatcher: ObservableObject {
    static let autoplayKey = "bounce.autoplay"

    /// The real home folder (the sandbox changes NSHomeDirectory to the app's container).
    static let realHome: URL = {
        if let pw = getpwuid(getuid()), let dir = pw.pointee.pw_dir {
            return URL(fileURLWithPath: String(cString: dir), isDirectory: true)
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }()
    static let folder = realHome.appendingPathComponent("Music/Ensemble/Bounce", isDirectory: true)
    static let importedFolder = folder.appendingPathComponent("Imported", isDirectory: true)

    /// Lossless first, so a WAV + MP3 export of the same song only imports the WAV.
    private static let preference = ["wav", "aif", "aiff", "flac", "alac", "caf", "m4a", "aac", "mp3", "mp4"]

    @Published private(set) var lastImported: String?

    private weak var library: LibraryStore?
    private weak var player: PlayerService?
    private var timer: Timer?
    private var sizes: [String: (size: Int, stableChecks: Int)] = [:]
    private var busy = false
    private var done = Set<String>()

    func start(library: LibraryStore, player: PlayerService) {
        guard timer == nil else { return }
        self.library = library
        self.player = player
        try? FileManager.default.createDirectory(at: Self.importedFolder, withIntermediateDirectories: true)
        timer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check()
    }

    static func showInFinder() {
        try? FileManager.default.createDirectory(at: importedFolder, withIntermediateDirectories: true)
        NSWorkspace.shared.activateFileViewerSelecting([folder])
    }

    /// A file counts as finished once its size has stayed the same for two checks in a row
    /// (Ableton writes the file gradually while it renders).
    private func check() {
        guard !busy else { return }
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(at: Self.folder,
                                                      includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey],
                                                      options: [.skipsHiddenFiles]) else { return }
        var ready: [URL] = []
        var seen = Set<String>()
        for url in items {
            let ext = url.pathExtension.lowercased()
            guard LibraryStore.audioExtensions.contains(ext), !done.contains(url.lastPathComponent),
                  let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                  values.isRegularFile == true else { continue }
            let size = values.fileSize ?? 0
            let key = url.lastPathComponent
            seen.insert(key)
            if let previous = sizes[key], previous.size == size, size > 0 {
                let stable = previous.stableChecks + 1
                sizes[key] = (size, stable)
                if stable >= 2 { ready.append(url) }
            } else {
                sizes[key] = (size, 0)
            }
        }
        sizes = sizes.filter { seen.contains($0.key) }
        guard !ready.isEmpty else { return }
        busy = true
        Task {
            await importReady(ready)
            busy = false
        }
    }

    private func rank(_ url: URL) -> Int {
        Self.preference.firstIndex(of: url.pathExtension.lowercased()) ?? Self.preference.count
    }

    private func importReady(_ files: [URL]) async {
        guard let library else { return }
        // One song per name: keep the best format, move the other copies out of the way.
        let groups = Dictionary(grouping: files) { $0.deletingPathExtension().lastPathComponent.lowercased() }
        var newest: Song?
        for (_, group) in groups.sorted(by: { $0.key < $1.key }) {
            let sorted = group.sorted { rank($0) < rank($1) }
            if let song = await library.importBounced(sorted[0]) { newest = song }
            for file in sorted {
                moveToImported(file)
                sizes[file.lastPathComponent] = nil
            }
        }
        guard let song = newest else { return }
        lastImported = song.originalName
        NSApp.activate(ignoringOtherApps: true)
        let autoplay = UserDefaults.standard.object(forKey: Self.autoplayKey) as? Bool ?? true
        if autoplay, let player {
            player.play(song, in: library.songs)
        }
    }

    private func moveToImported(_ file: URL) {
        let fm = FileManager.default
        try? fm.createDirectory(at: Self.importedFolder, withIntermediateDirectories: true)
        var destination = Self.importedFolder.appendingPathComponent(file.lastPathComponent)
        var n = 2
        while fm.fileExists(atPath: destination.path) {
            let stem = file.deletingPathExtension().lastPathComponent
            destination = Self.importedFolder.appendingPathComponent("\(stem) \(n).\(file.pathExtension)")
            n += 1
        }
        if (try? fm.moveItem(at: file, to: destination)) == nil {
            done.insert(file.lastPathComponent)   // couldn't move it: just never import it again
        }
    }
}
