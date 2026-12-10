import Foundation

/// Where Ensemble keeps its files (inside the app's sandbox container).
enum Paths {
    static let base: URL = {
        let dir = FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Ensemble", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }()
    static let audio = folder("Audio")
    static let art = folder("Art")
    static let artwork = folder("Artwork")
    static let canvas = folder("Canvas")
    static let library = base.appendingPathComponent("library.json")

    private static func folder(_ name: String) -> URL {
        let dir = base.appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }
}

struct UploadRecord: Codable, Hashable {
    var platform: String
    var date: Date
}

struct Song: Identifiable, Codable, Hashable {
    var id = UUID()
    /// Name of the file as it was when imported.
    var originalName: String
    /// Creative title (AI-generated, editable).
    var creativeName: String
    /// Stored as a number with decimals. Older libraries saved whole numbers, which still load.
    var bpm: Double?
    /// Musical key heard in the song, like "A Minor". Optional so older libraries still load.
    var key: String?
    var duration: Double
    var dateAdded = Date()
    /// File name of Ensemble's private copy of the audio.
    var audioFile: String
    /// Set while the song plays an enhanced version: the file name of the untouched original,
    /// kept so "Revert to Original" can switch back. Optional so older libraries still load.
    var originalAudioFile: String?
    var hasArt = false
    /// Bumped each time the cover changes so cached thumbnails refresh.
    var artRevision = 0
    var uploads: [UploadRecord] = []
    /// Free-form text from the editable Notes column. Optional so libraries saved
    /// before this column existed still load.
    var userNotes: String?
    /// Text typed into columns you added yourself, keyed by column id. Optional so older
    /// libraries still load.
    var customValues: [String: String]?

    var url: URL { Paths.audio.appendingPathComponent(audioFile) }
    var artURL: URL { Paths.art.appendingPathComponent("\(id.uuidString).jpg") }
    var thumbURL: URL { Paths.art.appendingPathComponent("\(id.uuidString)_thumb.jpg") }

    /// Shown in the "Uploaded to" column once the song has been posted somewhere.
    var uploadNames: String {
        guard !uploads.isEmpty else { return "" }
        var seen = Set<String>()
        return uploads.map(\.platform).filter { seen.insert($0).inserted }.joined(separator: ", ")
    }

    /// Longer wording used on the Upload tab.
    var uploadSummary: String {
        uploads.isEmpty ? "" : "Uploaded to " + uploadNames
    }

    /// BPM with two decimal places, or empty when unknown.
    var bpmText: String { bpm.map { String(format: "%.2f", $0) } ?? "" }

    var displayName: String { creativeName.isEmpty ? originalName : creativeName }

    /// The text a column shows for this song (used for sorting, searching and fitting widths).
    func columnText(_ columnID: String) -> String {
        switch columnID {
        case "creative": return displayName
        case "original": return originalName
        case "bpm": return bpmText
        case "key": return key ?? ""
        case "time": return formatTime(duration)
        case "date": return dateAdded.formatted(date: .abbreviated, time: .omitted)
        case "uploaded": return uploadNames
        case "notes": return userNotes ?? ""
        default: return customValues?[columnID] ?? ""
        }
    }
}

struct Playlist: Identifiable, Codable, Hashable {
    var id = UUID()
    var name: String
    var songIDs: [UUID] = []
}

func formatTime(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds >= 0 else { return "0:00" }
    let total = Int(seconds.rounded())
    return String(format: "%d:%02d", total / 60, total % 60)
}
