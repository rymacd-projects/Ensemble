import Foundation
import AVFoundation
import AppKit
import MediaPlayer

enum RepeatMode: String {
    case off, all, one
    var next: RepeatMode {
        switch self {
        case .off: return .all
        case .all: return .one
        case .one: return .off
        }
    }
}

/// Plays a queue of songs with shuffle, repeat, seeking and keyboard shortcuts.
@MainActor
final class PlayerService: ObservableObject {
    @Published private(set) var currentID: UUID?
    @Published private(set) var isPlaying = false {
        didSet { if !isPlaying { Self.clearPlayingFlag() } }
    }
    @Published private(set) var currentTime: Double = 0
    @Published private(set) var duration: Double = 0
    @Published var shuffle = false { didSet { if shuffle != oldValue { rebuildOrder() } } }
    @Published var repeatMode: RepeatMode = .off
    @Published var volume: Double = 0.8 { didSet { player.volume = Float(volume) } }
    /// Loudness of each pitch band over time for the current song (drives the wave bars).
    @Published private(set) var spectrum: SpectrumData?

    private var spectrumCache: [UUID: SpectrumData] = [:]

    /// Drops cached spectrum data (used after a song's audio is swapped by Enhance or Revert).
    func forgetSpectrums() { spectrumCache.removeAll() }
    private var spectrumTask: Task<Void, Never>?

    /// The song highlighted in whichever tab you're on, plus the list it was picked from.
    /// Space starts it (when nothing is loaded) and Enter plays it.
    @Published private(set) var selectedSongID: UUID?
    /// Every highlighted song (Shift-click for a range, Command-click to add or remove one).
    @Published private(set) var selectedIDs: Set<UUID> = []
    private var anchorID: UUID?
    private var selectedQueue: [Song] = []

    private var queue: [Song] = []
    private var order: [Int] = []
    private var position = 0

    private let player = AVPlayer()
    private var timeObserver: Any?
    private var endObserver: NSObjectProtocol?
    private var keyMonitor: Any?
    private var mouseMonitor: Any?
    private var activationObservers: [NSObjectProtocol] = []
    /// True once you've clicked into a text field (like Search) since the app came back to the front.
    /// Until then Space always means pause/play, even if a text field still holds focus.
    private var textFieldArmed = false
    private var nowPlayingTitle = "Ensemble"

    init() {
        player.volume = Float(volume)
        let interval = CMTime(seconds: 0.25, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            MainActor.assumeIsolated {
                guard let self else { return }
                if time.seconds.isFinite { self.currentTime = time.seconds }
                if self.isPlaying { self.writePlayingFlag() }
            }
        }
        configureRemoteCommands()
        installKeyMonitor()
        claimMediaKeys()
    }

    // MARK: - Playing flag (so the background updater never interrupts music)

    private static let playingFlag = Paths.base.appendingPathComponent(".playing")
    private var lastFlagWrite = Date.distantPast

    /// While music plays, touch a small file every few seconds. The updater waits while it's fresh.
    private func writePlayingFlag() {
        guard Date().timeIntervalSince(lastFlagWrite) > 5 else { return }
        lastFlagWrite = Date()
        try? Data("playing".utf8).write(to: Self.playingFlag, options: .atomic)
    }

    private static func clearPlayingFlag() {
        try? FileManager.default.removeItem(at: playingFlag)
    }

    // MARK: - Transport

    /// Starts `song`, using `list` (in the order shown on screen) as the queue.
    func play(_ song: Song, in list: [Song]) {
        queue = list
        guard let index = list.firstIndex(where: { $0.id == song.id }) else { return }
        order = Array(queue.indices)
        position = index
        if shuffle { rebuildOrder() }
        load(queue[order[position]])
    }

    func select(_ song: Song, in list: [Song]) {
        selectedSongID = song.id
        selectedIDs = [song.id]
        anchorID = song.id
        selectedQueue = list
    }

    /// Shift-click: highlight everything from the anchor song to this one.
    func extendSelection(to song: Song, in list: [Song]) {
        selectedQueue = list
        guard let anchor = anchorID ?? selectedSongID,
              let a = list.firstIndex(where: { $0.id == anchor }),
              let b = list.firstIndex(where: { $0.id == song.id }) else {
            select(song, in: list)
            return
        }
        anchorID = anchor
        selectedIDs = Set(list[min(a, b)...max(a, b)].map(\.id))
        selectedSongID = song.id
    }

    /// Command-click: add or remove one song from the highlight.
    func toggleSelection(_ song: Song, in list: [Song]) {
        selectedQueue = list
        if selectedIDs.contains(song.id) {
            selectedIDs.remove(song.id)
        } else {
            selectedIDs.insert(song.id)
        }
        anchorID = song.id
        selectedSongID = song.id
    }

    /// Command-A.
    @discardableResult
    func selectAll() -> Bool {
        guard !selectedQueue.isEmpty else { return false }
        selectedIDs = Set(selectedQueue.map(\.id))
        if selectedSongID == nil { selectedSongID = selectedQueue.first?.id }
        anchorID = anchorID ?? selectedQueue.first?.id
        return true
    }

    /// Enter: play the selected song from the start (or restart the current song if nothing is selected).
    func playSelected() {
        guard let id = selectedSongID, let song = selectedQueue.first(where: { $0.id == id }) else {
            restart()
            return
        }
        if id == currentID { restart() } else { play(song, in: selectedQueue) }
    }

    /// Space: pause or resume; if nothing has been played yet, play the selected song.
    func spaceBar() {
        if currentID != nil { togglePlay() } else { playSelected() }
    }

    /// Up/Down arrows move the highlight through the list you're looking at.
    @discardableResult
    func moveSelection(by step: Int, extend: Bool = false) -> Bool {
        guard !selectedQueue.isEmpty else { return false }
        let index = selectedQueue.firstIndex { $0.id == selectedSongID }
        let target = index.map { min(max(0, $0 + step), selectedQueue.count - 1) } ?? 0
        let song = selectedQueue[target]
        if extend {
            // Shift-Up / Shift-Down grows or shrinks the highlight from the anchor.
            extendSelection(to: song, in: selectedQueue)
        } else {
            select(song, in: selectedQueue)
        }
        return true
    }

    func togglePlay() {
        guard currentID != nil else { return }
        if isPlaying { player.pause() } else { player.play() }
        isPlaying.toggle()
        updateNowPlaying()
    }

    /// Enter key: start the current song again from 0:00.
    func restart() {
        guard currentID != nil else { return }
        seek(to: 0)
        player.play()
        isPlaying = true
        updateNowPlaying()
    }

    func next() { advance(automatic: false) }

    func previous() {
        guard !queue.isEmpty else { return }
        if currentTime > 3 || position == 0 {
            seek(to: 0)
        } else {
            position -= 1
            load(queue[order[position]])
        }
    }

    /// Exact playback position right now (smoother than `currentTime`, which updates 4 times a second).
    func liveTime() -> Double {
        let t = player.currentTime().seconds
        return t.isFinite ? t : currentTime
    }

    func seek(to seconds: Double) {
        let upper = duration > 0 ? duration : seconds
        let target = min(max(0, seconds), upper)
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600),
                    toleranceBefore: .zero, toleranceAfter: .zero)
        currentTime = target
        updateNowPlaying()
    }

    /// Call when songs are deleted so the player never points at a missing file.
    func stopIfNeeded(removed ids: Set<UUID>) {
        if let selected = selectedSongID, ids.contains(selected) { selectedSongID = nil }
        selectedIDs.subtract(ids)
        selectedQueue.removeAll { ids.contains($0.id) }
        guard let currentID, ids.contains(currentID) else { return }
        player.pause()
        player.replaceCurrentItem(with: nil)
        self.currentID = nil
        isPlaying = false
        currentTime = 0
        duration = 0
        spectrumTask?.cancel()
        spectrum = nil
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    // MARK: - Queue

    private func advance(automatic: Bool) {
        guard !queue.isEmpty else { return }
        if position + 1 < order.count {
            position += 1
            load(queue[order[position]])
        } else if repeatMode == .all || !automatic {
            if shuffle { order.shuffle() }
            position = 0
            load(queue[order[position]])
        } else {
            player.pause()
            seek(to: 0)
            isPlaying = false
        }
    }

    private func rebuildOrder() {
        guard !queue.isEmpty else { return }
        let currentIndex = order.indices.contains(position) ? order[position] : 0
        order = Array(queue.indices)
        if shuffle {
            order.shuffle()
            if let i = order.firstIndex(of: currentIndex) { order.swapAt(0, i) }
            position = 0
        } else {
            position = currentIndex
        }
    }

    private func loadSpectrum(for song: Song) {
        spectrumTask?.cancel()
        if let cached = spectrumCache[song.id] {
            spectrum = cached
            return
        }
        spectrum = nil
        let url = song.url
        let id = song.id
        spectrumTask = Task { [weak self] in
            let data = await Task.detached(priority: .utility) { SpectrumAnalyzer.analyze(url: url) }.value
            guard let self, !Task.isCancelled, let data, self.currentID == id else { return }
            if self.spectrumCache.count >= 6 { self.spectrumCache.removeAll() }
            self.spectrumCache[id] = data
            self.spectrum = data
        }
    }

    private func load(_ song: Song) {
        currentID = song.id
        duration = song.duration
        currentTime = 0
        loadSpectrum(for: song)

        let item = AVPlayerItem(url: song.url)
        if let endObserver { NotificationCenter.default.removeObserver(endObserver) }
        endObserver = NotificationCenter.default.addObserver(
            forName: .AVPlayerItemDidPlayToEndTime, object: item, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.songEnded() }
        }
        player.replaceCurrentItem(with: item)
        player.play()
        isPlaying = true

        nowPlayingTitle = song.displayName
        updateNowPlaying()
    }

    /// Tells macOS what Ensemble is playing. This is what makes the keyboard's play/pause, next and
    /// previous keys (and the menu bar / Control Center player) control Ensemble instead of Music.
    private func updateNowPlaying() {
        let center = MPNowPlayingInfoCenter.default()
        center.nowPlayingInfo = [
            MPMediaItemPropertyTitle: nowPlayingTitle,
            MPMediaItemPropertyArtist: "Ensemble",
            MPMediaItemPropertyPlaybackDuration: duration,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: liveTime(),
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0
        ]
        center.playbackState = isPlaying ? .playing : .paused
    }

    /// Becomes the "now playing" app as soon as Ensemble opens, so the media keys come here even
    /// before a song has been started (otherwise macOS hands them to the Music app).
    private func claimMediaKeys() {
        updateNowPlaying()
    }

    private func songEnded() {
        if repeatMode == .one {
            seek(to: 0)
            player.play()
        } else {
            advance(automatic: true)
        }
    }

    // MARK: - Keyboard

    /// Space = pause/play (or play the selected song), Return = play the selected song,
    /// Left/Right = jump 5 seconds, Up/Down = move the selection, Cmd+Left/Right = previous/next,
    /// Cmd+Up/Down = volume. Ignored while you're typing in a text field.
    private func installKeyMonitor() {
        // A click inside a text field (Search, a title being edited) lets Space type again.
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { [weak self] event in
            var inField = false
            if let hit = event.window?.contentView?.superview?.hitTest(event.locationInWindow) {
                var view: NSView? = hit
                while let current = view {
                    if current is NSTextField || current is NSText { inField = true; break }
                    view = current.superview
                }
            }
            MainActor.assumeIsolated { self?.textFieldArmed = inField }
            return event
        }
        let center = NotificationCenter.default
        let reset: (Notification) -> Void = { [weak self] _ in
            MainActor.assumeIsolated { self?.textFieldArmed = false }
        }
        activationObservers = [
            center.addObserver(forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main, using: reset),
            center.addObserver(forName: NSWindow.didDeminiaturizeNotification, object: nil, queue: .main, using: reset)
        ]
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            MainActor.assumeIsolated {
                guard let self else { return event }
                // Only act in Ensemble's main window: never in sheets (like the website
                // upload browser), alerts, or file panels, where Space/Return mean something else.
                guard let window = NSApp.keyWindow,
                      !(window is NSPanel), !window.isSheet, window.attachedSheet == nil else { return event }
                let blocked = event.modifierFlags.intersection([.command, .option, .control])
                if window.firstResponder is NSText {
                    // After the app comes back (for example from the Dock) a text field such as
                    // Search can still hold focus. Space then pauses/plays instead of typing.
                    if event.keyCode == 49, blocked.isEmpty, !self.textFieldArmed {
                        window.makeFirstResponder(nil)
                        self.spaceBar()
                        return nil
                    }
                    return event
                }
                if blocked == .command {
                    switch event.keyCode {
                    case 124: self.next(); return nil
                    case 123: self.previous(); return nil
                    case 126: self.volume = min(1, self.volume + 0.1); return nil
                    case 125: self.volume = max(0, self.volume - 0.1); return nil
                    // Familiar Mac editing keys for the song list.
                    case 0: return self.selectAll() ? nil : event                       // Cmd-A
                    case 8:                                                              // Cmd-C
                        guard !self.selectedIDs.isEmpty else { return event }
                        NotificationCenter.default.post(name: .ensembleCopy, object: nil)
                        return nil
                    case 9:                                                              // Cmd-V
                        NotificationCenter.default.post(name: .ensemblePaste, object: nil)
                        return nil
                    case 51:                                                             // Cmd-Delete
                        guard !self.selectedIDs.isEmpty else { return event }
                        NotificationCenter.default.post(name: .ensembleDelete, object: true)
                        return nil
                    default: return event
                    }
                }
                if blocked == [.command, .option] {
                    // Same as Music: Option-Command-Right / Left skip ahead / back.
                    switch event.keyCode {
                    case 124: self.seek(to: self.currentTime + 10); return nil
                    case 123: self.seek(to: self.currentTime - 10); return nil
                    default: return event
                    }
                }
                if !blocked.isEmpty { return event }
                switch event.keyCode {
                case 49: self.spaceBar(); return nil
                case 36, 76: self.playSelected(); return nil
                case 123: self.seek(to: self.currentTime - 5); return nil
                case 124: self.seek(to: self.currentTime + 5); return nil
                case 126: return self.moveSelection(by: -1, extend: event.modifierFlags.contains(.shift)) ? nil : event
                case 125: return self.moveSelection(by: 1, extend: event.modifierFlags.contains(.shift)) ? nil : event
                case 51, 117:                                                            // Delete
                    guard !self.selectedIDs.isEmpty else { return event }
                    NotificationCenter.default.post(name: .ensembleDelete, object: false)
                    return nil
                default: return event
                }
            }
        }
    }

    private func configureRemoteCommands() {
        let center = MPRemoteCommandCenter.shared()
        for command in [center.playCommand, center.pauseCommand, center.togglePlayPauseCommand,
                        center.nextTrackCommand, center.previousTrackCommand,
                        center.changePlaybackPositionCommand] {
            command.isEnabled = true
        }
        center.changePlaybackPositionCommand.addTarget { [weak self] event in
            guard let event = event as? MPChangePlaybackPositionCommandEvent else { return .commandFailed }
            let position = event.positionTime
            MainActor.assumeIsolated { self?.seek(to: position) }
            return .success
        }
        center.playCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { if let self, !self.isPlaying { self.spaceBar() } }
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.isPlaying { self.togglePlay() } }
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.spaceBar() }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.next() }
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            MainActor.assumeIsolated { self?.previous() }
            return .success
        }
    }
}

extension Notification.Name {
    static let ensembleCopy = Notification.Name("ensembleCopy")
    static let ensemblePaste = Notification.Name("ensemblePaste")
    /// `object` is true for "delete from Ensemble" (Command-Delete), false for the plain Delete key.
    static let ensembleDelete = Notification.Name("ensembleDelete")
}
