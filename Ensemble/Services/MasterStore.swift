import Foundation
import SwiftUI

/// How a song compares with the rest of the songs in your Ensemble library.
struct LibraryComparison {
    let count: Int
    let averageLUFS: Double
    let averageBands: [Double]
}

/// A song dropped in from outside Ensemble (not added to the library).
struct ExternalSong {
    var name: String
    var report: MasterReport?
    var failed: Bool
}

@MainActor
final class MasterStore: ObservableObject {
    @Published private(set) var reports: [UUID: MasterReport] = [:]
    @Published private(set) var busy: Set<UUID> = []
    @Published private(set) var failed: Set<UUID> = []
    @Published var selectedID: UUID?
    @Published var external: ExternalSong?
    @Published private(set) var learnDone = 0
    @Published private(set) var learnTotal = 0
    /// Songs being enhanced right now, and what each enhanced copy changed (keyed by the new song).
    @Published private(set) var enhancing: Set<UUID> = []
    @Published private(set) var enhanceResults: [UUID: EnhanceSummary] = [:]
    @Published var enhanceError: String?

    private let cacheURL = Paths.base.appendingPathComponent("master-cache.json")
    private let cacheVersion = 2
    private var learning = false

    private struct Cache: Codable {
        var version: Int
        var reports: [String: MasterReport]
    }

    init() {
        if let data = try? Data(contentsOf: cacheURL),
           let cache = try? JSONDecoder().decode(Cache.self, from: data),
           cache.version == cacheVersion {
            var loaded: [UUID: MasterReport] = [:]
            for (key, value) in cache.reports {
                if let id = UUID(uuidString: key) { loaded[id] = value }
            }
            reports = loaded
        }
    }

    private func save() {
        var raw: [String: MasterReport] = [:]
        for (id, report) in reports { raw[id.uuidString] = report }
        if let data = try? JSONEncoder().encode(Cache(version: cacheVersion, reports: raw)) {
            try? data.write(to: cacheURL, options: .atomic)
        }
    }

    // MARK: - Analysing

    func select(_ song: Song) {
        external = nil
        selectedID = song.id
        analyze(song)
    }

    /// Masters a copy of the song (EQ, loudness, limiter) and adds it to the library as "(Enhanced)".
    /// The original and whatever is playing are left alone.
    func enhance(_ song: Song, library: LibraryStore) {
        guard !enhancing.contains(song.id), let report = reports[song.id] else { return }
        enhancing.insert(song.id)
        let id = song.id
        let url = song.url
        let outName = "\(UUID().uuidString).wav"
        let outURL = Paths.audio.appendingPathComponent(outName)
        Task { [self] in
            let result = await Task.detached(priority: .userInitiated) { () -> Result<EnhanceSummary, Error> in
                do {
                    let summary = try MasterEnhancer.enhance(sourceURL: url, report: report, outputURL: outURL)
                    return .success(summary)
                } catch {
                    return .failure(error)
                }
            }.value
            enhancing.remove(id)
            switch result {
            case .success(let summary):
                if let copy = library.addEnhancedCopy(of: song, audioFile: outName) {
                    enhanceResults[copy.id] = summary
                    select(copy)
                } else {
                    enhanceError = "The enhanced file couldn't be added to your library."
                }
            case .failure:
                try? FileManager.default.removeItem(at: outURL)
                enhanceError = "Couldn't enhance this song. Ensemble couldn't read or write the audio."
            }
        }
    }

    func analyze(_ song: Song, force: Bool = false) {
        if force { reports[song.id] = nil }
        guard reports[song.id] == nil, !busy.contains(song.id) else { return }
        busy.insert(song.id)
        failed.remove(song.id)
        let id = song.id
        let url = song.url
        Task { [self] in
            let report = await Task.detached(priority: .userInitiated) { MasterAnalyzer.measure(url: url) }.value
            busy.remove(id)
            if let report {
                reports[id] = report
                save()
            } else {
                failed.insert(id)
            }
        }
    }

    func analyzeExternal(_ url: URL) {
        selectedID = nil
        external = ExternalSong(name: url.deletingPathExtension().lastPathComponent, report: nil, failed: false)
        Task { [self] in
            let report = await Task.detached(priority: .userInitiated) { MasterAnalyzer.measure(url: url) }.value
            external = ExternalSong(name: url.deletingPathExtension().lastPathComponent,
                                    report: report, failed: report == nil)
        }
    }

    /// Quietly measures every song in the library, one after another, so a song can be compared
    /// with the rest of your Ensemble library.
    func learnLibrary(_ songs: [Song]) {
        let todo = songs.filter { reports[$0.id] == nil && !failed.contains($0.id) && !busy.contains($0.id) }
        guard !learning, !todo.isEmpty else { return }
        learning = true
        learnDone = 0
        learnTotal = todo.count
        Task { [self] in
            for song in todo {
                busy.insert(song.id)
                let url = song.url
                let report = await Task.detached(priority: .utility) { MasterAnalyzer.measure(url: url) }.value
                busy.remove(song.id)
                if let report { reports[song.id] = report } else { failed.insert(song.id) }
                learnDone += 1
            }
            save()
            learning = false
            learnTotal = 0
        }
    }

    func forget(_ ids: Set<UUID>) {
        for id in ids { reports[id] = nil }
        save()
    }

    // MARK: - Comparing with your own library

    func comparison(excluding id: UUID?) -> LibraryComparison? {
        let others = reports.filter { $0.key != id }.map(\.value)
        guard others.count >= 2 else { return nil }
        var bands = [Double](repeating: 0, count: 10)
        for report in others {
            for i in 0..<min(10, report.bandDB.count) { bands[i] += report.bandDB[i] }
        }
        bands = bands.map { $0 / Double(others.count) }
        let average = others.map(\.lufs).reduce(0, +) / Double(others.count)
        return LibraryComparison(count: others.count, averageLUFS: average, averageBands: bands)
    }

    func louderThanShare(_ report: MasterReport, excluding id: UUID?) -> Double? {
        let others = reports.filter { $0.key != id }.map(\.value)
        guard others.count >= 2 else { return nil }
        return Double(others.filter { $0.lufs < report.lufs }.count) / Double(others.count)
    }
}
