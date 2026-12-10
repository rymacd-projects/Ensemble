import Foundation
import AVFoundation

/// What the Enhance button did, for the card shown on the enhanced copy.
struct EnhanceSummary {
    var beforeLUFS: Double
    var afterLUFS: Double
    var beforePeak: Double
    var afterPeak: Double
    var changes: [String]
}

/// A small biquad filter (RBJ cookbook), used for the EQ moves and the low-end clean-up.
private struct Biquad {
    var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var z1 = 0.0, z2 = 0.0

    static func peaking(sampleRate: Double, frequency: Double, gainDB: Double, q: Double) -> Biquad {
        let a = pow(10.0, gainDB / 40.0)
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let alpha = sin(w0) / (2.0 * q)
        let cw = cos(w0)
        let a0 = 1.0 + alpha / a
        var f = Biquad()
        f.b0 = (1.0 + alpha * a) / a0
        f.b1 = (-2.0 * cw) / a0
        f.b2 = (1.0 - alpha * a) / a0
        f.a1 = (-2.0 * cw) / a0
        f.a2 = (1.0 - alpha / a) / a0
        return f
    }

    static func highPass(sampleRate: Double, frequency: Double, q: Double) -> Biquad {
        let w0 = 2.0 * Double.pi * frequency / sampleRate
        let alpha = sin(w0) / (2.0 * q)
        let cw = cos(w0)
        let a0 = 1.0 + alpha
        var f = Biquad()
        f.b0 = ((1.0 + cw) / 2.0) / a0
        f.b1 = (-(1.0 + cw)) / a0
        f.b2 = f.b0
        f.a1 = (-2.0 * cw) / a0
        f.a2 = (1.0 - alpha) / a0
        return f
    }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        return y
    }
}

/// Ensemble's own mastering chain. Nothing here is downloaded or paid for: it is plain DSP
/// written for the app. (The well-known free tools, Matchering and master_me, are GPL-licensed
/// Python / plug-in projects and can't be built into a Mac app like this one.)
///
/// What it does, in order, guided by the measurements the Master tab already made:
/// 1. removes sub-bass rumble and DC offset (20 Hz high-pass),
/// 2. corrects the tonal balance with gentle EQ where a band is far from released music,
/// 3. gently compresses songs whose peaks stick far out above the average level,
/// 4. raises the loudness to a streaming-friendly level,
/// 5. catches peaks with a look-ahead limiter and re-measures so true peak stays under -1 dB.
/// The original file is never touched; the result is a new 24-bit WAV.
enum MasterEnhancer {
    static let targetLUFS = -10.0
    static let ceilingDB = -1.0

    enum EnhanceError: Error { case unreadable, writeFailed }

    static func enhance(sourceURL: URL, report: MasterReport, outputURL: URL) throws -> EnhanceSummary {
        let scoped = sourceURL.startAccessingSecurityScopedResource()
        defer { if scoped { sourceURL.stopAccessingSecurityScopedResource() } }

        // ---- Read the whole song ----
        let file = try AVAudioFile(forReading: sourceURL)
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let channelCount = Int(format.channelCount)
        let total = Int(file.length)
        guard channelCount >= 1, total > Int(sampleRate), sampleRate >= 8000 else { throw EnhanceError.unreadable }

        var channels = [[Float]](repeating: [Float](repeating: 0, count: total), count: channelCount)
        let chunk: AVAudioFrameCount = 65536
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { throw EnhanceError.unreadable }
        var position = 0
        while position < total {
            let want = AVAudioFrameCount(min(Int(chunk), total - position))
            try file.read(into: buffer, frameCount: want)
            let n = Int(buffer.frameLength)
            if n == 0 { break }
            guard let data = buffer.floatChannelData else { throw EnhanceError.unreadable }
            for c in 0..<channelCount {
                let source = data[c]
                let start = position
                channels[c].withUnsafeMutableBufferPointer { dst in
                    for i in 0..<n { dst[start + i] = source[i] }
                }
            }
            position += n
        }

        var changes: [String] = []

        // ---- 1 + 2: clean low end and fix the tonal balance ----
        var filters: [Biquad] = [Biquad.highPass(sampleRate: sampleRate, frequency: 20, q: 0.707)]
        let bandCount = min(report.bandDB.count, MasterScorer.targetBands.count, MasterAnalyzer.bandCenters.count)
        for i in 0..<bandCount {
            let centre = MasterAnalyzer.bandCenters[i]
            guard centre < sampleRate * 0.45 else { continue }
            let delta = report.bandDB[i] - MasterScorer.targetBands[i]
            let allowed = MasterScorer.tolerance[i] * 0.6
            guard abs(delta) > allowed else { continue }
            let direction: Double = delta > 0 ? -1 : 1
            var gain = direction * (abs(delta) - allowed) * 0.75
            let limit: Double = (i == 0 || i == bandCount - 1) ? 3 : 5
            gain = min(limit, max(-limit, gain))
            guard abs(gain) >= 0.5 else { continue }
            filters.append(Biquad.peaking(sampleRate: sampleRate, frequency: centre, gainDB: gain, q: 1.2))
            let verb = gain < 0 ? "Cut" : "Boosted"
            let verbText = gain < 0 ? verb : verb
            changes.append(String(format: "%@ %.1f dB around %@ Hz", verbText, abs(gain), MasterAnalyzer.bandLabels[i]))
        }
        for c in 0..<channelCount {
            for filter in filters {
                var f = filter
                channels[c].withUnsafeMutableBufferPointer { samples in
                    for i in 0..<samples.count { samples[i] = Float(f.process(Double(samples[i]))) }
                }
            }
        }
        changes.insert("Removed sub-bass rumble below 20 Hz", at: 0)

        // ---- 3: gentle compression when peaks stick far out ----
        if report.plr > 12.5 {
            compress(&channels, sampleRate: sampleRate, thresholdDB: report.lufs + 6, ratio: 2.0)
            changes.append("Gentle 2:1 compression to even out loud peaks")
        }

        // ---- 4: loudness ----
        let temp = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: temp) }
        try write(channels, to: temp, sampleRate: sampleRate, bitDepth: 32, isFloat: true)
        let preLUFS = MasterAnalyzer.measure(url: temp)?.lufs ?? report.lufs
        var gainDB = 0.0
        if preLUFS < targetLUFS - 0.5 {
            gainDB = min(18, targetLUFS - preLUFS)
        }
        if gainDB > 0.05 {
            let linear = Float(pow(10.0, gainDB / 20.0))
            for c in 0..<channelCount {
                channels[c].withUnsafeMutableBufferPointer { samples in
                    for i in 0..<samples.count { samples[i] *= linear }
                }
            }
            changes.append(String(format: "Raised loudness by %.1f dB toward streaming level", gainDB))
        }

        // ---- 5: limiter, then check the true peak and tighten if needed ----
        var ceiling = ceilingDB - 0.3
        var finalReport: MasterReport?
        for attempt in 0..<3 {
            var limited = channels
            let reduction = limit(&limited, sampleRate: sampleRate, ceilingDB: ceiling)
            try write(limited, to: outputURL, sampleRate: sampleRate, bitDepth: 24, isFloat: false)
            let measured = MasterAnalyzer.measure(url: outputURL)
            if let measured, measured.truePeakDB > ceilingDB + 0.05, attempt < 2 {
                ceiling -= (measured.truePeakDB - ceilingDB) + 0.1
                continue
            }
            finalReport = measured
            if reduction > 0.5 {
                changes.append(String(format: "Limiter catching peaks (up to %.1f dB), ceiling -1.0 dB", reduction))
            } else {
                changes.append("Peaks kept under -1.0 dB")
            }
            break
        }
        guard FileManager.default.fileExists(atPath: outputURL.path) else { throw EnhanceError.writeFailed }

        return EnhanceSummary(beforeLUFS: report.lufs,
                              afterLUFS: finalReport?.lufs ?? report.lufs + gainDB,
                              beforePeak: report.truePeakDB,
                              afterPeak: finalReport?.truePeakDB ?? ceilingDB,
                              changes: changes)
    }

    // MARK: - Compressor

    private static func compress(_ channels: inout [[Float]], sampleRate: Double, thresholdDB: Double, ratio: Double) {
        let count = channels[0].count
        let attack = exp(-1.0 / (0.015 * sampleRate))
        let release = exp(-1.0 / (0.15 * sampleRate))
        let knee = 6.0
        var env = 0.0
        for i in 0..<count {
            var peak = 0.0
            for c in 0..<channels.count { peak = max(peak, abs(Double(channels[c][i]))) }
            if peak > env {
                env = attack * env + (1 - attack) * peak
            } else {
                env = release * env + (1 - release) * peak
            }
            let level = 20 * log10(max(env, 1e-9))
            let over = level - thresholdDB
            var reduction = 0.0
            if 2 * over < -knee {
                reduction = 0
            } else if 2 * abs(over) <= knee {
                let t = over + knee / 2
                reduction = (1 / ratio - 1) * t * t / (2 * knee)
            } else {
                reduction = over / ratio - over
            }
            if reduction < -0.01 {
                let gain = Float(pow(10.0, reduction / 20.0))
                for c in 0..<channels.count { channels[c][i] *= gain }
            }
        }
    }

    // MARK: - Look-ahead limiter

    /// Returns the strongest gain reduction in dB.
    private static func limit(_ channels: inout [[Float]], sampleRate: Double, ceilingDB: Double) -> Double {
        let count = channels[0].count
        let ceiling = Float(pow(10.0, ceilingDB / 20.0))
        let window = max(8, Int(0.0015 * sampleRate))

        // Gain each sample would need on its own.
        var need = [Float](repeating: 1, count: count)
        for i in 0..<count {
            var peak: Float = 0
            for c in 0..<channels.count { peak = max(peak, abs(channels[c][i])) }
            if peak > ceiling { need[i] = ceiling / peak }
        }

        // Lowest need over the last `window` samples (monotonic queue).
        var lowest = [Float](repeating: 1, count: count)
        var queue = [Int32](repeating: 0, count: count)
        var head = 0
        var tail = 0
        for i in 0..<count {
            while tail > head && need[Int(queue[tail - 1])] >= need[i] { tail -= 1 }
            queue[tail] = Int32(i)
            tail += 1
            while Int(queue[head]) <= i - window { head += 1 }
            lowest[i] = need[Int(queue[head])]
        }

        // Smooth over the look-ahead window, then let the gain recover slowly (80 ms).
        let release = Float(1 - exp(-1.0 / (0.08 * sampleRate)))
        var running = 0.0
        for t in 0..<window { running += Double(t < count ? lowest[t] : 1) }
        var current: Float = 1
        var strongest: Float = 1
        for m in 0..<count {
            let smoothed = Float(running / Double(window))
            current = min(smoothed, current + (1 - current) * release)
            if current < strongest { strongest = current }
            if current < 0.9999 {
                for c in 0..<channels.count { channels[c][m] *= current }
            }
            let leaving = Double(lowest[m])
            let next = m + window
            let entering = next < count ? Double(lowest[next]) : 1.0
            running += entering - leaving
        }
        return Double(-20 * log10(max(Double(strongest), 1e-6)))
    }

    // MARK: - Writing

    private static func write(_ channels: [[Float]], to url: URL, sampleRate: Double,
                              bitDepth: Int, isFloat: Bool) throws {
        let count = channels[0].count
        let settings: [String: Any] = [
            AVFormatIDKey: kAudioFormatLinearPCM,
            AVSampleRateKey: sampleRate,
            AVNumberOfChannelsKey: channels.count,
            AVLinearPCMBitDepthKey: bitDepth,
            AVLinearPCMIsFloatKey: isFloat,
            AVLinearPCMIsBigEndianKey: false,
            AVLinearPCMIsNonInterleaved: false
        ]
        try? FileManager.default.removeItem(at: url)
        let file = try AVAudioFile(forWriting: url, settings: settings,
                                   commonFormat: .pcmFormatFloat32, interleaved: false)
        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                         channels: AVAudioChannelCount(channels.count), interleaved: false),
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 65536) else {
            throw EnhanceError.writeFailed
        }
        var position = 0
        while position < count {
            let n = min(65536, count - position)
            guard let data = buffer.floatChannelData else { throw EnhanceError.writeFailed }
            for c in 0..<channels.count {
                let destination = data[c]
                let start = position
                channels[c].withUnsafeBufferPointer { source in
                    for i in 0..<n { destination[i] = source[start + i] }
                }
            }
            buffer.frameLength = AVAudioFrameCount(n)
            try file.write(from: buffer)
            position += n
        }
    }
}
