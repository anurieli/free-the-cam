import Accelerate
import CoreGraphics
import CoreImage
import Document
import Foundation
import simd

/// The picture math for rooms: the canvas sent to the model, lining its answer back up, the desk line and the light.
/// Rects are in pixels from the top left.
package enum RoomCanvas {
    package static let size = CGSize(width: 3840, height: 2160)
    /// The frame's top, as a fraction of the canvas height.
    static let top = 0.17
    /// The blurred-edge fill's sigma at 3840 wide.
    static let sigma = 90.0

    /// How the model's answer sits on the canvas: result pixel = rotate(canvas pixel * scale) + d, from the top left. `rotation` in degrees, clockwise on screen.
    package struct Fit: Equatable {
        package var scaleX, scaleY, dx, dy, rotation: Double

        package init(scaleX: Double, scaleY: Double, dx: Double, dy: Double, rotation: Double) {
            self.scaleX = scaleX
            self.scaleY = scaleY
            self.dx = dx
            self.dy = dy
            self.rotation = rotation
        }

        /// Canvas to result, from the top left.
        var transform: CGAffineTransform {
            let r = rotation * .pi / 180
            return CGAffineTransform(a: scaleX * cos(r), b: scaleX * sin(r), c: -scaleY * sin(r), d: scaleY * cos(r), tx: dx, ty: dy)
        }
    }

    // MARK: The canvas

    /// Where the camera goes: `size` of the canvas height, the camera's shape, centered left to right, its top 17% down.
    package static func place(camera: CGSize, size: RoomSize, in canvas: CGSize = RoomCanvas.size) -> CGRect {
        let shape = camera.width / max(camera.height, 1)
        var h = (canvas.height * size.height).rounded(), w = (h * shape).rounded()
        if w > canvas.width { w = canvas.width; h = (w / shape).rounded() }
        return CGRect(x: ((canvas.width - w) / 2).rounded(), y: (canvas.height * top).rounded(), width: w, height: h)
    }

    /// The frame at `place`, and around it the frame's own edges stretched outward and blurred. Never flat gray.
    /// Right at the frame the stretched edge shows as it is, so there is no seam, and it turns into the blur over a third of the blur's size.
    package static func canvas(frame: CGImage, place: CGRect, size: CGSize = RoomCanvas.size) -> CGImage {
        let full = CGRect(origin: .zero, size: size), box = flipped(place, height: size.height), s = sigma * size.width / 3840
        let photo = CIImage(cgImage: frame).transformed(by: CGAffineTransform(scaleX: box.width / CGFloat(frame.width), y: box.height / CGFloat(frame.height)).concatenating(CGAffineTransform(translationX: box.minX, y: box.minY)))
        let stretched = photo.clampedToExtent()
        // The stretched edge, opaque at the frame's edge and clear a little way out, over the blur.
        let near = CIImage(color: .white).cropped(to: box).applyingGaussianBlur(sigma: s / 3)
            .applyingFilter("CIColorMatrix", parameters: ["inputRVector": CIVector(x: 2, y: 0, z: 0, w: 0), "inputGVector": CIVector(x: 0, y: 2, z: 0, w: 0), "inputBVector": CIVector(x: 0, y: 0, z: 2, w: 0), "inputAVector": CIVector(x: 0, y: 0, z: 0, w: 2)])
            .applyingFilter("CIColorClamp")
        // Each made on its own and layered here: Core Image composited over the endless blur came back clear in places.
        let blurred = render(stretched.applyingGaussianBlur(sigma: s).cropped(to: full), full)
        let edge = render(stretched.applyingFilter("CISourceInCompositing", parameters: [kCIInputBackgroundImageKey: near]).cropped(to: full), full)
        return picture(size) { c in
            for layer in [blurred, edge] { if let layer { c.draw(layer, in: full) } }
            c.draw(frame, in: box)
        }
    }

    /// The room at `width`, with the frame's area filled from the room around it, heavily blurred, so no person shows.
    package static func withoutFrame(room: CGImage, place: CGRect, width: Int = 1920) -> CGImage {
        let k = CGFloat(width) / CGFloat(room.width)
        let size = CGSize(width: CGFloat(width), height: (CGFloat(room.height) * k).rounded()), full = CGRect(origin: .zero, size: size)
        let hole = flipped(CGRect(x: place.minX * k, y: place.minY * k, width: place.width * k, height: place.height * k), height: size.height)
        let scaled = picture(size) { $0.draw(room, in: full) }
        // The room with the hole clear. Blurred, each pixel is the room near it times how much room was near it; divided by that, the hole gets only the room around it.
        let outside = CIImage(cgImage: picture(size) { c in
            c.draw(scaled, in: full)
            c.clear(hole)
        })
        func blurred(_ fraction: Double) -> CIImage { outside.clampedToExtent().applyingGaussianBlur(sigma: fraction * Double(width)).cropped(to: full) }
        let base = render(blurred(0.12).unpremultiplyingAlpha().settingAlphaOne(in: full), full)
        // Smaller blurs on top, still clear deep in the hole, so the fill meets the room at the hole's edge and smooths out inward. Layered here, each made on its own.
        let layers = [0.04, 0.012, 0.004].map { render(blurred($0), full) }
        return picture(size) { c in
            c.draw(scaled, in: full)
            c.clip(to: hole)
            for layer in [base] + layers { if let layer { c.draw(layer, in: full) } }
        }
    }

    // MARK: Lining up

    /// Where the canvas is in the model's answer, from the frame area, where both hold the same picture. nil: it isn't found.
    package static func register(canvas: CGImage, result: CGImage, place: CGRect) -> Fit? {
        let wa = min(canvas.width, 1920), f = Double(wa) / Double(canvas.width), ha = Int((Double(canvas.height) * f).rounded())
        let a = Gray(canvas, width: wa, height: ha), b = Gray(result, width: wa, height: ha)
        // The frame, less its edges and the bottom where the model draws the desk.
        let p = CGRect(x: place.minX * f, y: place.minY * f, width: place.width * f, height: place.height * f)
        let area = CGRect(x: p.minX + 0.06 * p.width, y: p.minY + 0.06 * p.height, width: 0.88 * p.width, height: 0.82 * p.height)
        guard let m = Registration.solve(a, b, areas: [area], reach: max(8, Int(0.03 * Double(ha)))) else { return nil }
        // a is the canvas at f; b is the result at (gx, gy).
        let gx = Double(wa) / Double(result.width), gy = Double(ha) / Double(result.height)
        let l00 = m.a * f / gx, l01 = m.b * f / gx, l10 = m.c * f / gy, l11 = m.d * f / gy
        let turn = (atan2(l10, l00) + atan2(-l01, l11)) / 2 * 180 / .pi
        return Fit(scaleX: hypot(l00, l10), scaleY: hypot(l01, l11), dx: m.e / gx, dy: m.f / gy, rotation: turn)
    }

    /// Within 1% of the expected scale each way, and turned less than 0.3 degrees.
    package static func acceptable(_ fit: Fit, canvas: CGSize, result: CGSize) -> Bool {
        let ex = Double(result.width / canvas.width), ey = Double(result.height / canvas.height)
        return abs(fit.scaleX / ex - 1) <= 0.01 && abs(fit.scaleY / ey - 1) <= 0.01 && abs(fit.rotation) < 0.3
    }

    /// The answer redrawn at the canvas's size, so the frame sits exactly where it was put.
    package static func aligned(result: CGImage, fit: Fit, size: CGSize = RoomCanvas.size) -> CGImage {
        // Result, y up, to result from the top, to the canvas from the top, to the canvas y up.
        let toTop = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: CGFloat(result.height))
        let toBottom = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        let edge = 32, padded = pad(result, by: edge)
        return picture(size) { c in
            c.concatenate(toTop.concatenating(fit.transform.inverted()).concatenating(toBottom))
            // Its edges stretched a little, so a few pixels of shift never leave a clear border.
            c.draw(padded, in: CGRect(x: -edge, y: -edge, width: result.width + 2 * edge, height: result.height + 2 * edge))
        }
    }

    /// Where the model's desk starts in the frame's bottom: the top of the band of rows, from the bottom up, that differ from the canvas by over 20/255. Looks at most 6% of the frame's height up. nil: under 2 rows.
    package static func deskLine(canvas: CGImage, aligned: CGImage, place: CGRect) -> Double? {
        let rows = Int(place.height * 0.06), bottom = Int(place.maxY.rounded()), w = Int(place.width.rounded())
        let band = CGRect(x: place.minX.rounded(), y: CGFloat(bottom - rows), width: CGFloat(w), height: CGFloat(rows))
        guard rows >= 2, w > 0, let c = canvas.cropping(to: band), let a = aligned.cropping(to: band) else { return nil }
        let pc = rgba(c, width: w, height: rows), pa = rgba(a, width: w, height: rows)
        var count = 0
        for y in stride(from: rows - 1, through: 0, by: -1) {
            var sum = 0
            for i in (y * w * 4)..<((y + 1) * w * 4) where i % 4 != 3 { sum += abs(Int(pc[i]) - Int(pa[i])) }
            guard Double(sum) / Double(w * 3) > 20 else { break }
            count += 1
        }
        return count >= 2 ? Double(bottom - count) : nil
    }

    // MARK: Light

    /// A cube that moves the model's colors to the real frame's: `model` is the answer's frame area, `real` the frame.
    package static func lightCube(model: CGImage, real: CGImage) -> Data {
        transfer(model, to: real)
    }

    /// A cube that moves `reference`'s colors to `take`'s, from their rings only: the left and right 20% and the top 20%, never the middle.
    package static func matchCube(reference: CGImage, take: CGImage) -> Data {
        transfer(ring(reference), to: ring(take))
    }

    /// Lab mean and spread of `from` moved to those of `to`, each channel on its own, the spread ratio held to 0.6...1.6 as `GradeTools.matchCube` does.
    /// No tone curve: the two pictures are nearly the same, and a picture matched to itself must come back as it was.
    static func transfer(_ from: CGImage, to: CGImage) -> Data {
        typealias V = GradeTools.V
        let f = GradeTools.pixels(from).map(GradeTools.lab), t = GradeTools.pixels(to).map(GradeTools.lab)
        guard f.count > 16, t.count > 16 else { return cube { $0 } }
        func stats(_ v: [V]) -> (mean: V, spread: V) {
            let n = Float(v.count), mean = v.reduce(V.zero, +) / n
            return (mean, (v.reduce(V.zero) { $0 + ($1 - mean) * ($1 - mean) } / n).squareRoot())
        }
        let a = stats(f), b = stats(t)
        // Both spreads held to at least 0.5, so two plain pictures with the same small spread give 1, not 0.6.
        let ratio = simd_clamp(simd_max(b.spread, V(repeating: 0.5)) / simd_max(a.spread, V(repeating: 0.5)), V(repeating: 0.6), V(repeating: 1.6))
        return cube { GradeTools.fit((GradeTools.lab($0) - a.mean) * ratio + b.mean) }
    }

    /// The rings line up: within 1% in scale and 1% of the width in position.
    /// nil: could not measure, because the reference's rings are too plain to line anything up with. A take that can't be lined up with textured rings doesn't fit.
    package static func fits(reference: CGImage, take: CGImage) -> Bool? {
        let shape = Double(reference.width) / Double(max(reference.height, 1)), other = Double(take.width) / Double(max(take.height, 1))
        guard abs(other / shape - 1) <= 0.01 else { return false }
        let wa = min(reference.width, 640), ha = Int((Double(wa) / shape).rounded())
        let a = Gray(reference, width: wa, height: ha), b = Gray(take, width: wa, height: ha)
        let w = Double(wa), h = Double(ha)
        let rings = [CGRect(x: 0, y: 0, width: 0.2 * w, height: h), CGRect(x: 0.8 * w, y: 0, width: 0.2 * w, height: h), CGRect(x: 0.2 * w, y: 0, width: 0.6 * w, height: 0.2 * h)]
        let reach = max(6, Int(0.03 * w))
        guard Registration.textured(a, areas: rings, reach: reach) >= 6 else { return nil }
        guard let m = Registration.solve(a, b, areas: rings, reach: reach) else { return false }
        let center = m.apply(SIMD2(w / 2, h / 2))
        return abs(hypot(m.a, m.c) - 1) <= 0.01 && abs(hypot(m.b, m.d) - 1) <= 0.01 && abs(center.x - w / 2) <= 0.01 * w && abs(center.y - h / 2) <= 0.01 * w
    }

    /// The room lit to match, with the real frame at `place`; and the desk layer: transparent above `desk`, the lit room below it, full width.
    package static func layers(aligned: CGImage, frame: CGImage, place: CGRect, desk: Double?, light: Data) -> (room: CGImage, desk: CGImage?) {
        let size = CGSize(width: aligned.width, height: aligned.height), full = CGRect(origin: .zero, size: size)
        let lit = render(GradeTools.apply(cube: light, to: CIImage(cgImage: aligned)), full) ?? aligned
        let room = picture(size) { c in
            c.draw(lit, in: full)
            c.draw(frame, in: flipped(place, height: size.height))
        }
        guard let desk else { return (room, nil) }
        let under = picture(size) { c in
            c.clip(to: CGRect(x: 0, y: 0, width: size.width, height: size.height - CGFloat(desk.rounded())))
            c.draw(lit, in: full)
        }
        return (room, under)
    }

    // MARK: Helpers

    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func render(_ image: CIImage, _ rect: CGRect) -> CGImage? {
        context.createCGImage(image, from: rect, format: .RGBA8, colorSpace: GradeTools.space)
    }

    /// A clear sRGB picture of `size`, drawn by `body` with y up.
    static func picture(_ size: CGSize, _ body: (CGContext) -> Void) -> CGImage {
        // Only fails for a size of zero or a lack of memory.
        let c = CGContext(data: nil, width: max(1, Int(size.width)), height: max(1, Int(size.height)), bitsPerComponent: 8, bytesPerRow: 0, space: GradeTools.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.interpolationQuality = .high
        body(c)
        return c.makeImage()!
    }

    /// A rect from the top left, in y-up coordinates.
    static func flipped(_ r: CGRect, height: CGFloat) -> CGRect { CGRect(x: r.minX, y: height - r.maxY, width: r.width, height: r.height) }

    /// sRGB bytes, red green blue alpha, the top row first, drawn at `width` x `height` (its own size by default).
    static func rgba(_ image: CGImage, width: Int? = nil, height: Int? = nil) -> [UInt8] {
        let w = width ?? image.width, h = height ?? image.height
        var bytes = [UInt8](repeating: 0, count: w * h * 4)
        bytes.withUnsafeMutableBytes { raw in
            guard let c = CGContext(data: raw.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: GradeTools.space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
            c.interpolationQuality = .high
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        }
        return bytes
    }

    /// `image` with its outer pixels repeated `n` more each way.
    static func pad(_ image: CGImage, by n: Int) -> CGImage {
        let w = image.width, h = image.height, W = CGFloat(w), H = CGFloat(h), N = CGFloat(n)
        return picture(CGSize(width: w + 2 * n, height: h + 2 * n)) { c in
            c.interpolationQuality = .none
            // Each piece is from the top left of `image`, drawn y up.
            func put(_ x: Int, _ y: Int, _ cw: Int, _ ch: Int, _ to: CGRect) { if let piece = image.cropping(to: CGRect(x: x, y: y, width: cw, height: ch)) { c.draw(piece, in: to) } }
            put(0, 0, 1, h, CGRect(x: 0, y: N, width: N, height: H))
            put(w - 1, 0, 1, h, CGRect(x: N + W, y: N, width: N, height: H))
            put(0, 0, w, 1, CGRect(x: N, y: N + H, width: W, height: N))
            put(0, h - 1, w, 1, CGRect(x: N, y: 0, width: W, height: N))
            put(0, 0, 1, 1, CGRect(x: 0, y: N + H, width: N, height: N))
            put(w - 1, 0, 1, 1, CGRect(x: N + W, y: N + H, width: N, height: N))
            put(0, h - 1, 1, 1, CGRect(x: 0, y: 0, width: N, height: N))
            put(w - 1, h - 1, 1, 1, CGRect(x: N + W, y: 0, width: N, height: N))
            c.draw(image, in: CGRect(x: N, y: N, width: W, height: H))
        }
    }

    /// The left and right 20% and the top 20% of a picture, as one picture: its pixels in reading order, 160 wide. Where they sit doesn't matter to the transfer, only their colors.
    static func ring(_ image: CGImage) -> CGImage {
        let w = min(160, max(image.width, 1)), px = GradeTools.pixels(image, width: w), h = px.count / w
        var kept: [GradeTools.V] = []
        for y in 0..<h { for x in 0..<w where x < w / 5 || x >= w - w / 5 || y < h / 5 { kept.append(px[y * w + x]) } }
        let rows = max(1, kept.count / w)
        var bytes = [UInt8](repeating: 255, count: w * rows * 4)
        for i in 0..<min(kept.count, w * rows) { for j in 0..<3 { bytes[i * 4 + j] = UInt8((kept[i][j] * 255).rounded()) } }
        return picture(CGSize(width: w, height: rows)) { c in
            guard let data = c.data else { return }
            let to = data.assumingMemoryBound(to: UInt8.self)
            for y in 0..<rows { for x in 0..<(w * 4) { to[y * c.bytesPerRow + x] = bytes[y * w * 4 + x] } }
        }
    }

    /// A function of one color as the cube data `GradeTools.apply(cube:to:)` takes, the same as `GradeTools.cube(_:)` makes: 33 points each way, red fastest, RGBA floats.
    static func cube(_ f: (GradeTools.V) -> GradeTools.V) -> Data {
        let n = GradeTools.points
        var floats = [Float](repeating: 1, count: n * n * n * 4), i = 0
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let o = GradeTools.clamp(f(GradeTools.V(Float(r), Float(g), Float(b)) / Float(n - 1)))
            floats[i] = o.x; floats[i + 1] = o.y; floats[i + 2] = o.z
            i += 4
        } } }
        return floats.withUnsafeBufferPointer { Data(buffer: $0) }
    }
}

// MARK: Registration

extension RoomCanvas {
    /// A picture's brightness, 0 to 1, the top row first. Pixel (x, y) covers x...x+1, y...y+1.
    struct Gray {
        let width: Int, height: Int
        var v: [Float]

        init(width: Int, height: Int, v: [Float]) {
            self.width = width
            self.height = height
            self.v = v
        }

        init(_ image: CGImage, width: Int, height: Int) {
            let px = RoomCanvas.rgba(image, width: width, height: height)
            self.width = width
            self.height = height
            let count = width * height
            var r = [Float](repeating: 0, count: count), g = r, b = r
            px.withUnsafeBufferPointer { p in
                guard let at = p.baseAddress, count > 0 else { return }
                vDSP_vfltu8(at, 4, &r, 1, vDSP_Length(count))
                vDSP_vfltu8(at + 1, 4, &g, 1, vDSP_Length(count))
                vDSP_vfltu8(at + 2, 4, &b, 1, vDSP_Length(count))
            }
            v = vDSP.add(multiplication: (b, 0.0722 / 255), vDSP.add(multiplication: (g, 0.7152 / 255), vDSP.multiply(0.2126 / 255, r)))
        }

        /// Half the size each way, each pixel the mean of four.
        func half() -> Gray {
            let w = width / 2, h = height / 2
            var out = [Float](repeating: 0, count: w * h)
            for y in 0..<h { for x in 0..<w {
                let i = 2 * y * width + 2 * x
                out[y * w + x] = (v[i] + v[i + 1] + v[i + width] + v[i + width + 1]) / 4
            } }
            return Gray(width: w, height: h, v: out)
        }

        /// Bilinear, at a point (pixel centers are at +0.5), held at the edges.
        func sample(_ x: Double, _ y: Double) -> Float {
            let fx = min(max(x - 0.5, 0), Double(width - 1)), fy = min(max(y - 0.5, 0), Double(height - 1))
            let x0 = min(Int(fx), width - 2), y0 = min(Int(fy), height - 2), tx = Float(fx - Double(x0)), ty = Float(fy - Double(y0))
            let i = y0 * width + x0
            let top = v[i] + (v[i + 1] - v[i]) * tx, low = v[i + width] + (v[i + width + 1] - v[i + width]) * tx
            return top + (low - top) * ty
        }
    }

    /// x' = a x + b y + e, y' = c x + d y + f.
    struct Affine {
        var a = 1.0, b = 0.0, c = 0.0, d = 1.0, e = 0.0, f = 0.0

        func apply(_ p: SIMD2<Double>) -> SIMD2<Double> { SIMD2(a * p.x + b * p.y + e, c * p.x + d * p.y + f) }

        typealias Pair = (from: SIMD2<Double>, to: SIMD2<Double>)

        /// Least squares, dropping pairs that miss by more than `within` (or three times the median miss) until it settles. nil: under 6 pairs, or under 40% of them, agree.
        static func fit(_ pairs: [Pair], within: Double) -> Affine? {
            var use = pairs
            for _ in 0..<5 {
                guard use.count >= 6, let m = squares(use) else { return nil }
                let misses = use.map { simd_distance(m.apply($0.from), $0.to) }.sorted()
                let limit = max(within, 3 * misses[misses.count / 2])
                let next = pairs.filter { simd_distance(m.apply($0.from), $0.to) <= limit }
                if next.count == use.count { break }
                use = next
            }
            guard use.count >= max(6, pairs.count * 2 / 5) else { return nil }
            return squares(use)
        }

        static func squares(_ pairs: [Pair]) -> Affine? {
            let n = Double(pairs.count), p0 = pairs.reduce(SIMD2<Double>.zero) { $0 + $1.from } / n, q0 = pairs.reduce(SIMD2<Double>.zero) { $0 + $1.to } / n
            var xx = 0.0, xy = 0.0, yy = 0.0, xu = 0.0, yu = 0.0, xv = 0.0, yv = 0.0
            for (p, q) in pairs {
                let s = p - p0, t = q - q0
                xx += s.x * s.x; xy += s.x * s.y; yy += s.y * s.y
                xu += s.x * t.x; yu += s.y * t.x; xv += s.x * t.y; yv += s.y * t.y
            }
            let det = xx * yy - xy * xy
            guard det > 1e-9 * max(xx * yy, 1) else { return nil }
            let a = (xu * yy - yu * xy) / det, b = (yu * xx - xu * xy) / det, c = (xv * yy - yv * xy) / det, d = (yv * xx - xv * xy) / det
            return Affine(a: a, b: b, c: c, d: d, e: q0.x - a * p0.x - b * p0.y, f: q0.y - c * p0.x - d * p0.y)
        }
    }

    /// Finds the affine that takes points in `a` to the same picture in `b`, from many small patches: first at a quarter size, then full, then polished.
    enum Registration {
        static func solve(_ a: Gray, _ b: Gray, areas: [CGRect], reach: Int) -> Affine? {
            // A quarter the size: whole-pixel matches, far.
            let a4 = a.half().half(), b4 = b.half().half(), n4 = 12, r4 = reach / 4 + 2
            var pairs: [Affine.Pair] = []
            for (x, y) in spots(areas.map { $0.applying(CGAffineTransform(scaleX: 0.25, y: 0.25)) }, in: a4, size: n4, margin: r4 + 1, most: 10) {
                if let u = find(a4, b4, x: x, y: y, size: n4, guess: (0, 0), reach: r4, least: 0.5) {
                    let p = SIMD2(Double(x), Double(y)) + Double(n4) / 2
                    pairs.append(((p) * 4, (p + u) * 4))
                }
            }
            guard var m = Affine.fit(pairs, within: 4) else { return nil }
            // Full size, near where the quarter said, to a fraction of a pixel.
            let n = patch, patches = spots(areas, in: a, size: n, margin: reach + 2, most: 14)
            pairs = []
            for (x, y) in patches {
                let p = SIMD2(Double(x), Double(y)) + Double(n) / 2, guess = (m.apply(p) - p).rounded(.toNearestOrEven)
                guard let u = find(a, b, x: x, y: y, size: n, guess: (Int(guess.x), Int(guess.y)), reach: 3, least: 0.6) else { continue }
                pairs.append((p, p + u))
            }
            guard let fine = Affine.fit(pairs, within: 1) else { return nil }
            m = fine
            // Polish: each patch's leftover shift against `b` drawn through m.
            for _ in 0..<3 {
                let more = patches.compactMap { polish(a, b, x: $0.0, y: $0.1, size: n, through: m) }
                guard let next = Affine.fit(more, within: 0.5) else { break }
                m = next
            }
            return m
        }

        /// The side of a patch at full size.
        static let patch = 32
        /// A patch whose brightness varies less than this, as a standard deviation, is too plain to match.
        static let plain: Float = 0.004

        /// How many full-size patches in `areas` have enough in them to match: the ones `solve` can use.
        static func textured(_ a: Gray, areas: [CGRect], reach: Int) -> Int {
            spots(areas, in: a, size: patch, margin: reach + 2, most: 14).filter { x, y in
                var s: Float = 0, ss: Float = 0
                for j in 0..<patch { for i in 0..<patch { let q = a.v[(y + j) * a.width + x + i]; s += q; ss += q * q } }
                let n = Float(patch * patch)
                return (ss / n - (s / n) * (s / n)).squareRoot() > plain
            }.count
        }

        /// Top left corners of patches tiling `areas`, at most `most` each way per area, each `margin` inside the picture.
        static func spots(_ areas: [CGRect], in g: Gray, size n: Int, margin: Int, most: Int) -> [(Int, Int)] {
            var out: [(Int, Int)] = []
            let bounds = CGRect(x: margin, y: margin, width: g.width - 2 * margin - n, height: g.height - 2 * margin - n)
            for r in areas {
                let fit = CGRect(x: r.minX, y: r.minY, width: r.width - CGFloat(n), height: r.height - CGFloat(n)).intersection(bounds)
                guard !fit.isNull, fit.width >= 0, fit.height >= 0 else { continue }
                let cols = min(most, Int(fit.width) / n + 1), rows = min(most, Int(fit.height) / n + 1)
                for j in 0..<rows { for i in 0..<cols {
                    let x = cols == 1 ? fit.midX : fit.minX + fit.width * CGFloat(i) / CGFloat(cols - 1)
                    let y = rows == 1 ? fit.midY : fit.minY + fit.height * CGFloat(j) / CGFloat(rows - 1)
                    out.append((Int(x), Int(y)))
                } }
            }
            return out
        }

        /// Where the n x n patch of `a` at (x, y) is in `b`, as a shift, searched `reach` pixels around `guess`. nil: flat, no clear peak, or the peak at the search's edge.
        static func find(_ a: Gray, _ b: Gray, x: Int, y: Int, size n: Int, guess: (Int, Int), reach: Int, least: Float) -> SIMD2<Double>? {
            let count = Float(n * n)
            var t = [Float](repeating: 0, count: n * n)
            for j in 0..<n { for i in 0..<n { t[j * n + i] = a.v[(y + j) * a.width + x + i] } }
            let mean = t.reduce(0, +) / count
            for i in t.indices { t[i] -= mean }
            let norm = sqrtf(t.reduce(0) { $0 + $1 * $1 })
            guard norm / sqrtf(count) > plain else { return nil }
            let side = 2 * reach + 1
            var score = [Float](repeating: -2, count: side * side)
            t.withUnsafeBufferPointer { tp in b.v.withUnsafeBufferPointer { bp in
                guard let tb = tp.baseAddress, let bb = bp.baseAddress else { return }
                for oy in -reach...reach { for ox in -reach...reach {
                    let bx = x + guess.0 + ox, by = y + guess.1 + oy
                    guard bx >= 0, by >= 0, bx + n <= b.width, by + n <= b.height else { continue }
                    var s: Float = 0, ss: Float = 0, st: Float = 0, r: Float = 0
                    for j in 0..<n {
                        let row = bb + (by + j) * b.width + bx
                        vDSP_sve(row, 1, &r, vDSP_Length(n)); s += r
                        vDSP_svesq(row, 1, &r, vDSP_Length(n)); ss += r
                        vDSP_dotpr(row, 1, tb + j * n, 1, &r, vDSP_Length(n)); st += r
                    }
                    let spread = ss - s * s / count
                    guard spread > 1e-9 else { continue }
                    score[(oy + reach) * side + ox + reach] = st / (norm * sqrtf(spread))
                } }
            } }
            guard let best = score.indices.max(by: { score[$0] < score[$1] }) else { return nil }
            let bx = best % side, by = best / side
            guard score[best] >= least, bx > 0, by > 0, bx < side - 1, by < side - 1 else { return nil }
            func peak(_ l: Float, _ c: Float, _ r: Float) -> Double {
                let d = l - 2 * c + r
                return l < -1 || r < -1 || d >= 0 ? 0 : min(max(Double((l - r) / (2 * d)), -0.5), 0.5)
            }
            let px = peak(score[best - 1], score[best], score[best + 1]), py = peak(score[best - side], score[best], score[best + side])
            return SIMD2(Double(guess.0 + bx - reach) + px, Double(guess.1 + by - reach) + py)
        }

        /// The patch's place in `b` after one step of Lucas-Kanade against `b` drawn through m, brightness and contrast evened out. nil: flat, or it moved too far.
        static func polish(_ a: Gray, _ b: Gray, x: Int, y: Int, size n: Int, through m: Affine) -> Affine.Pair? {
            var t = [Float](repeating: 0, count: n * n), s = t, gx = t, gy = t
            for j in 0..<n { for i in 0..<n {
                let k = j * n + i, at = (y + j) * a.width + x + i
                t[k] = a.v[at]
                gx[k] = (a.v[at + 1] - a.v[at - 1]) / 2
                gy[k] = (a.v[at + a.width] - a.v[at - a.width]) / 2
                let q = m.apply(SIMD2(Double(x + i) + 0.5, Double(y + j) + 0.5))
                s[k] = b.sample(q.x, q.y)
            } }
            let count = Float(n * n), mt = t.reduce(0, +) / count, ms = s.reduce(0, +) / count
            let dt = sqrtf(t.reduce(0) { $0 + ($1 - mt) * ($1 - mt) }), ds = sqrtf(s.reduce(0) { $0 + ($1 - ms) * ($1 - ms) })
            guard dt > 1e-4, ds > 1e-4 else { return nil }
            var hxx: Float = 0, hxy: Float = 0, hyy: Float = 0, bx: Float = 0, by: Float = 0
            for k in 0..<(n * n) {
                let r = (t[k] - mt) - (s[k] - ms) * dt / ds
                hxx += gx[k] * gx[k]; hxy += gx[k] * gy[k]; hyy += gy[k] * gy[k]
                bx += gx[k] * r; by += gy[k] * r
            }
            let det = hxx * hyy - hxy * hxy
            guard det > 1e-12 else { return nil }
            let v = SIMD2(Double((hyy * bx - hxy * by) / det), Double((hxx * by - hxy * bx) / det))
            guard simd_length(v) < 1.5 else { return nil }
            let p = SIMD2(Double(x), Double(y)) + Double(n) / 2
            return (p, m.apply(p + v))
        }
    }
}
