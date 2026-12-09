import Foundation
import AVFoundation

/// Estimates the musical key by listening: it folds the spectrum into the 12 pitch classes
/// (a "chromagram") and compares it with typical major and minor key profiles
/// (Krumhansl-Schmuckler). Best on tonal music; the result is an estimate.
enum KeyDetector {
    private static let log2n = 13
    private static let n = 1 << log2n
    private static let names = ["C", "C♯", "D", "E♭", "E", "F", "F♯", "G", "A♭", "A", "B♭", "B"]
    private static let major: [Double] = [6.35, 2.23, 3.48, 2.33, 4.38, 4.09, 2.52, 5.19, 2.39, 3.66, 2.29, 2.88]
    private static let minor: [Double] = [6.33, 2.68, 3.52, 5.38, 2.60, 3.53, 2.54, 4.75, 3.98, 2.69, 3.34, 3.17]

    static func detect(url: URL) -> String? {
        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        let format = file.processingFormat
        let sampleRate = format.sampleRate
        let channelCount = Int(format.channelCount)

        // Up to 120 seconds from the middle of the track.
        let frames = min(file.length, AVAudioFramePosition(120 * sampleRate))
        file.framePosition = max(0, (file.length - frames) / 2)

        var window = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let phase: Double = 2.0 * Double.pi * Double(i) / Double(n)
            window[i] = Float(0.5 - 0.5 * cos(phase))
        }
        var cosT = [Float](repeating: 0, count: n / 2)
        var sinT = [Float](repeating: 0, count: n / 2)
        for k in 0..<(n / 2) {
            let angle = 2 * Double.pi * Double(k) / Double(n)
            cosT[k] = Float(cos(angle))
            sinT[k] = Float(-sin(angle))
        }
        var reversed = [Int](repeating: 0, count: n)
        for i in 0..<n {
            var x = i
            var r = 0
            for _ in 0..<log2n { r = (r << 1) | (x & 1); x >>= 1 }
            reversed[i] = r
        }

        // Pitch class of every FFT bin between about 60 Hz and 4 kHz (-1 = unused).
        var pitchClass = [Int](repeating: -1, count: n / 2)
        for k in 1..<(n / 2) {
            let f = Double(k) * sampleRate / Double(n)
            guard f >= 60, f <= 4000 else { continue }
            let midi = 69 + 12 * log2(f / 440)
            pitchClass[k] = ((Int(midi.rounded()) % 12) + 12) % 12
        }

        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 32768) else { return nil }
        var re = [Float](repeating: 0, count: n)
        var im = [Float](repeating: 0, count: n)
        var pending: [Float] = []
        var chroma = [Double](repeating: 0, count: 12)
        var remaining = frames

        while remaining > 0 {
            let toRead = AVAudioFrameCount(min(AVAudioFramePosition(32768), remaining))
            do { try file.read(into: buffer, frameCount: toRead) } catch { break }
            let count = Int(buffer.frameLength)
            if count == 0 { break }
            remaining -= AVAudioFramePosition(count)
            guard let channels = buffer.floatChannelData else { return nil }
            for i in 0..<count {
                var sum: Float = 0
                for c in 0..<channelCount { sum += channels[c][i] }
                pending.append(sum / Float(channelCount))
            }
            var consumed = 0
            while pending.count - consumed >= n {
                for i in 0..<n {
                    re[i] = pending[consumed + i] * window[i]
                    im[i] = 0
                }
                re.withUnsafeMutableBufferPointer { r in
                    im.withUnsafeMutableBufferPointer { m in
                        SpectrumAnalyzer.fft(r.baseAddress!, m.baseAddress!, n: n,
                                             cosT: cosT, sinT: sinT, reversed: reversed)
                    }
                }
                var frame = [Double](repeating: 0, count: 12)
                for k in 1..<(n / 2) where pitchClass[k] >= 0 {
                    let magnitude = Double((re[k] * re[k] + im[k] * im[k]).squareRoot())
                    frame[pitchClass[k]] += magnitude.squareRoot()
                }
                // Normalize each frame so loud passages don't drown out quiet ones.
                let total = frame.reduce(0, +)
                if total > 0 { for i in 0..<12 { chroma[i] += frame[i] / total } }
                consumed += n
            }
            pending.removeFirst(min(consumed, pending.count))
        }

        guard chroma.reduce(0, +) > 0 else { return nil }

        func correlation(_ profile: [Double], shift: Int) -> Double {
            let meanC = chroma.reduce(0, +) / 12
            let meanP = profile.reduce(0, +) / 12
            var num = 0.0, dc = 0.0, dp = 0.0
            for i in 0..<12 {
                let c = chroma[(i + shift) % 12] - meanC
                let p = profile[i] - meanP
                num += c * p
                dc += c * c
                dp += p * p
            }
            return dc > 0 && dp > 0 ? num / (dc * dp).squareRoot() : 0
        }

        var best = (score: -2.0, tonic: 0, isMajor: true)
        for tonic in 0..<12 {
            let a = correlation(major, shift: tonic)
            if a > best.score { best = (a, tonic, true) }
            let b = correlation(minor, shift: tonic)
            if b > best.score { best = (b, tonic, false) }
        }
        guard best.score > 0 else { return nil }
        return names[best.tonic] + (best.isMajor ? " Major" : " Minor")
    }
}
