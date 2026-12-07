import Foundation
import AVFoundation

/// Everything measured from one song's audio. Saved so a song is only analysed once.
struct MasterReport: Codable, Equatable {
    var lufs: Double              // overall loudness (ITU-R BS.1770 style, gated)
    var truePeakDB: Double        // highest peak, including between samples
    var samplePeakDB: Double
    var loudnessRange: Double     // LU, how much the loudness moves
    var crestDB: Double           // peak minus average level
    var clipFraction: Double      // share of samples sitting at full scale
    var bandDB: [Double]          // 10 octave bands (31 Hz ... 16 kHz), relative to the 125-500 Hz average
    var correlation: Double       // left/right similarity, -1...1
    var lowCorrelation: Double    // same, below ~120 Hz (bass should be centered)
    var sideRatio: Double         // 0...1 share of the energy that is "side" (stereo width)
    var dcOffset: Double
    var timeline: [Double]        // short-term loudness once per second
    var duration: Double
    var isStereo: Bool
    var segments: [MasterSegment]?   // one per second, for the live score

    /// Peak-to-loudness ratio: a quick read on how squashed or open the master is.
    var plr: Double { truePeakDB - lufs }
}

/// One second of the song: the numbers the live score is built from.
struct MasterSegment: Codable, Equatable {
    var bands: [Double]       // average power in each octave band (linear)
    var peakDB: Double
    var clipFraction: Double
}

/// A small K-weighting filter (BS.1770): a high shelf then a gentle high-pass.
private struct KFilter {
    var b0 = 0.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0
    var h1 = 0.0, h2 = 0.0
    var z1 = 0.0, z2 = 0.0, w1 = 0.0, w2 = 0.0

    init(sampleRate fs: Double) {
        let f0 = 1681.974450955533
        let gain = 3.999843853973347
        let q = 0.7071752369554196
        let k = tan(Double.pi * f0 / fs)
        let vh = pow(10.0, gain / 20.0)
        let vb = pow(vh, 0.4996667741545416)
        let a0 = 1.0 + k / q + k * k
        b0 = (vh + vb * k / q + k * k) / a0
        b1 = 2.0 * (k * k - vh) / a0
        b2 = (vh - vb * k / q + k * k) / a0
        a1 = 2.0 * (k * k - 1.0) / a0
        a2 = (1.0 - k / q + k * k) / a0

        let fh = 38.13547087602444
        let qh = 0.5003270373238773
        let kh = tan(Double.pi * fh / fs)
        let ah0 = 1.0 + kh / qh + kh * kh
        h1 = 2.0 * (kh * kh - 1.0) / ah0
        h2 = (1.0 - kh / qh + kh * kh) / ah0
    }

    mutating func process(_ x: Double) -> Double {
        let y = b0 * x + z1
        z1 = b1 * x - a1 * y + z2
        z2 = b2 * x - a2 * y
        let out = y + w1
        w1 = -2.0 * y - h1 * out + w2
        w2 = y - h2 * out
        return out
    }
}

enum MasterAnalyzer {
    static let bandCenters: [Double] = [31.25, 62.5, 125, 250, 500, 1000, 2000, 4000, 8000, 16000]
    static let bandLabels = ["31", "63", "125", "250", "500", "1k", "2k", "4k", "8k", "16k"]
    private static let fftSize = 4096
    private static let log2n = 12

    /// Reads the whole song once. Takes a few seconds; call it off the main thread.
    static func measure(url: URL) -> MasterReport? {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        guard let file = try? AVAudioFile(forReading: url), file.length > 0 else { return nil }
        let format = file.processingFormat
        let sr = format.sampleRate
        let channelCount = Int(format.channelCount)
        guard channelCount >= 1, sr >= 8000 else { return nil }
        let stereo = channelCount >= 2

        var filterL = KFilter(sampleRate: sr)
        var filterR = KFilter(sampleRate: sr)

        // FFT tables
        let n = fftSize
        let window = (0..<n).map { Float(0.5 - 0.5 * cos(2 * Double.pi * Double($0) / Double(n))) }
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
        var re = [Float](repeating: 0, count: n)
        var im = [Float](repeating: 0, count: n)
        var power = [Double](repeating: 0, count: n / 2)
        var frames = 0
        var frameBuf: [Float] = []
        frameBuf.reserveCapacity(n)
        var skip = 0

        // Loudness blocks of 100 ms (K-weighted energy, summed over channels).
        let subSize = max(1, Int(sr / 10))
        var subAcc = 0.0
        var subCount = 0
        var sub: [Double] = []

        // Levels
        var samplePeak = 0.0
        var truePeak = 0.0
        var clipped = 0
        var sumSq = 0.0
        var sumL = 0.0, sumR = 0.0
        var sLL = 0.0, sRR = 0.0, sLR = 0.0
        var sMid = 0.0, sSide = 0.0
        var lowL = 0.0, lowR = 0.0
        var lLL = 0.0, lRR = 0.0, lLR = 0.0
        let alpha = 1 - exp(-2 * Double.pi * 120 / sr)
        var prevL = [0.0, 0.0, 0.0]
        var prevR = [0.0, 0.0, 0.0]
        var totalFrames = 0

        // Per-second numbers for the live score.
        let secLen = max(1, Int(sr))
        var binBand = [Int](repeating: -1, count: n / 2)
        let earlyBinHz = sr / Double(n)
        for bin in 1..<(n / 2) {
            let f = Double(bin) * earlyBinHz
            for (b, c) in bandCenters.enumerated() where f >= c / 2.0.squareRoot() && f < c * 2.0.squareRoot() {
                binBand[bin] = b
                break
            }
        }
        var secPower: [[Double]] = []
        var secFrames: [Int] = []
        var secPeaks: [Double] = []
        var secClips: [Int] = []
        var curPeak = 0.0
        var curClips = 0
        var curSamples = 0

        let chunk: AVAudioFrameCount = 32768
        guard let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: chunk) else { return nil }

        func interpolatedPeak(_ p: inout [Double], _ x: Double) -> Double {
            // p holds the three previous samples; look between the middle two with a cubic.
            let a = p[0], b = p[1], c = p[2], d = x
            var peak = 0.0
            if max(abs(b), abs(c)) > 0.5 {
                for t in [0.25, 0.5, 0.75] {
                    let v = 0.5 * ((2 * b) + (-a + c) * t + (2 * a - 5 * b + 4 * c - d) * t * t
                                   + (-a + 3 * b - 3 * c + d) * t * t * t)
                    peak = max(peak, abs(v))
                }
            }
            p[0] = p[1]; p[1] = p[2]; p[2] = x
            return peak
        }

        while file.framePosition < file.length {
            do { try file.read(into: buffer, frameCount: chunk) } catch { break }
            let count = Int(buffer.frameLength)
            if count == 0 { break }
            guard let data = buffer.floatChannelData else { return nil }
            let left = data[0]
            let right = stereo ? data[1] : data[0]

            for i in 0..<count {
                let l = Double(left[i])
                let r = Double(right[i])

                // Peaks and clipping
                let al = abs(l), ar = abs(r)
                samplePeak = max(samplePeak, al, stereo ? ar : 0)
                if al >= 0.999 { clipped += 1; curClips += 1 }
                if stereo && ar >= 0.999 { clipped += 1; curClips += 1 }
                var peakHere = interpolatedPeak(&prevL, l)
                if stereo { peakHere = max(peakHere, interpolatedPeak(&prevR, r)) }
                truePeak = max(truePeak, peakHere)
                curPeak = max(curPeak, al, stereo ? ar : 0, peakHere)
                curSamples += 1
                if curSamples == secLen {
                    secPeaks.append(curPeak)
                    secClips.append(curClips)
                    curPeak = 0; curClips = 0; curSamples = 0
                }

                // Average level, balance and stereo image
                sumSq += l * l + (stereo ? r * r : 0)
                sumL += l
                sumR += stereo ? r : 0
                sLL += l * l; sRR += r * r; sLR += l * r
                let mid = (l + r) / 2, side = (l - r) / 2
                sMid += mid * mid; sSide += side * side
                lowL += alpha * (l - lowL)
                lowR += alpha * (r - lowR)
                lLL += lowL * lowL; lRR += lowR * lowR; lLR += lowL * lowR

                // Loudness
                let kl = filterL.process(l)
                var energy = kl * kl
                if stereo {
                    let kr = filterR.process(r)
                    energy += kr * kr
                }
                subAcc += energy
                subCount += 1
                if subCount == subSize {
                    sub.append(subAcc / Double(subSize))
                    subAcc = 0
                    subCount = 0
                }

                // Spectrum (mono mix), one 4096 window out of every two
                if skip > 0 {
                    skip -= 1
                } else {
                    frameBuf.append(Float(mid))
                    if frameBuf.count == n {
                        for j in 0..<n {
                            re[j] = frameBuf[j] * window[j]
                            im[j] = 0
                        }
                        re.withUnsafeMutableBufferPointer { rp in
                            im.withUnsafeMutableBufferPointer { ip in
                                SpectrumAnalyzer.fft(rp.baseAddress!, ip.baseAddress!, n: n,
                                                     cosT: cosT, sinT: sinT, reversed: reversed)
                            }
                        }
                        let sec = (totalFrames + i) / secLen
                        while secPower.count <= sec {
                            secPower.append([Double](repeating: 0, count: 10))
                            secFrames.append(0)
                        }
                        for j in 0..<(n / 2) {
                            let p = Double(re[j] * re[j] + im[j] * im[j])
                            power[j] += p
                            let b = binBand[j]
                            if b >= 0 { secPower[sec][b] += p }
                        }
                        secFrames[sec] += 1
                        frames += 1
                        frameBuf.removeAll(keepingCapacity: true)
                        skip = n
                    }
                }
            }
            totalFrames += count
        }

        guard totalFrames > Int(sr * 0.5), sub.count >= 4, frames > 0 else { return nil }
        if curSamples > 0 {
            secPeaks.append(curPeak)
            secClips.append(curClips)
        }

        // Integrated loudness: 400 ms blocks, absolute gate -70 LUFS, relative gate -10 LU.
        var prefix = [Double](repeating: 0, count: sub.count + 1)
        for i in 0..<sub.count { prefix[i + 1] = prefix[i] + sub[i] }
        var blocks: [Double] = []
        for i in 0...(sub.count - 4) { blocks.append((prefix[i + 4] - prefix[i]) / 4) }
        func loudness(_ ms: Double) -> Double { -0.691 + 10 * log10(max(ms, 1e-12)) }
        let aboveAbsolute = blocks.filter { loudness($0) > -70 }
        guard !aboveAbsolute.isEmpty else { return nil }
        let relativeGate = loudness(aboveAbsolute.reduce(0, +) / Double(aboveAbsolute.count)) - 10
        let gated = aboveAbsolute.filter { loudness($0) > relativeGate }
        let lufs = loudness(gated.reduce(0, +) / Double(max(gated.count, 1)))

        // Short-term loudness (3 s windows) once per second, for the graph and loudness range.
        var shortTerm: [Double] = []
        if sub.count >= 30 {
            var i = 29
            while i < sub.count {
                shortTerm.append(loudness((prefix[i + 1] - prefix[i - 29]) / 30))
                i += 10
            }
        } else {
            shortTerm = [lufs]
        }
        var range = 0.0
        let stAbove = shortTerm.filter { $0 > -70 }
        if stAbove.count >= 3 {
            let meanPower = stAbove.map { pow(10, $0 / 10) }.reduce(0, +) / Double(stAbove.count)
            let gate = 10 * log10(meanPower) - 20
            let sorted = stAbove.filter { $0 > gate }.sorted()
            if sorted.count >= 3 {
                let low = sorted[Int(Double(sorted.count - 1) * 0.10)]
                let high = sorted[Int(Double(sorted.count - 1) * 0.95)]
                range = high - low
            }
        }

        // Octave-band balance from the averaged spectrum.
        let binHz = sr / Double(n)
        var bandDB: [Double] = []
        for center in bandCenters {
            let lo = center / 2.0.squareRoot()
            let hi = center * 2.0.squareRoot()
            var sum = 0.0
            for bin in 1..<(n / 2) {
                let f = Double(bin) * binHz
                if f >= lo && f < hi { sum += power[bin] }
            }
            bandDB.append(10 * log10(max(sum / Double(frames), 1e-20)))
        }
        let reference = (bandDB[2] + bandDB[3] + bandDB[4]) / 3
        bandDB = bandDB.map { ($0 - reference * 1) }

        func db(_ x: Double) -> Double { 20 * log10(max(x, 1e-9)) }
        let channels = Double(stereo ? 2 : 1)
        let rms = (sumSq / (Double(totalFrames) * channels)).squareRoot()
        let correlation = stereo && sLL > 0 && sRR > 0 ? sLR / (sLL * sRR).squareRoot() : 1
        let lowCorrelation = stereo && lLL > 0 && lRR > 0 ? lLR / (lLL * lRR).squareRoot() : 1
        let sideRatio = (sMid + sSide) > 0 ? sSide / (sMid + sSide) : 0
        let dc = max(abs(sumL), abs(sumR)) / Double(totalFrames)
        let peak = max(truePeak, samplePeak)

        var timeline = shortTerm
        if timeline.count > 900 {
            let step = Double(timeline.count) / 900
            timeline = (0..<900).map { shortTerm[min(shortTerm.count - 1, Int(Double($0) * step))] }
        }

        var segments: [MasterSegment] = []
        for s in 0..<secPeaks.count {
            let hasBands = s < secPower.count && secFrames[s] > 0
            let bands = hasBands ? secPower[s].map { $0 / Double(secFrames[s]) }
                                 : [Double](repeating: 1e-20, count: 10)
            segments.append(MasterSegment(bands: bands, peakDB: db(secPeaks[s]),
                                          clipFraction: Double(secClips[s]) / (Double(secLen) * channels)))
        }

        return MasterReport(
            lufs: lufs,
            truePeakDB: db(peak),
            samplePeakDB: db(samplePeak),
            loudnessRange: range,
            crestDB: db(samplePeak) - db(rms),
            clipFraction: Double(clipped) / (Double(totalFrames) * channels),
            bandDB: bandDB,
            correlation: correlation,
            lowCorrelation: lowCorrelation,
            sideRatio: sideRatio,
            dcOffset: dc,
            timeline: timeline,
            duration: Double(totalFrames) / sr,
            isStereo: stereo,
            segments: segments
        )
    }
}
