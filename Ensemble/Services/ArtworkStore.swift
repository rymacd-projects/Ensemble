import Foundation
import AppKit
import UniformTypeIdentifiers

struct ArtworkItem: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var added: Date
    var songID: UUID?

    var fullURL: URL { Paths.artwork.appendingPathComponent("\(id.uuidString).jpg") }
    var thumbURL: URL { Paths.artwork.appendingPathComponent("\(id.uuidString)_thumb.jpg") }
}

/// The Cover Art tab's gallery. Every picture added here is converted to a 3000x3000 JPEG.
@MainActor
final class ArtworkStore: ObservableObject {
    @Published private(set) var items: [ArtworkItem] = []
    @Published var message: String?

    private let fileURL = Paths.base.appendingPathComponent("artwork.json")

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([ArtworkItem].self, from: data) {
            items = saved
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func item(_ id: UUID?) -> ArtworkItem? {
        guard let id else { return nil }
        return items.first { $0.id == id }
    }

    /// Photos only. Any picture type the Mac can read is fine; videos are turned away.
    nonisolated static func isPhoto(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension.lowercased()) else { return false }
        if type.conforms(to: .movie) || type.conforms(to: .video) || type.conforms(to: .audiovisualContent) {
            return false
        }
        return type.conforms(to: .image)
    }

    /// Converts each picture to 3000x3000 and adds it to the top of the gallery.
    func add(_ urls: [URL]) async {
        var files: [URL] = []
        for url in urls {
            var isDirectory: ObjCBool = false
            if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
               let walker = FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil,
                                                           options: [.skipsHiddenFiles]) {
                for case let file as URL in walker { files.append(file) }
            } else {
                files.append(url)
            }
        }
        var videos = 0
        var unreadable: [String] = []
        for url in files {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            guard Self.isPhoto(url) else {
                if let type = UTType(filenameExtension: url.pathExtension.lowercased()),
                   type.conforms(to: .movie) || type.conforms(to: .video) {
                    videos += 1
                } else {
                    unreadable.append(url.lastPathComponent)
                }
                continue
            }
            let id = UUID()
            let item = ArtworkItem(id: id, name: url.deletingPathExtension().lastPathComponent,
                                   added: Date(), songID: nil)
            let full = item.fullURL, thumb = item.thumbURL
            let ok = await Task.detached(priority: .userInitiated) { () -> Bool in
                (try? CoverArt.makeArtwork(from: url, full: full, thumb: thumb)) != nil
            }.value
            if ok {
                items.insert(item, at: 0)
            } else {
                unreadable.append(url.lastPathComponent)
            }
        }
        save()
        var notes: [String] = []
        if videos > 0 { notes.append("\(videos) video\(videos == 1 ? " was" : "s were") skipped. Cover Art takes photos only (use the Canvas tab for video).") }
        if !unreadable.isEmpty { notes.append("Couldn't read: " + unreadable.joined(separator: ", ")) }
        if !notes.isEmpty { message = notes.joined(separator: "\n") }
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].name = trimmed
        save()
    }

    /// Makes this picture the song's cover. A song has one cover, so any other picture assigned
    /// to the same song is un-assigned.
    func assign(_ id: UUID, to song: Song, library: LibraryStore) {
        guard let item = item(id) else { return }
        for i in items.indices where items[i].songID == song.id { items[i].songID = nil }
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].songID = song.id }
        library.setCover(from: item.fullURL, for: song.id)
        save()
    }

    func unassign(_ id: UUID) {
        guard let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].songID = nil
        save()
    }

    func delete(_ id: UUID) {
        guard let item = item(id) else { return }
        try? FileManager.default.removeItem(at: item.fullURL)
        try? FileManager.default.removeItem(at: item.thumbURL)
        items.removeAll { $0.id == id }
        save()
    }

    /// Saves a copy of the 3000x3000 JPEG wherever you choose.
    func export(_ id: UUID) {
        guard let item = item(id) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]
        panel.nameFieldStringValue = "\(item.name) 3000x3000.jpg"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.copyItem(at: item.fullURL, to: url)
        }
    }
}
