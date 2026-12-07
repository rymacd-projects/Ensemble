import Foundation
import SwiftUI

struct MasterNote: Identifiable {
    let id = UUID()
    let text: String
    let good: Bool
}

enum MasterVerdict {
    case ready, almost, needsWork, notReady

    var title: String {
        switch self {
        case .ready: return "Ready to upload"
        case .almost: return "Almost there"
        case .needsWork: return "Needs work"
        case .notReady: return "Not ready yet"
        }
    }

    var detail: String {
        switch self {
        case .ready: return "This mix and master hold up next to released music. It's ready to be uploaded."
        case .almost: return "Close. A few small fixes below and it's ready."
        case .needsWork: return "Fix the points below, export again, and re-check it here."
        case .notReady: return "Don't upload this one yet. Work through the points below first."
        }
    }
}

struct MasterScore {
    var mix: Double
    var master: Double
    var overall: Double
    var verdict: MasterVerdict
    var notes: [MasterNote]
}

/// Scores a measured song against what finished, released music looks like.
///
/// The reference numbers below are typical values for commercial releases and streaming
/// services (loudness around -14 to -7 LUFS, peaks under -1 dBTP, a spectrum that slopes down
/// gently from the bass, centered bass, no clipping). They are built into the app. They are
/// not measured from specific songs, so treat the score as a guide, not a verdict.
enum MasterScorer {
    /// Typical octave-band balance of a finished record (dB, relative to the 125-500 Hz average).
    static let targetBands: [Double] = [-14, 1, 2, 0, -3, -5, -7, -9, -13, -21]
    /// How far a band can sit from the target before it costs points.
    static let tolerance: [Double] = [6, 4, 3, 3, 3, 3, 3.5, 4, 5, 7]

    static func clamp(_ x: Double) -> Double { min(10, max(0, x)) }

    static func score(_ r: MasterReport) -> MasterScore {
        var notes: [MasterNote] = []

        // ---------- Master: loudness, peaks, clipping, dynamics ----------
        var mp = 0.0
        if r.lufs < -11 {
            mp += min(6, (-11 - r.lufs) * 0.45)
            if r.lufs < -14 {
                notes.append(MasterNote(text: String(format: "Quiet: %.1f LUFS. Released music is usually between -14 and -7. Raise the level with a limiter on the master.", r.lufs), good: false))
            }
        } else if r.lufs > -6.5 {
            mp += min(5, (r.lufs + 6.5) * 1.0)
            notes.append(MasterNote(text: String(format: "Very loud: %.1f LUFS. This is pushed harder than most releases and will sound crushed. Back the limiter off.", r.lufs), good: false))
        } else {
            notes.append(MasterNote(text: String(format: "Loudness %.1f LUFS is in the range of released music.", r.lufs), good: true))
        }

        if r.truePeakDB > -1 {
            mp += min(3, (r.truePeakDB + 1) * 1.5)
            notes.append(MasterNote(text: String(format: "Peaks reach %.1f dB. Set the limiter ceiling to -1.0 dB so streaming services don't distort it.", r.truePeakDB), good: false))
        } else {
            notes.append(MasterNote(text: String(format: "Peaks stay under the ceiling (%.1f dB).", r.truePeakDB), good: true))
        }

        if r.clipFraction > 0.00005 {
            mp += min(4, r.clipFraction * 4000)
            notes.append(MasterNote(text: "Parts of the audio are clipping (hitting full scale). Lower the gain going into the limiter or the master.", good: false))
        }

        let plr = r.plr
        if plr < 6 {
            mp += min(3, (6 - plr) * 0.8)
            notes.append(MasterNote(text: String(format: "Very squashed: only %.1f dB between peaks and average loudness. Ease off the compression and limiting.", plr), good: false))
        } else if plr > 16 {
            mp += min(1.5, (plr - 16) * 0.3)
            notes.append(MasterNote(text: String(format: "Peaks are %.0f dB above the average loudness, so it will sound small next to other tracks. A limiter would help.", plr), good: false))
        }
        let master = clamp(10 - mp)

        // ---------- Mix: balance, stereo, movement ----------
        var xp = 0.0
        var excesses: [Double] = []
        var worstBand = 0
        var worstExcess = 0.0
        var worstSigned = 0.0
        for i in 0..<min(r.bandDB.count, targetBands.count) {
            let delta = r.bandDB[i] - targetBands[i]
            let excess = max(0, abs(delta) - tolerance[i])
            excesses.append(excess)
            if excess > worstExcess {
                worstExcess = excess
                worstBand = i
                worstSigned = delta
            }
        }
        let avgExcess = excesses.isEmpty ? 0 : excesses.reduce(0, +) / Double(excesses.count)
        xp += avgExcess * 0.8
        if worstExcess > 7 { xp += 1 }
        if worstExcess > 1.5 {
            let name = MasterAnalyzer.bandLabels[worstBand] + " Hz"
            let label = worstSigned > 0 ? "too much" : "too little"
            let fix = worstSigned > 0 ? "Cut" : "Boost"
            notes.append(MasterNote(text: String(format: "Tonal balance: about %.0f dB %@ around %@. %@ that area with an EQ.",
                                                 abs(worstSigned) - tolerance[worstBand] + 0.5, label, name, fix), good: false))
        } else {
            notes.append(MasterNote(text: "Tonal balance (bass to highs) is close to released music.", good: true))
        }

        if r.isStereo {
            if r.correlation < 0 {
                xp += 3
                notes.append(MasterNote(text: "Left and right are fighting each other (phase problem). The mix will lose body in mono. Check stereo wideners and flipped-phase sounds.", good: false))
            } else if r.correlation < 0.3 {
                xp += 1.5
                notes.append(MasterNote(text: "Very wide stereo image. Check the mix in mono; some sounds may disappear.", good: false))
            }
            if r.lowCorrelation < 0.7 {
                xp += min(2, (0.7 - r.lowCorrelation) * 4)
                notes.append(MasterNote(text: "The bass isn't centered. Keep kick and 808/bass in the middle (mono below about 120 Hz).", good: false))
            }
            if r.sideRatio > 0.6 {
                xp += 1
            }
        }
        if abs(r.dcOffset) > 0.01 {
            xp += 0.8
            notes.append(MasterNote(text: "There's a DC offset (the waveform sits off-center). Add a high-pass at 20 Hz.", good: false))
        }
        if r.duration > 20 && r.loudnessRange < 1.5 {
            xp += 0.8
            notes.append(MasterNote(text: "The loudness barely changes through the song. Add more dynamics between sections.", good: false))
        } else if r.loudnessRange > 15 {
            xp += 0.5
        }
        let mix = clamp(10 - xp)

        // ---------- Overall ----------
        var overall = mix * 0.55 + master * 0.45
        // A weak mix or master can't hide behind the other score.
        if mix < 5 || master < 4 || r.clipFraction > 0.002 || r.lufs < -24 {
            overall = min(overall, 4.9)
        }
        overall = clamp(overall)

        let verdict: MasterVerdict
        if overall >= 8 && mix >= 7.5 && master >= 7 {
            verdict = .ready
        } else if overall >= 6.5 {
            verdict = .almost
        } else if overall >= 5 {
            verdict = .needsWork
        } else {
            verdict = .notReady
        }

        // Fixes first, then what's good.
        let ordered = notes.filter { !$0.good } + notes.filter { $0.good }
        return MasterScore(mix: mix, master: master, overall: overall, verdict: verdict, notes: ordered)
    }

    /// Red at the bottom, orange, yellow, then green as the score climbs.
    static func color(for score: Double) -> Color {
        let s = min(10, max(0, score))
        let hue = s < 5 ? (s / 5) * 0.10 : 0.10 + ((s - 5) / 5) * 0.30
        return Color(hue: hue, saturation: 0.85, brightness: 0.96)
    }
}
