import Foundation
import AVFoundation
import AppKit

/// Owns every song and playlist: importing, editing, analysing and saving.
@MainActor
final class LibraryStore: ObservableObject {
    @Published private(set) var songs: [Song] = []
    @Published private(set) var playlists: [Playlist] = []
    @Published private(set) var analyzing: Set<UUID> = []
    @Published var message: String?
    @Published var showImporter = false
    /// Songs dropped onto the Upload tab / Sample Finder tab, picked up by those screens.
    @Published var uploadQueue: Set<UUID> = []
    @Published var sampleSongID: UUID?
    @Published var masterSongID: UUID?
    @Published var artSongID: UUID?
    @Published var canvasSongID: UUID?

    static let audioExtensions: Set<String> = ["mp3", "m4a", "aac", "wav", "aif", "aiff", "flac", "caf", "alac", "mp4"]
    static let imageExtensions: Set<String> = ["jpg", "jpeg", "png", "heic", "tiff", "tif", "gif", "bmp", "webp"]

    private var saveTask: Task<Void, Never>?

    init() {
        load()
        resetNamesToFileNamesOnce()
        remeasureBPMOnce()
        detectKeysOnce()
    }

    /// One time: every song's title becomes its file name without the ending (".wav" etc.).
    private func resetNamesToFileNamesOnce() {
        let key = "fileNameTitlesVersion"
        guard UserDefaults.standard.integer(forKey: key) < 1 else { return }
        for i in songs.indices {
            songs[i].creativeName = (songs[i].originalName as NSString).deletingPathExtension
        }
        UserDefaults.standard.set(1, forKey: key)
        scheduleSave()
    }

    /// One time after the Key column arrived: listen to every saved song that has no key yet.
    private func detectKeysOnce() {
        let todo = songs.filter { $0.key == nil }.map { ($0.id, $0.url) }
        guard !todo.isEmpty else { return }
        Task { [self] in
            for (id, url) in todo {
                analyzing.insert(id)
                let key = await Task.detached(priority: .utility) { KeyDetector.detect(url: url) }.value
                if let key { update(id) { $0.key = key } }
                analyzing.remove(id)
            }
        }
    }

    /// One time after the more precise BPM detector arrived: re-measure every saved song so the
    /// old whole-number BPMs become two-decimal ones. Runs quietly in the background.
    private func remeasureBPMOnce() {
        let key = "bpmVersion"
        guard UserDefaults.standard.integer(forKey: key) < 2, !songs.isEmpty else {
            UserDefaults.standard.set(2, forKey: key)
            return
        }
        let targets = songs.map { ($0.id, $0.url) }
        Task { [self] in
            for (id, url) in targets {
                analyzing.insert(id)
                let bpm = await Task.detached(priority: .utility) { BPMDetector.detect(url: url) }.value
                if let bpm { update(id) { $0.bpm = bpm } }
                analyzing.remove(id)
            }
            UserDefaults.standard.set(2, forKey: key)
        }
    }

    func song(_ id: UUID?) -> Song? {
        guard let id else { return nil }
        return songs.first { $0.id == id }
    }

    func songs(in playlist: Playlist) -> [Song] {
        playlist.songIDs.compactMap { id in songs.first { $0.id == id } }
    }

    // MARK: - Import

    /// Imports audio files (and folders of them). Images are ignored here.
    /// - `playlist`: also add every imported song to that playlist (they always stay in the library too).
    /// - `before`: land just above this song (in the playlist when `playlist` is set, else in the library).
    /// - `toEnd`: land at the very bottom instead of the top.
    /// Songs keep the order they were dropped in.
    func importFiles(_ urls: [URL], playlist: UUID? = nil, before: UUID? = nil, toEnd: Bool = false) async {
        var failed: [String] = []
        // Where the new songs land. Each song appears the moment it is ready, in dropped order.
        // A file that is already in Ensemble (same name and size) is never added twice: the
        // existing song is used instead (and added to the playlist if the drop was onto one).
        var libraryIndex = 0
        if playlist == nil {
            if let before, let i = songs.firstIndex(where: { $0.id == before }) { libraryIndex = i }
            else if toEnd { libraryIndex = songs.count }
        }
        var playlistIndex = 0
        if let playlist, let p = playlists.firstIndex(where: { $0.id == playlist }) {
            let ids = playlists[p].songIDs
            if let before, let i = ids.firstIndex(of: before) { playlistIndex = i }
            else if toEnd { playlistIndex = ids.count }
        }
        for url in expand(urls) {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard Self.audioExtensions.contains(url.pathExtension.lowercased()) else { continue }
            let key = url.standardizedFileURL.path
            guard !importing.contains(key) else { continue }   // the same file twice at once
            importing.insert(key)
            defer { importing.remove(key) }
            do {
                let songID: UUID
                if let existing = existingSong(for: url) {
                    songID = existing.id
                } else {
                    let song = try await makeSong(from: url)
                    songs.insert(song, at: min(libraryIndex, songs.count))
                    libraryIndex += 1
                    analyze(song.id)
                    songID = song.id
                }
                if let playlist, let p = playlists.firstIndex(where: { $0.id == playlist }),
                   !playlists[p].songIDs.contains(songID) {
                    playlists[p].songIDs.insert(songID, at: min(playlistIndex, playlists[p].songIDs.count))
                    playlistIndex += 1
                }
            } catch {
                failed.append(url.lastPathComponent)
            }
        }
        scheduleSave()
        if !failed.isEmpty { message = "Couldn't import: " + failed.joined(separator: ", ") }
    }

    /// Makes the song play its enhanced version. The untouched original file is kept for Revert.
    func applyEnhanced(_ id: UUID, audioFile: String) -> Bool {
        let newURL = Paths.audio.appendingPathComponent(audioFile)
        guard FileManager.default.fileExists(atPath: newURL.path), let current = song(id) else { return false }
        let previousFile = current.audioFile
        let hadOriginal = current.originalAudioFile != nil
        if hadOriginal { try? FileManager.default.removeItem(at: current.url) }
        update(id) {
            if !hadOriginal { $0.originalAudioFile = previousFile }
            $0.audioFile = audioFile
        }
        return true
    }

    /// Switches the song back to its original audio and deletes the enhanced file.
    func revertToOriginal(_ id: UUID) -> Bool {
        guard let current = song(id), let original = current.originalAudioFile,
              FileManager.default.fileExists(atPath: Paths.audio.appendingPathComponent(original).path) else { return false }
        let enhancedURL = current.url
        update(id) {
            $0.audioFile = original
            $0.originalAudioFile = nil
        }
        try? FileManager.default.removeItem(at: enhancedURL)
        return true
    }

    /// Imports one file from the Bounce folder and returns the new song (at the top of the library).
    func importBounced(_ url: URL) async -> Song? {
        do {
            let song = try await makeSong(from: url)
            songs.insert(song, at: 0)
            analyze(song.id)
            scheduleSave()
            return song
        } catch {
            message = "Couldn't import \(url.lastPathComponent) from the Bounce folder."
            return nil
        }
    }

    /// Handles files dropped onto the app: images become `target`'s cover art, audio is imported.
    func handleDrop(_ urls: [URL], target: UUID?, playlist: UUID? = nil, before: UUID? = nil, toEnd: Bool = false) async {
        let images = urls.filter { Self.imageExtensions.contains($0.pathExtension.lowercased()) }
        let others = urls.filter { !Self.imageExtensions.contains($0.pathExtension.lowercased()) }
        if let image = images.first {
            if let target {
                setCover(from: image, for: target)
            } else {
                message = "Drop a picture onto a song (or select a song first) to set its cover art."
            }
        }
        if !others.isEmpty { await importFiles(others, playlist: playlist, before: before, toEnd: toEnd) }
    }

    private func expand(_ urls: [URL]) -> [URL] {
        var result: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                if let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                               options: [.skipsHiddenFiles]) {
                    for case let file as URL in walker { result.append(file) }
                }
            } else {
                result.append(url)
            }
        }
        return result
    }

    private var importing = Set<String>()

    /// A song already in the library that came from this same file (same file name and size).
    private func existingSong(for url: URL) -> Song? {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
        return songs.first { song in
            guard song.originalName == url.lastPathComponent else { return false }
            let stored = (try? song.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
            return stored == size
        }
    }

    private func makeSong(from source: URL) async throws -> Song {
        let ext = source.pathExtension.lowercased()
        let stored = "\(UUID().uuidString).\(ext)"
        try FileManager.default.copyItem(at: source, to: Paths.audio.appendingPathComponent(stored))
        let asset = AVURLAsset(url: Paths.audio.appendingPathComponent(stored))
        let seconds = (try? await asset.load(.duration).seconds) ?? 0
        // The title starts as the file name without ".wav" or any other file type.
        return Song(originalName: source.lastPathComponent,
                    creativeName: source.deletingPathExtension().lastPathComponent,
                    bpm: nil,
                    duration: seconds.isFinite ? seconds : 0,
                    audioFile: stored)
    }

    /// Detects BPM, then asks for a creative name (unless the user already typed one).
    func analyze(_ id: UUID, rename: Bool = false) {
        guard let song = song(id) else { return }
        analyzing.insert(id)
        let url = song.url
        let original = song.originalName
        Task { [self] in
            let bpm = await Task.detached(priority: .utility) { BPMDetector.detect(url: url) }.value
            update(id) { $0.bpm = bpm ?? $0.bpm }
            let key = await Task.detached(priority: .utility) { KeyDetector.detect(url: url) }.value
            update(id) { $0.key = key ?? $0.key }
            let currentName = self.song(id)?.creativeName ?? ""
            if rename || currentName.isEmpty {
                let plain = (original as NSString).deletingPathExtension
                update(id) { $0.creativeName = plain }
            }
            analyzing.remove(id)
        }
    }

    // MARK: - Editing

    func update(_ id: UUID, _ change: (inout Song) -> Void) {
        guard let index = songs.firstIndex(where: { $0.id == id }) else { return }
        change(&songs[index])
        scheduleSave()
    }

    func delete(_ ids: Set<UUID>) {
        for song in songs where ids.contains(song.id) {
            try? FileManager.default.removeItem(at: song.url)
            if let original = song.originalAudioFile {
                try? FileManager.default.removeItem(at: Paths.audio.appendingPathComponent(original))
            }
            CoverArt.remove(for: song)
        }
        songs.removeAll { ids.contains($0.id) }
        for i in playlists.indices { playlists[i].songIDs.removeAll { ids.contains($0) } }
        scheduleSave()
    }

    func recordUpload(songID: UUID, platform: String) {
        update(songID) { $0.uploads.append(UploadRecord(platform: platform, date: Date())) }
    }

    // MARK: - Cover art

    func setCover(from imageURL: URL, for id: UUID) {
        guard let song = song(id) else { return }
        let scoped = imageURL.startAccessingSecurityScopedResource()
        defer { if scoped { imageURL.stopAccessingSecurityScopedResource() } }
        guard let image = CoverArt.image(from: imageURL) else {
            message = "That image couldn't be read."
            return
        }
        setCover(image, for: song)
    }

    func setCover(_ image: CGImage, for song: Song) {
        do {
            try CoverArt.save(image, for: song)
            update(song.id) { $0.hasArt = true; $0.artRevision += 1 }
        } catch {
            message = error.localizedDescription
        }
    }

    func removeCover(for id: UUID) {
        guard let song = song(id) else { return }
        CoverArt.remove(for: song)
        update(id) { $0.hasArt = false; $0.artRevision += 1 }
    }

    func exportCover(for id: UUID) {
        guard let song = song(id), song.hasArt else { return }
        let panel = NSSavePanel()
        panel.nameFieldStringValue = "\(song.displayName) cover 3000x3000.jpg"
        panel.allowedContentTypes = [.jpeg]
        panel.begin { response in
            guard response == .OK, let destination = panel.url else { return }
            try? FileManager.default.removeItem(at: destination)
            try? FileManager.default.copyItem(at: song.artURL, to: destination)
        }
    }

    // MARK: - Ordering and playlists

    /// Moves a song so it sits just before `target`, in the main library or a playlist.
    /// Moves songs inside the list you are looking at so they land just above `target`
    /// (or at the very bottom when `target` is nil). Only songs already in that list move: this
    /// never adds a song to a playlist and never creates a second copy of anything.
    func move(_ ids: [UUID], before target: UUID?, in playlistID: UUID?) {
        let moving = Set(ids)
        if let target, moving.contains(target) { return }
        if let playlistID, let p = playlists.firstIndex(where: { $0.id == playlistID }) {
            var list = playlists[p].songIDs
            let items = list.filter { moving.contains($0) }
            guard !items.isEmpty else { return }
            list.removeAll { moving.contains($0) }
            let at = target.flatMap { list.firstIndex(of: $0) } ?? list.endIndex
            list.insert(contentsOf: items, at: at)
            playlists[p].songIDs = list
        } else {
            let items = songs.filter { moving.contains($0.id) }
            guard !items.isEmpty else { return }
            songs.removeAll { moving.contains($0.id) }
            let at = target.flatMap { t in songs.firstIndex { $0.id == t } } ?? songs.endIndex
            songs.insert(contentsOf: items, at: at)
        }
        scheduleSave()
    }

    enum Position { case top, bottom, up, down }

    /// Moves a song to the top or bottom, or one step up or down, in the library or a playlist.
    func reposition(_ id: UUID, _ position: Position, in playlistID: UUID?) {
        func destination(from: Int, count: Int) -> Int {
            switch position {
            case .top: return 0
            case .bottom: return count - 1
            case .up: return max(0, from - 1)
            case .down: return min(count - 1, from + 1)
            }
        }
        if let playlistID, let p = playlists.firstIndex(where: { $0.id == playlistID }) {
            var ids = playlists[p].songIDs
            guard let from = ids.firstIndex(of: id) else { return }
            let to = destination(from: from, count: ids.count)
            guard to != from else { return }
            ids.insert(ids.remove(at: from), at: to)
            playlists[p].songIDs = ids
        } else {
            guard let from = songs.firstIndex(where: { $0.id == id }) else { return }
            let to = destination(from: from, count: songs.count)
            guard to != from else { return }
            songs.insert(songs.remove(at: from), at: to)
        }
        scheduleSave()
    }

    @discardableResult
    func createPlaylist(named name: String) -> Playlist {
        let playlist = Playlist(name: name.isEmpty ? "New Playlist" : name)
        playlists.insert(playlist, at: 0)   // newest playlist on top
        scheduleSave()
        return playlist
    }

    func renamePlaylist(_ id: UUID, to name: String) {
        guard let i = playlists.firstIndex(where: { $0.id == id }), !name.isEmpty else { return }
        playlists[i].name = name
        scheduleSave()
    }

    func deletePlaylist(_ id: UUID) {
        playlists.removeAll { $0.id == id }
        scheduleSave()
    }

    func add(_ songID: UUID, toPlaylist id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }),
              !playlists[i].songIDs.contains(songID) else { return }
        playlists[i].songIDs.insert(songID, at: 0)   // newest on top, like the library
        scheduleSave()
    }

    /// Adds several songs to a playlist (newest on top). A song already in it is skipped.
    func add(_ ids: [UUID], toPlaylist id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        var seen = Set(playlists[i].songIDs)
        var fresh: [UUID] = []
        for sid in ids where !seen.contains(sid) && song(sid) != nil {
            seen.insert(sid)
            fresh.append(sid)
        }
        guard !fresh.isEmpty else { return }
        playlists[i].songIDs.insert(contentsOf: fresh, at: 0)
        scheduleSave()
    }

    struct PendingAdd: Identifiable {
        let id = UUID()
        let ids: [UUID]
        let playlistID: UUID
        let playlistName: String
        let names: [String]
    }

    /// Set when songs dragged into a playlist match one already there by name; the sidebar shows
    /// an "Add anyway?" alert for it.
    @Published var pendingAdd: PendingAdd?

    private func nameKey(_ s: Song) -> String {
        s.displayName.trimmingCharacters(in: .whitespaces).lowercased()
    }

    /// Adds songs to a playlist, but first asks if one with the same name is already there.
    func requestAdd(_ ids: [UUID], toPlaylist id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        let inside = songs(in: playlists[i])
        let insideIDs = Set(inside.map(\.id))
        let insideNames = Set(inside.map { nameKey($0) })
        var clear: [UUID] = []
        var conflicts: [Song] = []
        var already: [Song] = []
        for sid in ids {
            guard let s = song(sid) else { continue }
            if insideIDs.contains(sid) { already.append(s) }
            else if insideNames.contains(nameKey(s)) { conflicts.append(s) }
            else { clear.append(sid) }
        }
        add(clear, toPlaylist: id)
        if !conflicts.isEmpty {
            pendingAdd = PendingAdd(ids: conflicts.map(\.id), playlistID: id,
                                    playlistName: playlists[i].name, names: conflicts.map(\.displayName))
        } else if let first = already.first, clear.isEmpty {
            message = "\"\(first.displayName)\" is already in \"\(playlists[i].name)\"."
        }
    }

    func remove(_ songID: UUID, fromPlaylist id: UUID) {
        guard let i = playlists.firstIndex(where: { $0.id == id }) else { return }
        playlists[i].songIDs.removeAll { $0 == songID }
        scheduleSave()
    }

    // MARK: - Persistence

    private struct Snapshot: Codable {
        var songs: [Song]
        var playlists: [Playlist]
        /// 1 = songs are stored newest first. Missing in older saves.
        var orderVersion: Int?
    }

    private func load() {
        guard let data = try? Data(contentsOf: Paths.library),
              let snapshot = try? JSONDecoder().decode(Snapshot.self, from: data) else { return }
        songs = snapshot.songs.filter { FileManager.default.fileExists(atPath: $0.url.path) }
        playlists = snapshot.playlists
        if snapshot.orderVersion == nil {
            // Older libraries were stored oldest first. Show the newest song on top.
            songs.sort { $0.dateAdded > $1.dateAdded }
            scheduleSave()
        }
    }

    /// Saves shortly after the last change so typing in a name field doesn't write on every key.
    private func scheduleSave() {
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 400_000_000)
            guard !Task.isCancelled else { return }
            self?.saveNow()
        }
    }

    func saveNow() {
        let snapshot = Snapshot(songs: songs, playlists: playlists, orderVersion: 1)
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: Paths.library, options: .atomic)
    }
}
