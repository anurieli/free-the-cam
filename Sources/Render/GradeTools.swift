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

    // MARK: Scene light

    /// The display curve, scene light to the screen's light: Narkowicz's filmic fit, a soft shoulder that reaches 1 at about 7.24.
    static func tone(_ s: Float) -> Float {
        let x = max(s, 0)
        return min(x * (2.51 * x + 0.03) / (x * (2.43 * x + 0.59) + 0.14), 1)
    }

    /// The screen's light, 0 to 1, back to scene light: the curve's quadratic, solved without losing digits.
    static func untone(_ y: Float) -> Float {
        let x = min(max(y, 0), 1), a = 2.43 * x - 2.51, b = 0.59 * x - 0.03, c = 0.14 * x, root = sqrtf(max(b * b - 4 * a * c, 0))
        if b > 0 { return (-b - root) / (2 * a) }
        return root - b > 0 ? 2 * c / (root - b) : 0
    }

    /// The brightest channel, rounded off where two are nearly equal so the curve has no crease where they cross. A grey gives its own level.
    static func peak(_ c: V) -> Float {
        let m = c.max()
        guard m > 0 else { return 0 }
        let w: Float = 0.05, k = w / (4 - w)
        func bump(_ x: Float) -> Float { let t = max(x / m - (1 - w), 0) / w; return t * t }
        return m * (1 + k * (bump(c.x) + bump(c.y) + bump(c.z) - 1)) / (1 + 2 * k)
    }

    /// Linear light on screen to scene light, and back. The curve works on the brightest channel and the others keep their ratio to it,
    /// so a bright warm lamp keeps its color in scene light instead of turning orange when it is made darker. A round trip gives the same color.
    static func scene(_ lin: V) -> V { let n = peak(lin); return n > 0 ? lin * (untone(n) / n) : .zero }
    static func display(_ s: V) -> V { let n = peak(s); return n > 0 ? encoded(s * (tone(n) / n)) : .zero }

    /// Mid grey, in stops of scene light: what shows as sRGB 0.46. Contrast turns around it.
    static let pivot = log2f(untone(toLinear(0.46)))

    static let toLMS = simd_float3x3(rows: [V(0.4122214708, 0.5363325363, 0.0514459929), V(0.2119034982, 0.6806995451, 0.1073969566), V(0.0883024619, 0.2817188376, 0.6299787005)])
    static let lmsToLab = simd_float3x3(rows: [V(0.2104542553, 0.7936177850, -0.0040720468), V(1.9779984951, -2.4285922050, 0.4505937099), V(0.0259040371, 0.7827717662, -0.8086757660)])
    static let labToLMS = lmsToLab.inverse, fromLMS = toLMS.inverse

    /// Oklab from linear light, and back.
    static func oklab(_ c: V) -> V { let m = toLMS * c; return lmsToLab * V(cbrtf(m.x), cbrtf(m.y), cbrtf(m.z)) }
    static func fromOklab(_ l: V) -> V { let m = labToLMS * l; return fromLMS * (m * m * m) }

    static let skinHue = SIMD2<Float>(cosf(52 * .pi / 180), sinf(52 * .pi / 180))

    /// 0 to 1: how much a color on screen looks like skin, by Oklab hue, chroma and lightness. Bright lights are not skin, so a warm lamp is left out.
    static func skinWeight(_ l: V) -> Float {
        let c = hypotf(l.y, l.z)
        guard c > 0.02 else { return 0 }
        let near = (l.y * skinHue.x + l.z * skinHue.y) / c
        return smooth(0.829, 0.961, near) * smooth(0.02, 0.04, c) * (1 - smooth(0.13, 0.19, c)) * smooth(0.25, 0.35, l.x) * (1 - smooth(0.70, 0.82, l.x))
    }

    /// Colors past the edge of sRGB lose chroma toward their own brightness, softly, so none clips into another hue.
    static func compress(_ s: V) -> V {
        let y = luma(s)
        guard y > 1e-7 else { return V(repeating: max(y, 0)) }
        let d = (y - s.min()) / y
        guard d > 0.9 else { return s }
        let e = 0.9 + 0.1 * tanhf((d - 0.9) / 0.1)
        return V(repeating: y) + (s - V(repeating: y)) * (e / d)
    }

    // MARK: Sliders and looks

    /// Hues near `degrees` in Oklab turn by `shift` degrees and get `saturation` times the chroma. A bell curve `width` degrees wide, so nothing has an edge.
    struct Band {
        let direction: SIMD2<Float>, sharp: Float, turn: Float, saturation: Float

        init(_ degrees: Float, _ width: Float, shift: Float = 0, saturation: Float = 1) {
            let r = degrees * .pi / 180, w = width * .pi / 180
            direction = SIMD2(cosf(r), sinf(r)); sharp = 2 / (w * w); turn = shift * .pi / 180; self.saturation = saturation
        }

        func weight(_ hue: SIMD2<Float>) -> Float { expf(sharp * (simd_dot(hue, direction) - 1)) }
    }

    /// A look, the way film stock and a print would make it: contrast in stops, chroma for skin and the rest, denser saturated colors, hues moved, a split tone, a black lift.
    struct Recipe {
        var exposure: Float = 0, contrast: Float = 1, lift: Float = 0
        var saturation: Float = 1, skin: Float = 1, density: Float = 0
        /// How much of its own color a near white loses, so the yellow edge of a blown-out lamp doesn't show as a ring when the look is cool.
        var whites: Float = 0
        var bands: [Band] = []
        /// Oklab a and b added to the shadows and the lights.
        var shadows = SIMD2<Float>.zero, lights = SIMD2<Float>.zero
        /// Black and white, from this mix of red, green and blue.
        var mix: V?
    }

    static func tint(_ degrees: Float, _ amount: Float) -> SIMD2<Float> { SIMD2(cosf(degrees * .pi / 180), sinf(degrees * .pi / 180)) * amount }

    struct Tune {
        var exposure: Float = 0, contrast: Float = 0, highlights: Float = 0, shadows: Float = 0, warmth: Float = 0, tint: Float = 0, saturation: Float = 0
        var recipe: Recipe?
        var isZero: Bool { exposure == 0 && contrast == 0 && highlights == 0 && shadows == 0 && warmth == 0 && tint == 0 && saturation == 0 && recipe == nil }

        init() {}
        init(_ g: Grade) {
            exposure = Float(g.exposure); contrast = Float(g.contrast); highlights = Float(g.highlights); shadows = Float(g.shadows)
            warmth = Float(g.warmth); tint = Float(g.tint); saturation = Float(g.saturation)
        }
    }

    /// Each look's recipe. Hues in Oklab: red 29, orange 55, yellow 110, green 142, cyan 195, blue 264, purple 310.
    static func tune(_ look: Grade.Look) -> Tune {
        var t = Tune(), r = Recipe()
        switch look {
        case .natural:
            r.contrast = 1.06; r.saturation = 1.04; r.density = 0.15
            r.bands = [Band(142, 30, shift: 4)]
        case .golden:
            t.warmth = 0.28
            r.exposure = 0.12; r.contrast = 0.96; r.lift = 0.002; r.saturation = 1.04; r.skin = 1.08; r.density = 0.2
            r.bands = [Band(105, 25, shift: -10), Band(142, 30, shift: -10, saturation: 0.9), Band(260, 35, saturation: 0.75)]
            r.shadows = tint(50, 0.012); r.lights = tint(55, 0.016)
        case .tealOrange:
            r.contrast = 1.14; r.skin = 1.03; r.density = 0.4
            r.bands = [Band(142, 30, shift: 28, saturation: 0.85), Band(264, 30, shift: -22), Band(200, 25, saturation: 1.15),
                       Band(105, 22, shift: -12), Band(25, 18, shift: 10), Band(320, 30, saturation: 0.6)]
            r.shadows = tint(215, 0.035); r.lights = tint(65, 0.015)
        case .moody:
            t.warmth = -0.06; t.highlights = -0.4
            r.exposure = -0.62; r.contrast = 1.0; r.saturation = 0.6; r.skin = 0.95; r.density = 0.3; r.whites = 0.85
            r.bands = [Band(142, 30, shift: 20, saturation: 0.6), Band(105, 25, shift: -18, saturation: 0.5), Band(70, 25, saturation: 0.6), Band(30, 20, saturation: 0.75)]
            r.shadows = tint(255, 0.03); r.lights = tint(258, 0.034)
        case .film:
            r.contrast = 1.14; r.lift = 0.004; r.saturation = 1.0; r.skin = 0.98; r.density = 1.0
            r.bands = [Band(140, 30, shift: 18, saturation: 0.95), Band(255, 25, shift: -8, saturation: 0.9), Band(100, 18, shift: -8)]
            r.shadows = tint(236, 0.01); r.lights = tint(70, 0.012)
        case .pastel:
            r.exposure = 0.25; r.contrast = 0.78; r.lift = 0.025; r.saturation = 0.72; r.skin = 0.92
            r.bands = [Band(310, 40, saturation: 1.1)]
            r.shadows = tint(300, 0.015); r.lights = tint(40, 0.01)
        case .earth:
            t.warmth = 0.12
            r.contrast = 1.05; r.lift = 0.003; r.saturation = 0.85; r.density = 0.5
            r.bands = [Band(142, 28, shift: -22, saturation: 0.8), Band(260, 35, shift: -5, saturation: 0.5), Band(200, 30, saturation: 0.6), Band(105, 22, shift: -6)]
            r.shadows = tint(60, 0.014); r.lights = tint(85, 0.012)
        case .noir:
            r.contrast = 1.3; r.lift = 0.003; r.mix = V(0.45, 0.45, 0.10)
        }
        t.recipe = r
        return t
    }

    /// The look on a color in scene light. `skin` is how much it was skin on screen: skin keeps its hue and gets its own chroma, and the lights are left to roll off. `bright` is its brightness on screen.
    static func look(_ s: V, _ r: Recipe, skin k: Float, bright: Float) -> V {
        var l = oklab(s), ab = SIMD2(l.y, l.z)
        let c = simd_length(ab), mids = 1 - smooth(0.6, 0.92, l.x), other = 1 - k
        var sat = mix(r.saturation, r.skin, k)
        if c > 1e-5, !r.bands.isEmpty {
            let hue = ab / c
            var turn: Float = 0
            for b in r.bands {
                let w = b.weight(hue)
                turn += b.turn * w
                sat *= 1 + (b.saturation - 1) * w * other
            }
            turn *= other * mids
            if turn != 0 { let cs = cosf(turn), sn = sinf(turn); ab = SIMD2(ab.x * cs - ab.y * sn, ab.x * sn + ab.y * cs) }
        }
        sat = 1 + (sat - 1) * (0.4 + 0.6 * mids)
        let white = r.whites * smooth(0.7, 0.97, bright)
        ab *= sat * (1 - white)
        // Saturated colors get denser, not brighter.
        l.x *= max(1 - r.density * c * sat * other * mids, 0.5)
        let shade = smooth(0, 0.15, l.x) * (1 - smooth(0.2, 0.62, l.x)), light = smooth(0.45, 0.75, l.x) * (1 - smooth(0.8, 1.2, l.x))
        ab += (r.shadows * shade + r.lights * light * (1 - 0.35 * white)) * (1 - 0.5 * k)
        return fromOklab(V(l.x, ab.x, ab.y))
    }

    /// Brightness times `gain`, hue kept. Darks that are lifted keep less of their color, or the faint cast of a black shirt turns into a blue one.
    static func brighten(_ s: V, _ y: Float, _ stops: Float, _ gain: Float) -> V {
        guard gain > 1 && stops < 0 else { return s * gain }
        let grey = V(repeating: y * gain)
        return grey + (s * gain - grey) * powf(gain, -0.6 * (1 - smooth(-1.5, 0, stops)))
    }

    /// Highlights turned down by `amount`, on a color in the screen's light, hue kept. It is done here and not in scene light, because there the last few levels
    /// below white are stops apart: a blown-out lamp came out as a grey patch in a white rim. Here everything near white comes down by the same step, so the lamp
    /// stays the brightest thing in the picture.
    static func soften(_ lin: V, _ amount: Float) -> V {
        let y = luma(lin), e = toEncoded(y)
        guard e > 0.55 else { return lin }
        return lin * (toLinear(e - 0.215 * amount * smooth(0.55, 0.95, e)) / y)
    }

    /// One color through the sliders, in this order: highlights turned down, then in scene light exposure, warmth and tint, highlights turned up and shadows, contrast, look, saturation. Then the display curve rolls the lights off.
    static func run(_ input: V, _ t: Tune) -> V {
        if t.isZero { return input }
        let enc = clamp(input), r = t.recipe, lin = linear(enc)
        var s = scene(t.highlights < 0 ? soften(lin, -t.highlights) : lin)
        let exposure = 1.5 * t.exposure + (r?.exposure ?? 0)
        if exposure != 0 { s *= exp2f(exposure) }
        if t.warmth != 0 || t.tint != 0 {
            let gain = V(exp2f(0.4 * t.warmth), exp2f(-0.22 * t.tint), exp2f(-0.4 * t.warmth)), after = luma(s * gain)
            s *= gain * (after > 0 ? luma(s) / after : 1)
        }
        if t.highlights > 0 || t.shadows != 0, luma(s) > 0 {
            let y = luma(s), stops = log2f(y) - pivot
            s = brighten(s, y, stops, exp2f(2 * max(t.highlights, 0) * smooth(0, 4, stops) + 1.5 * t.shadows * (1 - smooth(-3.5, 0.5, stops))))
        }
        // Contrast in stops around mid grey, on brightness only: hue and saturation stay.
        let k = (t.contrast >= 0 ? 1 + 0.5 * t.contrast : 1 + 0.4 * t.contrast) * (r?.contrast ?? 1)
        if k != 1, luma(s) > 0 {
            let y = luma(s), stops = log2f(y) - pivot
            s = brighten(s, y, stops, exp2f(stops * (k - 1)))
        }
        if let r { s = look(s, r, skin: skinWeight(oklab(lin)), bright: toEncoded(luma(lin))) }
        if t.saturation != 0, luma(s) > 0 {
            let y = luma(s)
            var l = oklab(s)
            // More of it goes to dull colors than to colors that are already strong, and less to the lights.
            let c = hypotf(l.y, l.z) / max(l.x, 0.1)
            let f = t.saturation > 0 ? 1 + 0.7 * t.saturation * (1 - 0.6 * smooth(0.06, 0.4, c)) * (1 - 0.5 * smooth(0.7, 1.2, l.x)) : 1 + t.saturation
            l.y *= f; l.z *= f
            s = fromOklab(l)
            let after = luma(s)
            if after > 0 { s *= y / after }
        }
        if r != nil || t.saturation != 0 { s = compress(s) }
        if let m = r?.mix { s = V(repeating: simd_dot(s, m)) }
        if let lift = r?.lift, lift > 0 { s += V(repeating: lift) }
        return clamp(display(s))
    }

    /// The whole grade for one color: LUT, then look, then sliders. A missing LUT is left out.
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
        // One slice of blue per core: a slider drag bakes up to 20 cubes a second.
        floats.withUnsafeMutableBufferPointer { out in
            let base = out.baseAddress!
            DispatchQueue.concurrentPerform(iterations: n) { b in
                var i = b * n * n * 4
                for gr in 0..<n { for r in 0..<n {
                    let o = run(V(Float(r), Float(gr), Float(b)) / Float(n - 1))
                    base[i] = o.x; base[i + 1] = o.y; base[i + 2] = o.z
                    i += 4
                } }
            }
        }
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

    /// Scene light of an sRGB grey: exposure works in it.
    static func light(_ x: Float) -> Float { untone(toLinear(x)) }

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
        var stops = log2f(light(target) / light(max(first.median, 0.01))) * 0.85
        // Not so far that the brightest parts go flat white.
        if stops > 0 { stops = max(0, min(stops, log2f(light(0.985) / light(max(first.p98, 0.01))))) }
        tune.exposure = limit(stops / 1.5, 1)

        let second = Stats(seen())
        tune.contrast = min(max(shrink(0.80 - (second.p98 - second.p2), 0.08) * 1.2, -0.15), 0.35)

        let third = Stats(seen())
        tune.shadows = min(max(shrink(0.38 - third.median, 0.02) * 2.5, 0), 0.5)
        tune.highlights = -min(max((third.clipped - 0.03) * 6, 0), 0.4)

        for _ in 0..<3 {
            guard let cast = Stats(seen()).cast else { break }
            let length = hypotf(cast.x, cast.y), s = length > 0 ? shrink(length, 2.5) / length : 0
            tune.warmth = limit(tune.warmth - cast.y * s / 12 * 0.9, 1)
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
            tune.exposure = limit(tune.exposure + log2f(light(max(goal.median, 0.01)) / light(max(now.median, 0.01))) / 1.5 * 0.8, 1)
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
