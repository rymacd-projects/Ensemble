import Foundation
import AppKit
import CoreGraphics
import CoreImage

/// One frame of a Canvas animation. `t` runs from 0 up to (but never reaching) 1 over the loop, and
/// every style only uses whole numbers of cycles in `t`, so frame 1 follows the last frame seamlessly.
struct CanvasFrame {
    let size: CGSize
    let t: Double
    let seconds: Double
    let intensity: Double
    let base: CGImage
    let blurred: CGImage?
    /// Changes about 12 times a second; styles with noise use it so the noise flickers like film.
    var step: Int { Int(t * seconds * 12) }
}

/// The ten looks a photo can be given. The same drawing code runs in the live preview and in the
/// exported MP4, so what you see is what you get.
enum CanvasStyle: String, CaseIterable, Identifiable {
    case slowZoom, drift, heartbeat, dreamyFloat, glitch, filmGrain, neonPulse, sparkle, lightLeak, vinylSpin
    // Intense / metal
    case flyingSparks, hellfire, lightning, shockwave, strobe, earthquake, laserShow, bloodRed

    var id: String { rawValue }

    var title: String {
        switch self {
        case .slowZoom: return "Slow Zoom"
        case .drift: return "Drift"
        case .heartbeat: return "Heartbeat"
        case .dreamyFloat: return "Dreamy Float"
        case .glitch: return "Glitch"
        case .filmGrain: return "Old Film"
        case .neonPulse: return "Neon Pulse"
        case .sparkle: return "Sparkle Fall"
        case .lightLeak: return "Light Leak"
        case .vinylSpin: return "Vinyl Spin"
        case .flyingSparks: return "Flying Sparks"
        case .hellfire: return "Hellfire"
        case .lightning: return "Lightning Storm"
        case .shockwave: return "Shockwave"
        case .strobe: return "Strobe"
        case .earthquake: return "Earthquake"
        case .laserShow: return "Laser Show"
        case .bloodRed: return "Blood Red"
        }
    }

    var icon: String {
        switch self {
        case .slowZoom: return "plus.magnifyingglass"
        case .drift: return "arrow.left.and.right"
        case .heartbeat: return "heart.fill"
        case .dreamyFloat: return "cloud.fill"
        case .glitch: return "waveform.path.ecg"
        case .filmGrain: return "film"
        case .neonPulse: return "bolt.fill"
        case .sparkle: return "sparkles"
        case .lightLeak: return "sun.max.fill"
        case .vinylSpin: return "opticaldisc"
        case .flyingSparks: return "flame.fill"
        case .hellfire: return "flame"
        case .lightning: return "cloud.bolt.fill"
        case .shockwave: return "dot.radiowaves.left.and.right"
        case .strobe: return "lightbulb.max.fill"
        case .earthquake: return "waveform"
        case .laserShow: return "rays"
        case .bloodRed: return "drop.fill"
        }
    }

    var detail: String {
        switch self {
        case .slowZoom: return "A smooth push in and back out. Calm and cinematic."
        case .drift: return "The picture glides side to side with a gentle sway."
        case .heartbeat: return "It pulses twice per loop, like a bass drum."
        case .dreamyFloat: return "Soft glow, a slow float and drifting bokeh lights."
        case .glitch: return "Sliced, shaking digital glitches with scan lines."
        case .filmGrain: return "Grain, dust, flicker and a warm vintage tint."
        case .neonPulse: return "A glowing neon frame that cycles through every color."
        case .sparkle: return "Twinkling sparkles falling over a slow zoom."
        case .lightLeak: return "Warm orange and pink light washes across the picture."
        case .vinylSpin: return "Your photo becomes a spinning record over a blurred backdrop."
        case .flyingSparks: return "METAL. Grinder sparks blast up and fall in glowing streaks."
        case .hellfire: return "METAL. A wall of fire at the bottom with embers roaring upward."
        case .lightning: return "METAL. Dark storm, jagged lightning bolts and white-out flashes."
        case .shockwave: return "Heavy bass hits: rings blast out and the picture punches and shakes."
        case .strobe: return "Hard white strobe hits, four per loop. Very intense."
        case .earthquake: return "The whole picture violently shakes with ghosting and dust."
        case .laserShow: return "Sweeping red, green and magenta laser beams in the dark."
        case .bloodRed: return "METAL. Blood-red tint, pounding vignette and dripping streaks."
        }
    }

    func draw(_ ctx: CGContext, _ f: CanvasFrame) {
        CanvasPainter.clear(ctx, f.size)
        switch self {
        case .slowZoom: CanvasPainter.slowZoom(ctx, f)
        case .drift: CanvasPainter.drift(ctx, f)
        case .heartbeat: CanvasPainter.heartbeat(ctx, f)
        case .dreamyFloat: CanvasPainter.dreamyFloat(ctx, f)
        case .glitch: CanvasPainter.glitch(ctx, f)
        case .filmGrain: CanvasPainter.filmGrain(ctx, f)
        case .neonPulse: CanvasPainter.neonPulse(ctx, f)
        case .sparkle: CanvasPainter.sparkle(ctx, f)
        case .lightLeak: CanvasPainter.lightLeak(ctx, f)
        case .vinylSpin: CanvasPainter.vinylSpin(ctx, f)
        case .flyingSparks: CanvasPainter.flyingSparks(ctx, f)
        case .hellfire: CanvasPainter.hellfire(ctx, f)
        case .lightning: CanvasPainter.lightning(ctx, f)
        case .shockwave: CanvasPainter.shockwave(ctx, f)
        case .strobe: CanvasPainter.strobe(ctx, f)
        case .earthquake: CanvasPainter.earthquake(ctx, f)
        case .laserShow: CanvasPainter.laserShow(ctx, f)
        case .bloodRed: CanvasPainter.bloodRed(ctx, f)
        }
    }
}

enum CanvasPainter {
    static let rgb = CGColorSpaceCreateDeviceRGB()

    // MARK: Rendering to an image (live preview)

    static func render(_ f: CanvasFrame, style: CanvasStyle) -> CGImage? {
        guard let ctx = CGContext(data: nil, width: Int(f.size.width), height: Int(f.size.height),
                                  bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue) else { return nil }
        style.draw(ctx, f)
        return ctx.makeImage()
    }

    static func blurred(_ image: CGImage, radius: Double) -> CGImage? {
        let input = CIImage(cgImage: image)
        let output = input.clampedToExtent()
            .applyingFilter("CIGaussianBlur", parameters: [kCIInputRadiusKey: radius])
            .cropped(to: input.extent)
        return CIContext(options: nil).createCGImage(output, from: input.extent)
    }

    // MARK: Helpers

    /// A repeatable "random" number between 0 and 1 for a seed.
    static func rnd(_ i: Int, _ salt: Double = 0) -> CGFloat {
        let v = sin(Double(i) * 12.9898 + salt * 78.233) * 43758.5453
        return CGFloat(v - v.rounded(.down))
    }

    static func clear(_ ctx: CGContext, _ size: CGSize) {
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fill(CGRect(origin: .zero, size: size))
    }

    static func draw(_ ctx: CGContext, _ image: CGImage, _ size: CGSize, scale: CGFloat,
                     dx: CGFloat = 0, dy: CGFloat = 0, rotation: CGFloat = 0,
                     alpha: CGFloat = 1, blend: CGBlendMode = .normal) {
        ctx.saveGState()
        ctx.setBlendMode(blend)
        ctx.setAlpha(alpha)
        ctx.translateBy(x: size.width / 2 + dx, y: size.height / 2 + dy)
        if rotation != 0 { ctx.rotate(by: rotation) }
        ctx.scaleBy(x: scale, y: scale)
        ctx.draw(image, in: CGRect(x: -size.width / 2, y: -size.height / 2, width: size.width, height: size.height))
        ctx.restoreGState()
    }

    static func fill(_ ctx: CGContext, _ size: CGSize, red: CGFloat, green: CGFloat, blue: CGFloat,
                     alpha: CGFloat, blend: CGBlendMode = .normal) {
        ctx.saveGState()
        ctx.setBlendMode(blend)
        ctx.setFillColor(CGColor(red: red, green: green, blue: blue, alpha: alpha))
        ctx.fill(CGRect(origin: .zero, size: size))
        ctx.restoreGState()
    }

    static func vignette(_ ctx: CGContext, _ size: CGSize, strength: CGFloat) {
        let colors = [CGColor(red: 0, green: 0, blue: 0, alpha: 0),
                      CGColor(red: 0, green: 0, blue: 0, alpha: min(max(strength, 0), 1))] as CFArray
        guard let gradient = CGGradient(colorsSpace: rgb, colors: colors, locations: [0.4, 1.0]) else { return }
        let center = CGPoint(x: size.width / 2, y: size.height / 2)
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: hypot(size.width, size.height) / 2,
                               options: [.drawsAfterEndLocation])
    }

    static func glow(_ ctx: CGContext, center: CGPoint, radius: CGFloat, color: CGColor, blend: CGBlendMode = .screen) {
        guard let clearColor = color.copy(alpha: 0) else { return }
        let colors = [color, clearColor] as CFArray
        guard let gradient = CGGradient(colorsSpace: rgb, colors: colors, locations: [0, 1]) else { return }
        ctx.saveGState()
        ctx.setBlendMode(blend)
        ctx.drawRadialGradient(gradient, startCenter: center, startRadius: 0,
                               endCenter: center, endRadius: radius, options: [])
        ctx.restoreGState()
    }

    // MARK: The ten styles

    static func slowZoom(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let p = CGFloat(f.t * 2 * Double.pi)
        let s: CGFloat = 1 + 0.14 * k * (0.5 - 0.5 * cos(p))
        draw(ctx, f.base, f.size, scale: s)
    }

    static func drift(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let p = CGFloat(f.t * 2 * Double.pi)
        let s: CGFloat = 1.08 + 0.10 * k
        let dx: CGFloat = sin(p) * f.size.width * 0.04 * k
        let dy: CGFloat = cos(p) * f.size.height * 0.015 * k
        draw(ctx, f.base, f.size, scale: s, dx: dx, dy: dy)
    }

    static func heartbeat(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let p = CGFloat(f.t * 2 * Double.pi)
        let beat: CGFloat = pow(max(0, sin(p * 2)), 10)
        draw(ctx, f.base, f.size, scale: 1 + 0.05 * k * beat)
        vignette(ctx, f.size, strength: 0.25 + 0.35 * beat)
        fill(ctx, f.size, red: 1, green: 1, blue: 1, alpha: 0.10 * k * beat)
    }

    static func dreamyFloat(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        let dx: CGFloat = sin(p) * w * 0.025 * k
        let dy: CGFloat = cos(p) * h * 0.012 * k
        draw(ctx, f.base, f.size, scale: 1.12 + 0.02 * k, dx: dx, dy: dy)
        if let blur = f.blurred {
            let a: CGFloat = 0.35 + 0.15 * sin(p * 2)
            draw(ctx, blur, f.size, scale: 1.22, dx: -dx * 1.5, dy: -dy * 1.5, alpha: a, blend: .screen)
        }
        // Soft lights drifting upward, one lap per loop.
        ctx.saveGState()
        for i in 0..<9 {
            let x: CGFloat = rnd(i, 1) * w
            let lap: CGFloat = (rnd(i, 2) + CGFloat(f.t)).truncatingRemainder(dividingBy: 1)
            let y: CGFloat = lap * (h + 160 * u) - 80 * u
            let r: CGFloat = (24 + rnd(i, 3) * 50) * u
            let a: CGFloat = 0.10 + 0.12 * rnd(i, 4)
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: a))
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        ctx.restoreGState()
    }

    static func glitch(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        let step = f.step
        let shake: CGFloat = (rnd(step, 5) - 0.5) * w * 0.006 * k
        draw(ctx, f.base, f.size, scale: 1.04, dx: shake)
        let burst: CGFloat = pow(max(0, sin(p * 3 + 0.7)), 6)   // three bursts per loop
        if burst > 0.25 {
            let count = 4 + Int(burst * 6 * k)
            for j in 0..<count {
                let seed = step * 17 + j
                let y0: CGFloat = rnd(seed, 6) * h
                let sliceH: CGFloat = (20 + rnd(seed, 7) * 110) * u
                let dx: CGFloat = (rnd(seed, 8) - 0.5) * w * 0.22 * k
                ctx.saveGState()
                ctx.clip(to: CGRect(x: 0, y: y0, width: w, height: sliceH))
                draw(ctx, f.base, f.size, scale: 1.04, dx: dx)
                ctx.restoreGState()
            }
            fill(ctx, f.size, red: 0, green: 1, blue: 1, alpha: 0.06 * burst, blend: .screen)
        }
        // Scan lines.
        ctx.saveGState()
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.10))
        var y: CGFloat = 0
        while y < h {
            ctx.fill(CGRect(x: 0, y: y, width: w, height: 1.5 * u))
            y += 5 * u
        }
        ctx.restoreGState()
    }

    static func filmGrain(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        let step = f.step
        let dx: CGFloat = (rnd(step, 1) - 0.5) * w * 0.004 * k
        let dy: CGFloat = (rnd(step, 2) - 0.5) * h * 0.003 * k
        draw(ctx, f.base, f.size, scale: 1.04 + 0.01 * sin(p), dx: dx, dy: dy)
        fill(ctx, f.size, red: 0.45, green: 0.28, blue: 0.10, alpha: 0.14)
        fill(ctx, f.size, red: 0, green: 0, blue: 0, alpha: 0.03 + 0.06 * k * rnd(step, 3))
        ctx.saveGState()
        let specks = Int(700 * k)
        for i in 0..<specks {
            let seed = step * 997 + i
            let x: CGFloat = rnd(seed, 4) * w
            let y: CGFloat = rnd(seed, 5) * h
            let s: CGFloat = (1 + rnd(seed, 6) * 2) * u
            let a: CGFloat = 0.06 + 0.16 * rnd(seed, 7)
            let light: CGFloat = i % 2 == 0 ? 1 : 0
            ctx.setFillColor(CGColor(red: light, green: light, blue: light, alpha: a))
            ctx.fill(CGRect(x: x, y: y, width: s, height: s))
        }
        if rnd(step, 8) > 0.8 {
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.25))
            ctx.fill(CGRect(x: rnd(step, 9) * w, y: 0, width: 1.2 * u, height: h))
        }
        ctx.restoreGState()
        vignette(ctx, f.size, strength: 0.45)
    }

    static func neonPulse(_ ctx: CGContext, _ f: CanvasFrame) {
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        draw(ctx, f.base, f.size, scale: 1.03 + 0.02 * sin(p))
        fill(ctx, f.size, red: 0, green: 0, blue: 0, alpha: 0.22)
        let hue = CGFloat(f.t)   // one full color cycle per loop
        let c1 = NSColor(hue: hue, saturation: 0.9, brightness: 1, alpha: 1).cgColor
        let c2 = NSColor(hue: (hue + 0.5).truncatingRemainder(dividingBy: 1), saturation: 0.9, brightness: 1, alpha: 1).cgColor
        let pulse: CGFloat = 0.55 + 0.35 * sin(p * 2)
        // Colored light from the top and the bottom.
        for (color, from, to) in [(c1, h, h * 0.55), (c2, 0, h * 0.45)] as [(CGColor, CGFloat, CGFloat)] {
            guard let start = color.copy(alpha: 0.45 * pulse), let end = color.copy(alpha: 0),
                  let gradient = CGGradient(colorsSpace: rgb, colors: [start, end] as CFArray, locations: [0, 1])
            else { continue }
            ctx.saveGState()
            ctx.setBlendMode(.screen)
            ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: from), end: CGPoint(x: 0, y: to), options: [])
            ctx.restoreGState()
        }
        // The neon frame.
        let rings: [(CGFloat, CGFloat, CGFloat)] = [(18 * u, 6 * u, 1.0), (38 * u, 3 * u, 0.6)]
        for (inset, lineWidth, strength) in rings {
            ctx.saveGState()
            let glowColor = c1.copy(alpha: 0.9) ?? c1
            ctx.setShadow(offset: .zero, blur: 40 * u * pulse, color: glowColor)
            ctx.setStrokeColor(c1.copy(alpha: pulse * strength) ?? c1)
            ctx.setLineWidth(lineWidth)
            let rect = CGRect(x: inset, y: inset, width: w - inset * 2, height: h - inset * 2)
            ctx.addPath(CGPath(roundedRect: rect, cornerWidth: 60 * u, cornerHeight: 60 * u, transform: nil))
            ctx.strokePath()
            ctx.restoreGState()
        }
    }

    static func sparkle(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        draw(ctx, f.base, f.size, scale: 1 + 0.06 * k * (0.5 - 0.5 * cos(p)))
        fill(ctx, f.size, red: 0, green: 0, blue: 0, alpha: 0.12)
        ctx.saveGState()
        let count = Int(60 * k)
        for i in 0..<count {
            let laps = CGFloat(1 + Int(rnd(i, 1) * 2))   // 1 or 2 trips down per loop
            let phase: CGFloat = rnd(i, 2) * 2 * CGFloat.pi
            let lap: CGFloat = (rnd(i, 3) + CGFloat(f.t) * laps).truncatingRemainder(dividingBy: 1)
            let y: CGFloat = h - lap * (h + 60 * u) + 30 * u
            let x: CGFloat = rnd(i, 4) * w + sin(p * laps + phase) * 18 * u
            let r: CGFloat = (1.5 + rnd(i, 5) * 4.5) * u
            let twinkle: CGFloat = 0.55 + 0.45 * sin(p * 2 * laps + phase)
            ctx.setShadow(offset: .zero, blur: r * 3, color: CGColor(red: 1, green: 1, blue: 1, alpha: 0.9))
            ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.85 * twinkle))
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
            if r > 4.5 * u {
                ctx.fill(CGRect(x: x - r * 2.2, y: y - 0.5 * u, width: r * 4.4, height: u))
                ctx.fill(CGRect(x: x - 0.5 * u, y: y - r * 2.2, width: u, height: r * 4.4))
            }
        }
        ctx.restoreGState()
    }

    static func lightLeak(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let p = CGFloat(f.t * 2 * Double.pi)
        draw(ctx, f.base, f.size, scale: 1.04)
        let a: CGFloat = min(0.75, 0.5 * k)
        let c1 = CGPoint(x: w * (0.5 + 0.45 * sin(p)), y: h * (0.70 + 0.15 * cos(p)))
        let c2 = CGPoint(x: w * (0.5 - 0.45 * sin(p)), y: h * (0.30 - 0.15 * cos(p)))
        glow(ctx, center: c1, radius: w * 1.0, color: CGColor(red: 1.0, green: 0.55, blue: 0.15, alpha: a))
        glow(ctx, center: c2, radius: w * 0.9, color: CGColor(red: 1.0, green: 0.20, blue: 0.50, alpha: a * 0.9))
        fill(ctx, f.size, red: 1, green: 0.9, blue: 0.7, alpha: 0.03 + 0.03 * sin(p * 2), blend: .screen)
    }

    static func vinylSpin(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        // Blurred backdrop.
        draw(ctx, f.blurred ?? f.base, f.size, scale: 1.25)
        fill(ctx, f.size, red: 0, green: 0, blue: 0, alpha: 0.38)
        // The record.
        let d: CGFloat = w * 0.82
        let center = CGPoint(x: w / 2, y: h / 2)
        let disc = CGRect(x: center.x - d / 2, y: center.y - d / 2, width: d, height: d)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -12 * u), blur: 50 * u,
                      color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.65))
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fillEllipse(in: disc)
        ctx.restoreGState()
        // The photo, turning once per loop (more or less, with the intensity).
        ctx.saveGState()
        ctx.addEllipse(in: disc)
        ctx.clip()
        ctx.translateBy(x: center.x, y: center.y)
        ctx.rotate(by: -p)
        let scale = d / w * (1.0 + 0.1 * k)
        ctx.scaleBy(x: scale, y: scale)
        ctx.draw(f.base, in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h))
        ctx.restoreGState()
        // Grooves.
        ctx.saveGState()
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.20))
        ctx.setLineWidth(1.5 * u)
        for i in 1...5 {
            let inset = d * 0.065 * CGFloat(i)
            ctx.strokeEllipse(in: disc.insetBy(dx: inset, dy: inset))
        }
        ctx.setStrokeColor(CGColor(red: 0, green: 0, blue: 0, alpha: 0.65))
        ctx.setLineWidth(6 * u)
        ctx.strokeEllipse(in: disc)
        ctx.restoreGState()
        // Center label and spindle.
        let labelR = d * 0.10
        ctx.setFillColor(CGColor(red: 0.07, green: 0.07, blue: 0.09, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center.x - labelR, y: center.y - labelR, width: labelR * 2, height: labelR * 2))
        ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.35))
        ctx.setLineWidth(2 * u)
        ctx.strokeEllipse(in: CGRect(x: center.x - labelR * 0.75, y: center.y - labelR * 0.75,
                                     width: labelR * 1.5, height: labelR * 1.5))
        let hole = d * 0.022
        ctx.setFillColor(CGColor(red: 0, green: 0, blue: 0, alpha: 1))
        ctx.fillEllipse(in: CGRect(x: center.x - hole, y: center.y - hole, width: hole * 2, height: hole * 2))
        // A fixed glossy sheen across the record.
        ctx.saveGState()
        ctx.addEllipse(in: disc)
        ctx.clip()
        ctx.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.07))
        for start in [30.0, 210.0] {
            ctx.move(to: center)
            ctx.addArc(center: center, radius: d, startAngle: CGFloat(start) * .pi / 180,
                       endAngle: CGFloat(start + 22) * .pi / 180, clockwise: false)
            ctx.closePath()
            ctx.fillPath()
        }
        ctx.restoreGState()
    }

    // MARK: Intense / metal styles

    static func flyingSparks(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        draw(ctx, f.base, f.size, scale: 1.05 + 0.03 * sin(p))
        fill(ctx, f.size, red: 0.05, green: 0, blue: 0, alpha: 0.45)
        // Glow where the sparks are born.
        glow(ctx, center: CGPoint(x: w / 2, y: 0), radius: w * 0.9,
             color: CGColor(red: 1, green: 0.45, blue: 0.05, alpha: 0.35 + 0.15 * sin(p * 3)))
        ctx.saveGState()
        ctx.setBlendMode(.plusLighter)
        ctx.setLineCap(.round)
        let count = Int(140 * k)
        for i in 0..<count {
            let laps = CGFloat(1 + Int(rnd(i, 1) * 2))
            let lap: CGFloat = (rnd(i, 2) + CGFloat(f.t) * laps).truncatingRemainder(dividingBy: 1)
            if lap < 0.03 { continue }
            let x0: CGFloat = w * (0.5 + (rnd(i, 3) - 0.5) * 0.7)
            let vx: CGFloat = (rnd(i, 4) - 0.5) * w * 1.1
            let vy: CGFloat = h * (0.55 + rnd(i, 5) * 0.9)
            func pos(_ l: CGFloat) -> CGPoint {
                CGPoint(x: x0 + vx * l, y: vy * l - vy * 1.3 * l * l)
            }
            let a = pos(lap)
            let b = pos(lap - 0.03)
            let fade: CGFloat = pow(1 - lap, 0.7)
            let heat: CGFloat = 1 - lap
            ctx.setStrokeColor(CGColor(red: 1, green: 0.35 + 0.6 * heat, blue: 0.1 + 0.5 * heat * heat, alpha: fade))
            ctx.setLineWidth((1.5 + rnd(i, 6) * 3.5) * u * (0.4 + fade))
            ctx.setShadow(offset: .zero, blur: 10 * u, color: CGColor(red: 1, green: 0.5, blue: 0.1, alpha: fade))
            ctx.move(to: b)
            ctx.addLine(to: a)
            ctx.strokePath()
        }
        ctx.restoreGState()
        vignette(ctx, f.size, strength: 0.5)
    }

    static func hellfire(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        draw(ctx, f.base, f.size, scale: 1.04 + 0.03 * k * (0.5 - 0.5 * cos(p)))
        fill(ctx, f.size, red: 0.15, green: 0, blue: 0, alpha: 0.35, blend: .multiply)
        // Wall of fire: overlapping flickering glows along the bottom.
        let flames = 14
        for i in 0..<flames {
            let x: CGFloat = w * (CGFloat(i) + 0.5) / CGFloat(flames)
            let flick: CGFloat = 0.6 + 0.4 * sin(p * CGFloat(2 + i % 3) + CGFloat(i) * 1.7)
            let r: CGFloat = w * (0.22 + 0.12 * flick) * (0.8 + 0.4 * k)
            glow(ctx, center: CGPoint(x: x, y: h * 0.02 * flick), radius: r * 2.2,
                 color: CGColor(red: 1, green: 0.30, blue: 0.02, alpha: 0.55 * flick))
            glow(ctx, center: CGPoint(x: x, y: 0), radius: r,
                 color: CGColor(red: 1, green: 0.85, blue: 0.3, alpha: 0.5 * flick))
        }
        // Embers.
        ctx.saveGState()
        ctx.setBlendMode(.plusLighter)
        let count = Int(90 * k)
        for i in 0..<count {
            let laps = CGFloat(1 + Int(rnd(i, 1) * 2))
            let lap: CGFloat = (rnd(i, 2) + CGFloat(f.t) * laps).truncatingRemainder(dividingBy: 1)
            let x: CGFloat = rnd(i, 3) * w + sin(p * laps * 2 + CGFloat(i)) * 40 * u * lap
            let y: CGFloat = lap * h * 1.05
            let r: CGFloat = (1.5 + rnd(i, 4) * 4) * u * (1 - lap * 0.6)
            let a: CGFloat = (1 - lap) * (0.6 + 0.4 * sin(p * 4 * laps + CGFloat(i)))
            ctx.setShadow(offset: .zero, blur: r * 4, color: CGColor(red: 1, green: 0.5, blue: 0.1, alpha: a))
            ctx.setFillColor(CGColor(red: 1, green: 0.55 + 0.4 * (1 - lap), blue: 0.15, alpha: max(0, a)))
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        ctx.restoreGState()
        vignette(ctx, f.size, strength: 0.55)
    }

    static func lightning(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        let flash: CGFloat = pow(max(0, sin(p * 2 - 0.4)), 18)   // two strikes per loop
        let strike = Int(f.t * 2 + 0.2)
        draw(ctx, f.base, f.size, scale: 1.04 + 0.02 * flash)
        fill(ctx, f.size, red: 0.02, green: 0.03, blue: 0.10, alpha: 0.55 * (1 - flash))
        fill(ctx, f.size, red: 0.55, green: 0.65, blue: 1, alpha: 0.12, blend: .screen)
        if flash > 0.12 {
            for b in 0..<3 {
                let seed = strike * 31 + b * 7
                var x: CGFloat = w * (0.15 + rnd(seed, 1) * 0.7)
                var y: CGFloat = h
                let path = CGMutablePath()
                path.move(to: CGPoint(x: x, y: y))
                var branch: [CGPoint] = []
                var n = 0
                while y > h * 0.1 {
                    y -= (40 + rnd(seed + n, 2) * 80) * u
                    x += (rnd(seed + n, 3) - 0.5) * 150 * u
                    path.addLine(to: CGPoint(x: x, y: y))
                    if n == 4 { branch.append(CGPoint(x: x, y: y)) }
                    n += 1
                }
                if let start = branch.first {
                    var bx = start.x
                    var by = start.y
                    path.move(to: start)
                    for m in 0..<5 {
                        by -= (30 + rnd(seed + m, 4) * 50) * u
                        bx += (rnd(seed + m, 5) - 0.2) * 130 * u
                        path.addLine(to: CGPoint(x: bx, y: by))
                    }
                }
                ctx.saveGState()
                ctx.setBlendMode(.plusLighter)
                ctx.setLineJoin(.round)
                ctx.setShadow(offset: .zero, blur: 40 * u, color: CGColor(red: 0.6, green: 0.7, blue: 1, alpha: 1))
                ctx.setStrokeColor(CGColor(red: 0.7, green: 0.8, blue: 1, alpha: flash))
                ctx.setLineWidth(10 * u)
                ctx.addPath(path); ctx.strokePath()
                ctx.setShadow(offset: .zero, blur: 0, color: nil)
                ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: flash))
                ctx.setLineWidth(3.5 * u)
                ctx.addPath(path); ctx.strokePath()
                ctx.restoreGState()
            }
        }
        fill(ctx, f.size, red: 1, green: 1, blue: 1, alpha: 0.55 * k * flash, blend: .screen)
    }

    static func shockwave(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let hits: CGFloat = 3
        let phase: CGFloat = (CGFloat(f.t) * hits).truncatingRemainder(dividingBy: 1)   // 0 at each hit
        let punch: CGFloat = pow(1 - phase, 4)
        let step = f.step
        let sx: CGFloat = (rnd(step, 1) - 0.5) * w * 0.03 * k * punch
        let sy: CGFloat = (rnd(step, 2) - 0.5) * h * 0.02 * k * punch
        draw(ctx, f.base, f.size, scale: 1.04 + 0.08 * k * punch, dx: sx, dy: sy)
        let center = CGPoint(x: w / 2, y: h / 2)
        let diag = hypot(w, h)
        ctx.saveGState()
        ctx.setBlendMode(.plusLighter)
        for ring in 0..<3 {
            let q: CGFloat = phase * 0.8 + CGFloat(ring) * 0.0
            let r: CGFloat = (phase + CGFloat(ring) * 0.12).truncatingRemainder(dividingBy: 1.0) * diag * 0.6
            if ring > 0 && phase < CGFloat(ring) * 0.12 { continue }
            let a: CGFloat = max(0, 1 - (r / (diag * 0.6))) * (1 - CGFloat(ring) * 0.3)
            _ = q
            ctx.setShadow(offset: .zero, blur: 30 * u, color: CGColor(red: 0.4, green: 0.8, blue: 1, alpha: a))
            ctx.setStrokeColor(CGColor(red: 0.8, green: 0.95, blue: 1, alpha: a))
            ctx.setLineWidth((16 - CGFloat(ring) * 4) * u * (0.5 + a))
            ctx.strokeEllipse(in: CGRect(x: center.x - r, y: center.y - r, width: r * 2, height: r * 2))
        }
        ctx.restoreGState()
        fill(ctx, f.size, red: 1, green: 1, blue: 1, alpha: 0.25 * k * punch * punch, blend: .screen)
        vignette(ctx, f.size, strength: 0.35 + 0.3 * punch)
    }

    static func strobe(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let p = CGFloat(f.t * 2 * Double.pi)
        let hit: CGFloat = pow(max(0, sin(p * 4)), 10)   // four hits per loop
        draw(ctx, f.base, f.size, scale: 1.03 + 0.03 * hit)
        fill(ctx, f.size, red: 0, green: 0, blue: 0, alpha: 0.5 * (1 - hit))
        fill(ctx, f.size, red: 1, green: 1, blue: 1, alpha: min(0.85, 0.7 * k) * hit, blend: .screen)
        vignette(ctx, f.size, strength: 0.4)
    }

    static func earthquake(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        let surge: CGFloat = 0.5 + 0.5 * sin(p * 2)
        let amp: CGFloat = (0.6 + 0.8 * surge) * k
        let dx: CGFloat = (sin(p * 29) + 0.6 * sin(p * 43)) * w * 0.012 * amp
        let dy: CGFloat = (sin(p * 37) + 0.6 * sin(p * 23)) * h * 0.008 * amp
        draw(ctx, f.base, f.size, scale: 1.10, dx: dx, dy: dy)
        draw(ctx, f.base, f.size, scale: 1.10, dx: -dx * 1.6, dy: -dy * 1.6, alpha: 0.30, blend: .screen)
        fill(ctx, f.size, red: 0.1, green: 0.07, blue: 0.04, alpha: 0.30)
        // Falling dust.
        ctx.saveGState()
        for i in 0..<Int(120 * k) {
            let lap: CGFloat = (rnd(i, 1) + CGFloat(f.t) * CGFloat(1 + i % 2)).truncatingRemainder(dividingBy: 1)
            let x: CGFloat = rnd(i, 2) * w
            let y: CGFloat = h - lap * h * 1.05
            let r: CGFloat = (1 + rnd(i, 3) * 3) * u
            ctx.setFillColor(CGColor(red: 0.8, green: 0.7, blue: 0.55, alpha: 0.35 * (1 - lap)))
            ctx.fillEllipse(in: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2))
        }
        ctx.restoreGState()
        vignette(ctx, f.size, strength: 0.55)
    }

    static func laserShow(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        draw(ctx, f.base, f.size, scale: 1.04)
        fill(ctx, f.size, red: 0, green: 0, blue: 0.03, alpha: 0.55)
        let colors: [CGColor] = [CGColor(red: 1, green: 0.1, blue: 0.2, alpha: 1),
                                 CGColor(red: 0.1, green: 1, blue: 0.4, alpha: 1),
                                 CGColor(red: 1, green: 0.1, blue: 0.9, alpha: 1)]
        ctx.saveGState()
        ctx.setBlendMode(.plusLighter)
        ctx.setLineCap(.round)
        let beams = Int(8 * min(k, 1.5))
        for i in 0..<beams {
            let originX: CGFloat = w * (CGFloat(i % 4) + 0.5) / 4
            let fromBottom = i % 2 == 0
            let origin = CGPoint(x: originX, y: fromBottom ? 0 : h)
            let base: CGFloat = fromBottom ? CGFloat.pi / 2 : -CGFloat.pi / 2
            let angle: CGFloat = base + sin(p * CGFloat(1 + i % 3) + CGFloat(i) * 1.3) * 0.75
            let end = CGPoint(x: origin.x + cos(angle) * h * 2, y: origin.y + sin(angle) * h * 2)
            let color = colors[i % 3]
            ctx.setShadow(offset: .zero, blur: 28 * u, color: color)
            ctx.setStrokeColor(color.copy(alpha: 0.85) ?? color)
            ctx.setLineWidth(6 * u)
            ctx.move(to: origin); ctx.addLine(to: end); ctx.strokePath()
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setStrokeColor(CGColor(red: 1, green: 1, blue: 1, alpha: 0.8))
            ctx.setLineWidth(2 * u)
            ctx.move(to: origin); ctx.addLine(to: end); ctx.strokePath()
        }
        ctx.restoreGState()
        vignette(ctx, f.size, strength: 0.4)
    }

    static func bloodRed(_ ctx: CGContext, _ f: CanvasFrame) {
        let k = CGFloat(f.intensity)
        let w = f.size.width
        let h = f.size.height
        let u = w / 1080
        let p = CGFloat(f.t * 2 * Double.pi)
        let beat: CGFloat = pow(max(0, sin(p * 2)), 8)
        draw(ctx, f.base, f.size, scale: 1.05 + 0.04 * k * beat)
        fill(ctx, f.size, red: 0.75, green: 0, blue: 0.03, alpha: 0.45, blend: .multiply)
        fill(ctx, f.size, red: 0.9, green: 0, blue: 0.05, alpha: 0.18 + 0.15 * beat, blend: .screen)
        // Drips running down from the top edge.
        ctx.saveGState()
        ctx.setLineCap(.round)
        for i in 0..<Int(16 * k) {
            let x: CGFloat = w * (CGFloat(i) + 0.3 + rnd(i, 1) * 0.4) / CGFloat(max(1, Int(16 * k)))
            let lap: CGFloat = (rnd(i, 2) + CGFloat(f.t)).truncatingRemainder(dividingBy: 1)
            let length: CGFloat = lap * h * (0.15 + 0.35 * rnd(i, 3))
            let fade: CGFloat = 1 - pow(lap, 3)
            ctx.setStrokeColor(CGColor(red: 0.55, green: 0, blue: 0.02, alpha: 0.9 * fade))
            ctx.setLineWidth((5 + rnd(i, 4) * 9) * u)
            ctx.move(to: CGPoint(x: x, y: h)); ctx.addLine(to: CGPoint(x: x, y: h - length)); ctx.strokePath()
            ctx.setFillColor(CGColor(red: 0.6, green: 0, blue: 0.02, alpha: 0.9 * fade))
            let r: CGFloat = (7 + rnd(i, 4) * 6) * u
            ctx.fillEllipse(in: CGRect(x: x - r, y: h - length - r, width: r * 2, height: r * 2))
        }
        ctx.restoreGState()
        vignette(ctx, f.size, strength: 0.6 + 0.25 * beat)
    }
}
