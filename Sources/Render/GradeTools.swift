import CoreImage
import Document
import Foundation
import simd

/// Color grading: a Grade becomes a cube of colors, and a cube is one Core Image filter.
package enum GradeTools {
    typealias V = SIMD3<Float>
    static let points = 33

    // MARK: Math

    static let weights = V(0.2126, 0.7152, 0.0722)
    static func toLinear(_ x: Float) -> Float { x <= 0.04045 ? x / 12.92 : powf((x + 0.055) / 1.055, 2.4) }
    static func toEncoded(_ x: Float) -> Float { x <= 0.0031308 ? x * 12.92 : 1.055 * powf(x, 1 / 2.4) - 0.055 }
    static func linear(_ c: V) -> V { V(toLinear(c.x), toLinear(c.y), toLinear(c.z)) }
    static func encoded(_ c: V) -> V { V(toEncoded(max(c.x, 0)), toEncoded(max(c.y, 0)), toEncoded(max(c.z, 0))) }
    static func luma(_ c: V) -> Float { simd_dot(c, weights) }
    static func smooth(_ a: Float, _ b: Float, _ x: Float) -> Float { let t = min(max((x - a) / (b - a), 0), 1); return t * t * (3 - 2 * t) }
    static func mix(_ a: Float, _ b: Float, _ t: Float) -> Float { a + (b - a) * t }
    static func clamp(_ c: V) -> V { simd_clamp(c, V(repeating: 0), V(repeating: 1)) }

    /// CIE Lab, D65.
    static func lab(_ enc: V) -> V {
        let c = linear(clamp(enc))
        let x = (0.4124564 * c.x + 0.3575761 * c.y + 0.1804375 * c.z) / 0.95047, y = 0.2126729 * c.x + 0.7151522 * c.y + 0.0721750 * c.z
        let z = (0.0193339 * c.x + 0.1191920 * c.y + 0.9503041 * c.z) / 1.08883
        func f(_ t: Float) -> Float { t > 0.008856 ? cbrtf(t) : 7.787 * t + 16 / 116 }
        let fx = f(x), fy = f(y), fz = f(z)
        return V(116 * fy - 16, 500 * (fx - fy), 200 * (fy - fz))
    }

    /// Unclamped sRGB.
    static func fromLab(_ l: V) -> V {
        let fy = (l.x + 16) / 116, fx = fy + l.y / 500, fz = fy - l.z / 200
        func inv(_ f: Float) -> Float { f * f * f > 0.008856 ? f * f * f : (f - 16 / 116) / 7.787 }
        let x = inv(fx) * 0.95047, y = inv(fy), z = inv(fz) * 1.08883
        let r = 3.2404542 * x - 1.5371385 * y - 0.4985314 * z, g = -0.9692660 * x + 1.8760108 * y + 0.0415560 * z, b = 0.0556434 * x - 0.2040259 * y + 1.0572252 * z
        return V(toEncoded(r), toEncoded(g), toEncoded(b))
    }

    static func inGamut(_ c: V) -> Bool { c.x >= -0.002 && c.y >= -0.002 && c.z >= -0.002 && c.x <= 1.002 && c.y <= 1.002 && c.z <= 1.002 }

    /// Lab to sRGB. A color outside it loses chroma, not lightness or hue.
    static func fit(_ l: V) -> V {
        var c = fromLab(l)
        if inGamut(c) { return clamp(c) }
        var low: Float = 0, high: Float = 1
        for _ in 0..<10 {
            let mid = (low + high) / 2
            if inGamut(fromLab(V(l.x, l.y * mid, l.z * mid))) { low = mid } else { high = mid }
        }
        c = fromLab(V(l.x, l.y * low, l.z * low))
        return clamp(c)
    }

    /// 0 to 1: how much a color looks like skin, by hue, chroma and lightness.
    static func skin(_ lab: V) -> Float {
        let chroma = hypotf(lab.y, lab.z), hue = atan2f(lab.z, lab.y) * 180 / .pi
        let h = 1 - smooth(18, 34, abs(hue - 45)), c = smooth(6, 14, chroma) * (1 - smooth(45, 65, chroma)), l = smooth(25, 40, lab.x) * (1 - smooth(92, 99, lab.x))
        return h * c * l
    }

    /// Changes fade out in the deepest shadows and brightest lights, so black stays black.
    static func edges(_ l: Float) -> Float { smooth(0, 16, l) * (1 - 0.75 * smooth(86, 100, l)) }

    // MARK: Sliders and looks

    struct Tune {
        var exposure: Float = 0, contrast: Float = 0, highlights: Float = 0, shadows: Float = 0, warmth: Float = 0, tint: Float = 0, saturation: Float = 0
        var lift: Float = 0, mono = false
        var palette: (look: Grade.Look, strength: Float)?
        var isZero: Bool { exposure == 0 && contrast == 0 && highlights == 0 && shadows == 0 && warmth == 0 && tint == 0 && saturation == 0 && lift == 0 && !mono && palette == nil }

        init() {}
        init(_ g: Grade) {
            exposure = Float(g.exposure); contrast = Float(g.contrast); highlights = Float(g.highlights); shadows = Float(g.shadows)
            warmth = Float(g.warmth); tint = Float(g.tint); saturation = Float(g.saturation)
        }
    }

    /// What each palette does besides its colors.
    static func tune(_ look: Grade.Look) -> Tune {
        var t = Tune()
        func set(_ strength: Float, contrast: Float, saturation: Float, lift: Float = 0, exposure: Float = 0, highlights: Float = 0, shadows: Float = 0) {
            t.palette = (look, strength)
            t.contrast = contrast; t.saturation = saturation; t.lift = lift; t.exposure = exposure; t.highlights = highlights; t.shadows = shadows
        }
        switch look {
        case .natural: set(0.10, contrast: 0.10, saturation: 0.06, highlights: -0.08)
        case .golden: set(0.34, contrast: 0.12, saturation: 0.10, lift: 0.01, exposure: 0.03)
        case .tealOrange: set(0.40, contrast: 0.25, saturation: 0.12, shadows: -0.05)
        case .moody: set(0.65, contrast: 0.30, saturation: -0.10, lift: 0.03, exposure: -0.18, highlights: -0.10)
        case .film: set(0.32, contrast: -0.10, saturation: -0.14, lift: 0.04, highlights: -0.12)
        case .pastel: set(0.40, contrast: -0.28, saturation: -0.18, lift: 0.07, exposure: 0.06)
        case .earth: set(0.55, contrast: 0.14, saturation: -0.04, lift: 0.02)
        case .noir: set(0, contrast: 0.32, saturation: 0, lift: 0.01, shadows: -0.08); t.mono = true
        }
        return t
    }

    /// The a and b of each palette's colors.
    static let chromas: [Grade.Look: [SIMD2<Float>]] = Dictionary(uniqueKeysWithValues: Grade.Look.allCases.map { look in
        (look, look.swatches.map { s in let l = lab(V(Float(s[0]), Float(s[1]), Float(s[2]))); return SIMD2(l.y, l.z) })
    })

    /// Darks lean to the dark colors, lights to the light ones, in Lab so lightness stays.
    static func toned(_ c: V, _ look: Grade.Look, _ strength: Float) -> V {
        guard strength > 0, let ab = chromas[look] else { return c }
        let l = lab(c), pos = min(max(l.x / 100, 0), 1) * 4, i = min(Int(pos), 3), f = pos - Float(i)
        let target = ab[i] + (ab[i + 1] - ab[i]) * f
        let k = strength * edges(l.x) * (1 - 0.7 * skin(l)) * (1 + 0.8 * abs(pos - 2) / 2)
        return fit(V(l.x, l.y + target.x * k, l.z + target.y * k))
    }

    static func contrast(_ x: Float, _ c: Float) -> Float {
        let p: Float = 0.46
        if c > 0 {
            let g = 1 + 0.75 * c
            return x < p ? p * powf(x / p, g) : 1 - (1 - p) * powf((1 - x) / (1 - p), g)
        }
        return c < 0 ? x - 1.3 * -c * x * (1 - x) * (x - p) : x
    }

    static func knee(_ x: Float) -> Float { x <= 0.8 ? x : 0.8 + 0.2 * tanhf((x - 0.8) / 0.2) }

    static func saturate(_ c: V, _ s: Float) -> V {
        let y = luma(c), d = c - V(repeating: y), top = max(c.x, max(c.y, c.z)), bottom = min(c.x, min(c.y, c.z))
        var f = s > 0 ? 1 + 0.75 * s * (1 - 0.6 * (top > 0 ? (top - bottom) / top : 0)) : 1 + s
        for i in 0..<3 {
            if d[i] > 1e-6 { f = min(f, max((1 - y) / d[i], 1)) } else if d[i] < -1e-6 { f = min(f, max(y / -d[i], 1)) }
        }
        return clamp(V(repeating: y) + d * max(f, 0))
    }

    /// One color through the sliders, in this order: exposure, highlights and shadows, contrast, palette, warmth and tint, saturation.
    static func run(_ input: V, _ t: Tune) -> V {
        if t.isZero { return input }
        var lin = linear(clamp(input))
        if t.exposure != 0 {
            let gain = exp2f(1.5 * t.exposure)
            lin *= gain
            // More light rolls off toward white, which stays white.
            if gain > 1 { lin = lin * (V(repeating: 1) + lin / (gain * gain)) / (V(repeating: 1) + lin) }
        }
        if t.highlights != 0 || t.shadows != 0 {
            let ye = toEncoded(min(luma(lin), 1))
            lin *= exp2f(0.6 * t.highlights * smooth(0.45, 1, ye) + t.shadows * (1 - smooth(0, 0.55, ye)))
        }
        var c = encoded(lin)
        let w = min(max(t.highlights, 0), 1)
        if w > 0 { c = V(Self.mix(c.x, knee(c.x), w), Self.mix(c.y, knee(c.y), w), Self.mix(c.z, knee(c.z), w)) }
        c = clamp(c)
        if t.lift > 0 { c = c * (1 - t.lift) + V(repeating: t.lift) }
        if t.contrast != 0 { c = V(contrast(c.x, t.contrast), contrast(c.y, t.contrast), contrast(c.z, t.contrast)) }
        if let p = t.palette { c = toned(c, p.look, p.strength) }
        if t.warmth != 0 || t.tint != 0 {
            let l = linear(c), gain = V(exp2f(0.4 * t.warmth), exp2f(-0.22 * t.tint), exp2f(-0.4 * t.warmth))
            let after = luma(l * gain)
            let keep: Float = after > 0 ? luma(l) / after : 1
            var o = l * gain * keep
            let m = max(o.x, max(o.y, o.z))
            if m > 1 { o /= m }
            c = encoded(o)
        }
        if t.saturation != 0 { c = saturate(c, t.saturation) }
        if t.mono { c = V(repeating: toEncoded(luma(linear(c)))) }
        return clamp(c)
    }

    /// The whole grade for one color: LUT, then palette, then sliders. A missing LUT is left out.
    struct Pipeline {
        let lut: CubeLUT?
        let look: Tune?
        let sliders: Tune
        let intensity: Float

        init(_ g: Grade, sliders on: Bool = true) {
            lut = g.lut.flatMap { LUTs.load($0) }
            look = g.look.map { GradeTools.tune($0) }
            sliders = on ? Tune(g) : Tune()
            intensity = Float(min(max(g.intensity, 0), 1))
        }

        func callAsFunction(_ input: V) -> V {
            var c = clamp(input)
            if let lut { c = Self.blend(c, clamp(lut.sample(c)), intensity) }
            if let look { c = Self.blend(c, run(c, look), intensity) }
            return run(c, sliders)
        }

        static func blend(_ a: V, _ b: V, _ t: Float) -> V { a + (b - a) * t }
    }

    // MARK: Cubes

    private static let lock = NSLock()
    private static var cached: [(key: String, data: Data)] = []

    static func key(_ g: Grade) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return String(decoding: (try? encoder.encode(g)) ?? Data(), as: UTF8.self) + "|" + (g.lut.map { LUTs.stamp($0) } ?? "")
    }

    /// 33 points each way, red changing fastest, as RGBA floats, for CIColorCubeWithColorSpace. nil: changes nothing.
    package static func cube(_ g: Grade) -> Data? {
        guard !g.isNone else { return nil }
        let k = key(g)
        lock.lock()
        if let hit = cached.first(where: { $0.key == k }) { lock.unlock(); return hit.data }
        lock.unlock()
        let run = Pipeline(g), n = points
        var floats = [Float](repeating: 1, count: n * n * n * 4)
        var i = 0
        for b in 0..<n { for gr in 0..<n { for r in 0..<n {
            let o = run(V(Float(r), Float(gr), Float(b)) / Float(n - 1))
            floats[i] = o.x; floats[i + 1] = o.y; floats[i + 2] = o.z
            i += 4
        } } }
        let data = floats.withUnsafeBufferPointer { Data(buffer: $0) }
        lock.lock()
        cached = Array(([(k, data)] + cached.filter { $0.key != k }).prefix(8))
        lock.unlock()
        return data
    }

    package static func apply(_ g: Grade?, to image: CIImage) -> CIImage {
        guard let g, let data = cube(g) else { return image }
        return apply(cube: data, to: image)
    }

    static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func apply(cube data: Data, to image: CIImage) -> CIImage {
        image.applyingFilter("CIColorCubeWithColorSpace", parameters: ["inputCubeDimension": points, "inputCubeData": data, "inputColorSpace": space])
    }

    /// The grade as .cube text, for another program. Written with the look's own colors.
    package static func cubeText(_ g: Grade) -> String {
        let n = points, data = cube(g)
        var out = "TITLE \"Free the Cam\"\n"
        if let look = g.look { out += palette(look.swatches) }
        out += "LUT_3D_SIZE \(n)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        data?.withUnsafeBytes { raw in
            let f = raw.bindMemory(to: Float.self)
            for i in 0..<(n * n * n) { out += String(format: "%.6f %.6f %.6f\n", f[i * 4], f[i * 4 + 1], f[i * 4 + 2]) }
        }
        if data == nil { out += text { $0 } }
        return out
    }

    static func palette(_ colors: [[Double]]) -> String {
        "# PALETTE " + colors.prefix(5).flatMap { $0.prefix(3) }.map { String(format: "%.4f", min(max($0, 0), 1)) }.joined(separator: " ") + "\n"
    }

    /// Rows for a function of one color.
    static func text(_ f: (V) -> V) -> String {
        let n = points
        var out = ""
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let o = clamp(f(V(Float(r), Float(g), Float(b)) / Float(n - 1)))
            out += String(format: "%.6f %.6f %.6f\n", o.x, o.y, o.z)
        } } }
        return out
    }

    // MARK: Pictures

    /// A small copy, as sRGB.
    static func pixels(_ image: CGImage, width: Int = 160) -> [V] {
        let w = min(width, max(image.width, 1)), h = max(1, Int((Double(image.height) * Double(w) / Double(max(image.width, 1))).rounded()))
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        guard let context = CGContext(data: &bytes, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return [] }
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return (0..<(w * h)).map { V(Float(bytes[$0 * 4]), Float(bytes[$0 * 4 + 1]), Float(bytes[$0 * 4 + 2])) / 255 }
    }

    static func percentile(_ sorted: [Float], _ p: Float) -> Float { sorted.isEmpty ? 0 : sorted[min(sorted.count - 1, Int(p * Float(sorted.count - 1) + 0.5))] }

    struct Stats {
        var p2: Float, p10: Float, median: Float, p90: Float, p98: Float, clipped: Float
        var a: Float, b: Float, chroma: Float
        /// The cast of what should be neutral. nil: too little of it.
        var cast: SIMD2<Float>?

        init(_ px: [V]) {
            let y = px.map(luma).sorted()
            p2 = percentile(y, 0.02); p10 = percentile(y, 0.10); median = percentile(y, 0.5); p90 = percentile(y, 0.90); p98 = percentile(y, 0.98)
            clipped = Float(y.filter { $0 > 0.985 }.count) / Float(max(y.count, 1))
            var sa: Float = 0, sb: Float = 0, m: Float = 0
            var wa: Float = 0, wb: Float = 0, wn: Float = 0
            for c in px {
                let l = lab(c), chroma = hypotf(l.y, l.z)
                if l.x >= 15 && l.x <= 90 { sa += l.y; sb += l.z; m += 1 }
                if l.x >= 20 && l.x <= 85 && chroma < 35 && skin(l) < 0.3 {
                    let w = 1 / (1 + (chroma / 12) * (chroma / 12))
                    wa += w * l.y; wb += w * l.z; wn += w
                }
            }
            a = m > 0 ? sa / m : 0; b = m > 0 ? sb / m : 0
            // How colorful, around the color it leans to: a cast is not color.
            var spread: Float = 0
            for c in px { let l = lab(c); if l.x >= 15 && l.x <= 90 { spread += hypotf(l.y - a, l.z - b) } }
            chroma = m > 0 ? spread / m : 0
            cast = wn >= 0.02 * Float(px.count) && wn > 0 ? SIMD2(wa / wn, wb / wn) : nil
        }
    }

    static func shrink(_ x: Float, _ dead: Float) -> Float { x > 0 ? max(0, x - dead) : min(0, x + dead) }
    static func limit(_ x: Float, _ m: Float) -> Float { min(max(x, -m), m) }

    /// Sets exposure, contrast, shadows, highlights, warmth and tint from the picture as it looks with the grade's LUT and look. A good picture is left nearly alone.
    package static func auto(_ image: CGImage, from g: Grade) -> Grade {
        var out = g
        out.exposure = 0; out.contrast = 0; out.highlights = 0; out.shadows = 0; out.warmth = 0; out.tint = 0
        let base = Pipeline(out), source = pixels(image).map { base($0) }
        guard source.count > 16 else { return out }
        var tune = Tune()
        func seen() -> [V] { source.map { run($0, tune) } }

        let first = Stats(source)
        let target = min(max(first.median, 0.40), 0.56)
        var stops = log2f(toLinear(target) / toLinear(max(first.median, 0.01))) * 0.85
        if stops > 0 { stops = max(0, min(stops, log2f(1.4 / max(toLinear(first.p98), 0.01)))) }
        tune.exposure = limit(stops / 1.5, 1)

        let second = Stats(seen())
        tune.contrast = min(max(shrink(0.80 - (second.p98 - second.p2), 0.08) * 1.2, -0.15), 0.35)

        let third = Stats(seen())
        tune.shadows = min(max(shrink(0.38 - third.median, 0.02) * 2.5, 0), 0.5)
        tune.highlights = -min(max((third.clipped - 0.03) * 6, 0), 0.4)

        for _ in 0..<3 {
            guard let cast = Stats(seen()).cast else { break }
            let length = hypotf(cast.x, cast.y), s = length > 0 ? shrink(length, 2.5) / length : 0
            tune.warmth = limit(tune.warmth - cast.y * s / 18 * 0.9, 0.7)
            tune.tint = limit(tune.tint - cast.x * s / 22 * 0.9, 0.7)
        }
        out.exposure = Double(tune.exposure); out.contrast = Double(tune.contrast); out.shadows = Double(tune.shadows); out.highlights = Double(tune.highlights)
        out.warmth = Double(tune.warmth); out.tint = Double(tune.tint)
        return out
    }

    /// Sliders so `image` looks like `reference` in brightness, contrast, color cast and saturation. `reference` is already graded.
    package static func match(_ image: CGImage, with g: Grade, to reference: CGImage) -> Grade {
        var out = g
        out.exposure = 0; out.contrast = 0; out.highlights = 0; out.shadows = 0; out.warmth = 0; out.tint = 0; out.saturation = 0
        let base = Pipeline(out), source = pixels(image).map { base($0) }, goal = Stats(pixels(reference))
        guard source.count > 16 else { return out }
        var tune = Tune()
        for _ in 0..<6 {
            let now = Stats(source.map { run($0, tune) })
            tune.exposure = limit(tune.exposure + log2f(toLinear(max(goal.median, 0.01)) / toLinear(max(now.median, 0.01))) / 1.5 * 0.8, 1)
            tune.contrast = limit(tune.contrast + ((goal.p90 - goal.p10) - (now.p90 - now.p10)) * 1.5, 0.7)
            tune.warmth = limit(tune.warmth + (goal.b - now.b) / 18 * 0.8, 1)
            tune.tint = limit(tune.tint + (goal.a - now.a) / 22 * 0.8, 1)
            let ratio = now.chroma > 0.5 ? goal.chroma / now.chroma : 1
            tune.saturation = limit(tune.saturation + (min(max(ratio, 0.5), 2) - 1) * 0.8, 0.8)
        }
        out.exposure = Double(tune.exposure); out.contrast = Double(tune.contrast); out.warmth = Double(tune.warmth); out.tint = Double(tune.tint); out.saturation = Double(tune.saturation)
        return out
    }
}
