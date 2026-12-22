import Foundation
import AppKit
import AVFoundation
import UniformTypeIdentifiers

/// Spotify Canvas: a short vertical (9:16) loop that plays behind a song.
/// Spotify asks for 1080 x 1920, 3 to 8 seconds, no sound.
struct CanvasItem: Codable, Identifiable, Hashable {
    var id: UUID
    var name: String
    var isVideo: Bool
    var created: Date
    var songID: UUID?

    var fileURL: URL { Paths.canvas.appendingPathComponent("\(id.uuidString).\(isVideo ? "mp4" : "jpg")") }
    var thumbURL: URL { Paths.canvas.appendingPathComponent("\(id.uuidString)_thumb.jpg") }
}

/// A photo or video that's being edited. The file is a working copy inside Ensemble's folder.
struct CanvasSource {
    var url: URL
    var isVideo: Bool
    var pixelSize: CGSize       // as displayed (after any rotation)
    var duration: Double        // seconds, 0 for photos
    var image: NSImage?         // photos only
    var originalName: String
}

enum CanvasError: LocalizedError {
    case unreadable, noVideo, failed(String)
    var errorDescription: String? {
        switch self {
        case .unreadable: return "That file couldn't be read."
        case .noVideo: return "That video has no picture track."
        case .failed(let reason): return reason
        }
    }
}

enum CanvasExporter {
    static let outW = 1080
    static let outH = 1920

    /// Crops the photo to `crop` (in pixels of the photo) and saves it as a 1080 x 1920 JPEG plus a thumbnail.
    static func exportPhoto(source: URL, crop: CGRect, to out: URL, thumb: URL) throws {
        guard let image = CoverArt.image(from: source) else { throw CanvasError.unreadable }
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = crop.intersection(bounds).integral
        guard !rect.isEmpty, let cropped = image.cropping(to: rect) else { throw CanvasError.unreadable }

        func render(_ w: Int, _ h: Int) -> CGImage? {
            guard let context = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0,
                                          space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                          bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
            context.interpolationQuality = .high
            context.draw(cropped, in: CGRect(x: 0, y: 0, width: w, height: h))
            return context.makeImage()
        }
        guard let full = render(outW, outH) else { throw CanvasError.unreadable }
        try writeJPEG(full, to: out, quality: 0.95)
        if let small = render(360, 640) { try writeJPEG(small, to: thumb, quality: 0.85) }
    }

    /// Crops the photo to `crop` (in pixels of the photo) and scales it to exactly `width` x `height`.
    static func makeBase(_ image: CGImage, crop: CGRect, width: Int, height: Int) -> CGImage? {
        let bounds = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        let rect = crop.intersection(bounds).integral
        guard !rect.isEmpty, let cropped = image.cropping(to: rect),
              let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                      bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        context.interpolationQuality = .high
        context.draw(cropped, in: CGRect(x: 0, y: 0, width: width, height: height))
        return context.makeImage()
    }

    /// Turns a photo into a seamless looping 1080 x 1920 MP4 (H.264, 30 fps, no sound, about 5 Mbps,
    /// well under Spotify's 8 MB limit) using one of the ten styles.
    static func exportAnimation(source: URL, crop: CGRect, style: CanvasStyle, seconds: Double,
                                intensity: Double, to out: URL,
                                progress: (@Sendable (Double) -> Void)? = nil) async throws {
        guard let image = CoverArt.image(from: source),
              let base = makeBase(image, crop: crop, width: outW, height: outH) else { throw CanvasError.unreadable }
        let blurred = CanvasPainter.blurred(base, radius: 28)
        try? FileManager.default.removeItem(at: out)

        let writer = try AVAssetWriter(outputURL: out, fileType: .mp4)
        let settings: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: outW,
            AVVideoHeightKey: outH,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: 5_000_000,
                AVVideoProfileLevelKey: AVVideoProfileLevelH264HighAutoLevel,
                AVVideoMaxKeyFrameIntervalKey: 30
            ] as [String: Any]
        ]
        let input = AVAssetWriterInput(mediaType: .video, outputSettings: settings)
        input.expectsMediaDataInRealTime = false
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: input,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: outW,
                kCVPixelBufferHeightKey as String: outH
            ])
        guard writer.canAdd(input) else { throw CanvasError.failed("Couldn't start the export.") }
        writer.add(input)
        guard writer.startWriting() else {
            throw CanvasError.failed(writer.error?.localizedDescription ?? "Couldn't start the export.")
        }
        writer.startSession(atSourceTime: .zero)

        let fps = 30
        let total = max(1, Int((seconds * Double(fps)).rounded()))
        let size = CGSize(width: outW, height: outH)
        for i in 0..<total {
            while !input.isReadyForMoreMediaData {
                try await Task.sleep(nanoseconds: 4_000_000)
            }
            guard let pool = adaptor.pixelBufferPool else { throw CanvasError.failed("The export ran out of memory.") }
            var buffer: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, pool, &buffer)
            guard let pixels = buffer else { throw CanvasError.failed("The export ran out of memory.") }
            autoreleasepool {
                CVPixelBufferLockBaseAddress(pixels, [])
                if let context = CGContext(data: CVPixelBufferGetBaseAddress(pixels), width: outW, height: outH,
                                           bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(pixels),
                                           space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                           bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue
                                               | CGBitmapInfo.byteOrder32Little.rawValue) {
                    // t never reaches 1, so the last frame leads straight back into the first.
                    let frame = CanvasFrame(size: size, t: Double(i) / Double(total), seconds: seconds,
                                            intensity: intensity, base: base, blurred: blurred)
                    style.draw(context, frame)
                }
                CVPixelBufferUnlockBaseAddress(pixels, [])
            }
            adaptor.append(pixels, withPresentationTime: CMTime(value: Int64(i), timescale: Int32(fps)))
            progress?(Double(i + 1) / Double(total))
        }
        input.markAsFinished()
        await writer.finishWriting()
        guard writer.status == .completed else {
            throw CanvasError.failed(writer.error?.localizedDescription ?? "The export failed.")
        }
    }

    /// Trims to `length` seconds from `start`, crops to `crop` (in pixels of the displayed video),
    /// scales to 1080 x 1920, removes the sound and saves an MP4.
    static func exportVideo(source: URL, crop: CGRect, start: Double, length: Double, to out: URL) async throws {
        let asset = AVURLAsset(url: source)
        guard let track = try await asset.loadTracks(withMediaType: .video).first else { throw CanvasError.noVideo }
        let preferred = try await track.load(.preferredTransform)
        let duration = try await asset.load(.duration).seconds
        let clipLength = min(length, max(0.5, duration - start))

        let composition = AVMutableComposition()
        guard let compTrack = composition.addMutableTrack(withMediaType: .video,
                                                          preferredTrackID: kCMPersistentTrackID_Invalid)
        else { throw CanvasError.failed("Couldn't prepare the video.") }
        let range = CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600),
                                duration: CMTime(seconds: clipLength, preferredTimescale: 600))
        try compTrack.insertTimeRange(range, of: track, at: .zero)

        let transform = preferred
            .concatenating(CGAffineTransform(translationX: -crop.minX, y: -crop.minY))
            .concatenating(CGAffineTransform(scaleX: CGFloat(outW) / crop.width, y: CGFloat(outH) / crop.height))

        let layer = AVMutableVideoCompositionLayerInstruction(assetTrack: compTrack)
        layer.setTransform(transform, at: .zero)
        let instruction = AVMutableVideoCompositionInstruction()
        instruction.timeRange = CMTimeRange(start: .zero, duration: range.duration)
        instruction.layerInstructions = [layer]
        let videoComposition = AVMutableVideoComposition()
        videoComposition.renderSize = CGSize(width: outW, height: outH)
        videoComposition.frameDuration = CMTime(value: 1, timescale: 30)
        videoComposition.instructions = [instruction]

        try? FileManager.default.removeItem(at: out)
        guard let session = AVAssetExportSession(asset: composition, presetName: AVAssetExportPresetHighestQuality)
        else { throw CanvasError.failed("Couldn't start the export.") }
        session.videoComposition = videoComposition
        session.outputURL = out
        session.outputFileType = .mp4
        session.shouldOptimizeForNetworkUse = true
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            session.exportAsynchronously { continuation.resume() }
        }
        guard session.status == .completed else {
            throw CanvasError.failed(session.error?.localizedDescription ?? "The video export failed.")
        }
    }

    static func videoThumbnail(of url: URL, to thumb: URL) async {
        let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        generator.appliesPreferredTrackTransform = true
        generator.maximumSize = CGSize(width: 360, height: 640)
        if let result = try? await generator.image(at: .zero) {
            try? writeJPEG(result.image, to: thumb, quality: 0.85)
        }
    }

    private static func writeJPEG(_ image: CGImage, to url: URL, quality: Double) throws {
        guard let destination = CGImageDestinationCreateWithURL(url as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw CanvasError.unreadable }
        CGImageDestinationAddImage(destination, image,
                                   [kCGImageDestinationLossyCompressionQuality: quality] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw CanvasError.unreadable }
    }
}

@MainActor
final class CanvasStore: ObservableObject {
    @Published private(set) var items: [CanvasItem] = []
    @Published var message: String?
    /// 0...1 while an animated Canvas is being rendered.
    @Published var exportProgress: Double?

    private let fileURL = Paths.base.appendingPathComponent("canvas.json")

    init() {
        if let data = try? Data(contentsOf: fileURL),
           let saved = try? JSONDecoder().decode([CanvasItem].self, from: data) {
            items = saved
        }
        // Clear leftover working copies from a previous run.
        if let leftovers = try? FileManager.default.contentsOfDirectory(at: Paths.canvas, includingPropertiesForKeys: nil) {
            for url in leftovers where url.lastPathComponent.hasPrefix("work-") {
                try? FileManager.default.removeItem(at: url)
            }
        }
    }

    private func save() {
        if let data = try? JSONEncoder().encode(items) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    func item(_ id: UUID?) -> CanvasItem? {
        guard let id else { return nil }
        return items.first { $0.id == id }
    }

    func canvas(for songID: UUID) -> CanvasItem? {
        items.first { $0.songID == songID }
    }

    // MARK: - Loading a photo or video to edit

    /// Copies the file into Ensemble's folder and reads its size (and length, for video).
    func loadSource(from url: URL) async -> CanvasSource? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let type = UTType(filenameExtension: url.pathExtension.lowercased())
        let isVideo = type.map { $0.conforms(to: .movie) || $0.conforms(to: .video) } ?? false
        let isPhoto = type.map { $0.conforms(to: .image) } ?? false
        guard isVideo || isPhoto else {
            message = "Choose a photo or a video."
            return nil
        }
        let work = Paths.canvas.appendingPathComponent("work-\(UUID().uuidString).\(url.pathExtension.lowercased())")
        do {
            try FileManager.default.copyItem(at: url, to: work)
        } catch {
            message = "Couldn't open that file."
            return nil
        }
        let name = url.deletingPathExtension().lastPathComponent
        if isPhoto {
            guard let cg = CoverArt.image(from: work) else {
                message = "That picture couldn't be read."
                return nil
            }
            let size = CGSize(width: cg.width, height: cg.height)
            return CanvasSource(url: work, isVideo: false, pixelSize: size, duration: 0,
                                image: NSImage(cgImage: cg, size: size), originalName: name)
        }
        do {
            let asset = AVURLAsset(url: work)
            guard let track = try await asset.loadTracks(withMediaType: .video).first else {
                message = "That video has no picture."
                return nil
            }
            let natural = try await track.load(.naturalSize)
            let preferred = try await track.load(.preferredTransform)
            let shown = CGRect(origin: .zero, size: natural).applying(preferred)
            let duration = try await asset.load(.duration).seconds
            return CanvasSource(url: work, isVideo: true,
                                pixelSize: CGSize(width: abs(shown.width), height: abs(shown.height)),
                                duration: duration, image: nil, originalName: name)
        } catch {
            message = "That video couldn't be read."
            return nil
        }
    }

    func discard(_ source: CanvasSource) {
        try? FileManager.default.removeItem(at: source.url)
    }

    // MARK: - Creating

    func create(name: String, source: CanvasSource, crop: CGRect, start: Double, length: Double,
                songID: UUID?, style: CanvasStyle? = nil, intensity: Double = 1) async -> Bool {
        // A photo becomes an animated video, so every finished Canvas is an MP4.
        var item = CanvasItem(id: UUID(),
                              name: name.isEmpty ? source.originalName : name,
                              isVideo: true, created: Date(), songID: nil)
        let out = item.fileURL
        let thumb = item.thumbURL
        let src = source.url
        do {
            if source.isVideo {
                try await CanvasExporter.exportVideo(source: src, crop: crop, start: start, length: length, to: out)
                await CanvasExporter.videoThumbnail(of: out, to: thumb)
            } else {
                exportProgress = 0
                try await CanvasExporter.exportAnimation(
                    source: src, crop: crop, style: style ?? .slowZoom, seconds: min(8, max(3, length)),
                    intensity: intensity, to: out,
                    progress: { value in Task { @MainActor in self.exportProgress = value } })
                await CanvasExporter.videoThumbnail(of: out, to: thumb)
                exportProgress = nil
            }
        } catch {
            exportProgress = nil
            message = error.localizedDescription
            return false
        }
        if let songID {
            for i in items.indices where items[i].songID == songID { items[i].songID = nil }
            item.songID = songID
        }
        items.insert(item, at: 0)
        save()
        return true
    }

    func assign(_ id: UUID, to songID: UUID?) {
        if let songID {
            for i in items.indices where items[i].songID == songID { items[i].songID = nil }
        }
        if let i = items.firstIndex(where: { $0.id == id }) { items[i].songID = songID }
        save()
    }

    func rename(_ id: UUID, to name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let i = items.firstIndex(where: { $0.id == id }) else { return }
        items[i].name = trimmed
        save()
    }

    func delete(_ id: UUID) {
        guard let item = item(id) else { return }
        try? FileManager.default.removeItem(at: item.fileURL)
        try? FileManager.default.removeItem(at: item.thumbURL)
        items.removeAll { $0.id == id }
        save()
    }

    /// Saves a copy of the finished file wherever you choose, ready to upload to Spotify.
    func saveAs(_ id: UUID) {
        guard let item = item(id) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [item.isVideo ? .mpeg4Movie : .jpeg]
        panel.nameFieldStringValue = "\(item.name) Canvas.\(item.isVideo ? "mp4" : "jpg")"
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            try? FileManager.default.removeItem(at: url)
            try? FileManager.default.copyItem(at: item.fileURL, to: url)
        }
    }
}
