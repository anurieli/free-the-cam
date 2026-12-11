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
    /// The border around the frame on the canvas: flat mid gray, 128 on red, green and blue.
    package static let border: UInt8 = 128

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

    /// The frame at `place`, and around it flat mid gray (`border`), which the model paints where the mask is white.
    /// The blurred, stretched edges used before made the model draw a fake arm in one test; with the mask, gray worked.
    package static func canvas(frame: CGImage, place: CGRect, size: CGSize = RoomCanvas.size) -> CGImage {
        let gray = CGFloat(border) / 255
        return picture(size) { c in
            c.setFillColor(CGColor(colorSpace: GradeTools.space, components: [gray, gray, gray, 1])!)
            c.fill(CGRect(origin: .zero, size: size))
            c.draw(frame, in: flipped(place, height: size.height))
        }
    }

    /// The mask sent with the canvas, the same size: white where the model may paint, black exactly over the frame at `place`, which it keeps.
    /// Opaque, with no alpha, red green and blue the same.
    package static func mask(place: CGRect, size: CGSize = RoomCanvas.size) -> CGImage {
        // Only fails for a size of zero or a lack of memory.
        let c = CGContext(data: nil, width: max(1, Int(size.width)), height: max(1, Int(size.height)), bitsPerComponent: 8, bytesPerRow: 0,
                          space: GradeTools.space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)!
        c.setShouldAntialias(false)
        c.setFillColor(CGColor(colorSpace: GradeTools.space, components: [1, 1, 1, 1])!)
        c.fill(CGRect(origin: .zero, size: size))
        c.setFillColor(CGColor(colorSpace: GradeTools.space, components: [0, 0, 0, 1])!)
        c.fill(flipped(place.integral, height: size.height))
        return c.makeImage()!
    }

    /// The frame with the blurs that cover `t` (recording seconds) drawn on it, as the picture draws them on the camera inside a room: places are fractions of the frame.
    /// The copy of the frame that leaves the Mac. Without a blur at `t`, the frame as it is.
    /// `blurs`, whose boxes are fractions of the shown frame (`frame`), as fractions of the camera picture, which sits at `camera` (pixels from the frame's top left),
    /// as the layout places it without a room: a tall or wide frame crops the camera, and in Background it floats. What lies off the camera is cut off when drawn.
    package static func inCamera(_ blurs: [Blur], camera: CGRect, frame: CGSize) -> [Blur] {
        guard camera.width > 0, camera.height > 0 else { return [] }
        let sx = frame.width / camera.width, sy = frame.height / camera.height
        return blurs.map { blur in
            var b = blur
            b.keys = blur.keys.map { key in
                let r = key.box
                return .init(at: key.at, box: .init(x: (r.x * frame.width - camera.minX) / camera.width, y: (r.y * frame.height - camera.minY) / camera.height,
                                                    width: r.width * sx, height: r.height * sy))
            }
            return b
        }
    }

    package static func withBlurs(_ frame: CGImage, _ blurs: [Blur], at t: Double) -> CGImage {
        guard blurs.contains(where: { $0.covers(t) }) else { return frame }
        let size = CGSize(width: frame.width, height: frame.height)
        return render(Blur.draw(blurs, at: t, on: CIImage(cgImage: frame), size: size), CGRect(origin: .zero, size: size)) ?? frame
    }

    /// The desk of a saved room: everything below the frame (`place`, in the room's pixels, top-left origin), at `width`. What is sent to make the same room again:
    /// only the desk and what is on it, so the AI keeps them and builds the walls from the new frame, where the whole old room got pasted around it with its own walls and light.
    package static func deskBand(room: CGImage, place: CGRect, width: Int = 1920) -> CGImage? {
        let top = Int(place.maxY.rounded()), rows = room.height - top
        guard rows > 0, let band = room.cropping(to: CGRect(x: 0, y: top, width: room.width, height: rows)) else { return nil }
        let k = CGFloat(width) / CGFloat(room.width), size = CGSize(width: CGFloat(width), height: max(1, (CGFloat(rows) * k).rounded()))
        return picture(size) { $0.draw(band, in: CGRect(origin: .zero, size: size)) }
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

    /// The room at its own size with the camera box filled as `withoutFrame` fills it, so no frame from the session it was made in shows. Outside the box, the room as it is, healed edge and all.
    /// `keep`: the part of the box the take's camera covers, left as it is, so the camera's faded edges blend into the frame the room was made around; only the rest of the box is filled.
    /// nil: the whole box. `place` and `keep` in pixels from the top left.
    package static func emptied(room: CGImage, place: CGRect, keep: CGRect? = nil) -> CGImage {
        let size = CGSize(width: room.width, height: room.height), full = CGRect(origin: .zero, size: size)
        let kept = keep.map { $0.intersection(place) } ?? .null
        // The camera covers the whole box: nothing of the old frame shows, so the room stays exactly as it is.
        if !kept.isNull, kept.insetBy(dx: -1.5, dy: -1.5).contains(place) { return room }
        let fill = withoutFrame(room: room, place: place, width: min(room.width, 1920))
        return picture(size) { c in
            c.draw(room, in: full)
            c.clip(to: flipped(place, height: size.height))
            if !kept.isNull, !kept.isEmpty {
                // Even-odd: the box without the camera's part.
                c.addRect(flipped(place, height: size.height))
                c.addRect(flipped(kept, height: size.height))
                c.clip(using: .evenOdd)
            }
            c.draw(fill, in: full)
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

    /// How far under the frame's bottom edge the model's desk may start and still be pulled up to it, as a fraction of the picture's height.
    static let deskReach = 0.08

    /// Where the model's desk starts under the frame, as a row of the picture from the top, when the model first carried the frame on below its bottom edge (a sleeve, a hand).
    /// Searched from 2 rows under the frame's bottom edge down to `deskReach` of the height under it. Each row is the median over the frame's columns, red, green and blue on their own,
    /// so a mic or a hand crossing doesn't count. At each row, the mean of the next 0.5% of the height is compared with the mean of the previous 0.5%, by the color that moved most,
    /// which covers brightness too: the desk's top is the strongest step of at least 15 levels that still holds, the same way, over the 0.5% after that. nil: no such step.
    package static func deskTop(aligned: CGImage, place: CGRect) -> Int? {
        let H = aligned.height, Hd = Double(H)
        let b = Int(place.maxY.rounded()), x0 = max(0, Int(place.minX.rounded())), x1 = min(aligned.width, Int(place.maxX.rounded()))
        let half = max(1, Int((0.005 * Hd).rounded())), first = b + 2, last = min(b + Int((deskReach * Hd).rounded()), H - 2 * half)
        guard x1 > x0, first - half >= 0, last >= first else { return nil }
        let top = first - half, rows = last + 2 * half - top, w = x1 - x0
        guard let band = aligned.cropping(to: CGRect(x: x0, y: top, width: w, height: rows)) else { return nil }
        let px = rgba(band, width: w, height: rows)
        // Running sums of each row's median, so any run of rows has its mean at once.
        var sums = [SIMD3<Float>](repeating: .zero, count: rows + 1), counts = [Int](repeating: 0, count: 256)
        for y in 0..<rows {
            var median = SIMD3<Float>.zero
            for c in 0..<3 {
                for i in counts.indices { counts[i] = 0 }
                for x in 0..<w { counts[Int(px[(y * w + x) * 4 + c])] += 1 }
                var seen = 0, level = 0
                while level < 255 { seen += counts[level]; if seen > w / 2 { break }; level += 1 }
                median[c] = Float(level)
            }
            sums[y + 1] = sums[y] + median
        }
        func mean(_ from: Int) -> SIMD3<Float> { (sums[from + half] - sums[from]) / Float(half) }
        var best: (row: Int, step: Float)?
        for d in first...last {
            let i = d - top, before = mean(i - half), next = mean(i) - before, after = mean(i + half) - before
            let step = simd_reduce_max(simd_abs(next))
            guard step >= 15, simd_reduce_max(simd_abs(after)) >= 15, simd_dot(next, after) > 0 else { continue }
            if step > best?.step ?? 0 { best = (d, step) }
        }
        return best?.row
    }

    /// `image` with the rows from `from` down to its bottom stretched, bilinear and full width, to fill the rows from `to` down, so what started at `from` starts at `to`. Rows above `to` as they are.
    static func lift(_ image: CGImage, from: Int, to: Int) -> CGImage {
        let w = image.width, h = image.height
        guard from > to, to >= 0, from < h else { return image }
        let source = rgba(image), n = w * 4, k = Double(h - from) / Double(h - to)
        return picture(CGSize(width: w, height: h)) { c in
            c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let data = c.data else { return }
            let px = data.assumingMemoryBound(to: UInt8.self), stride = c.bytesPerRow
            var a = [Float](repeating: 0, count: n), b = a, out = a, low: Float = 0, high: Float = 255
            source.withUnsafeBufferPointer { s in
                guard let at = s.baseAddress else { return }
                for y in to..<h {
                    let f = min(max(Double(from) + (Double(y - to) + 0.5) * k - 0.5, Double(from)), Double(h - 1))
                    let r0 = Int(f), r1 = min(r0 + 1, h - 1)
                    var t = Float(f - Double(r0))
                    vDSP_vfltu8(at + r0 * n, 1, &a, 1, vDSP_Length(n))
                    vDSP_vfltu8(at + r1 * n, 1, &b, 1, vDSP_Length(n))
                    vDSP_vintb(a, 1, b, 1, &t, &out, 1, vDSP_Length(n))
                    vDSP_vclip(out, 1, &low, &high, &out, 1, vDSP_Length(n))
                    vDSP_vfixru8(out, 1, px + y * stride, 1, vDSP_Length(n))
                }
            }
        }
    }

    /// How far under the frame's bottom edge `matchBelow` reaches, as a fraction of the picture's height.
    static let matchReach = 0.12

    /// `aligned` with what it carries on just under the frame's bottom edge (a mic, a sleeve) moved, column by column, to start where the real frame leaves it.
    /// The model redraws the frame too, a few pixels off here and there, and its continuation follows its own redraw. We show the real frame above the edge,
    /// so without this a mic would jump sideways at the edge, its knob cut.
    /// Compares the last 3% of the height above the edge, the model's redraw against the real frame scaled to `place`, in blocks 2.5% of the width apart,
    /// each seen through a window two blocks wide. A block's shift, at most 2% of the width sideways and 1% of the height up or down, is the one with the least squared difference
    /// in brightness, each window's own mean taken off so the model's light doesn't count; of equal fits the smallest wins. It is kept when it is at least 20% better than none.
    /// A block too plain to tell takes the shift of the nearest block that could, since moving a plain stretch shows nothing; with none that could, nothing moves.
    /// The shifts are smoothed (a median of 3, then 1 2 1), spread to every column, and fade to 0 over 3% of the width outside the frame.
    /// Row y under the edge then reads the model's picture at (x + dx w, y + dy w), bilinear, with w falling smoothly from 1 at the edge to 0 at `matchReach` under it,
    /// where the model's own picture takes over (its mic on its arm on the desk). Rows above the edge and past the reach as they are. `place` is from the top left.
    static func matchBelow(aligned: CGImage, frame: CGImage, place: CGRect) -> CGImage {
        let W = aligned.width, H = aligned.height, Wd = Double(W), Hd = Double(H)
        let x0 = Int(place.minX.rounded()), x1 = Int(place.maxX.rounded()), y0 = Int(place.minY.rounded()), b = Int(place.maxY.rounded())
        let bw = x1 - x0, bh = b - y0
        let hb = min(bh, max(2, Int((0.03 * Hd).rounded()))), step = max(4, Int((0.025 * Wd).rounded()))
        let mdx = max(1, Int((0.02 * Wd).rounded())), mdy = max(1, Int((0.01 * Hd).rounded())), reach = max(1, Int((matchReach * Hd).rounded()))
        guard x0 >= 0, x1 <= W, y0 >= 0, bw >= step, hb >= 2, b - hb - mdy >= 0, b + mdy <= H, b < H else { return aligned }
        let source = rgba(aligned), real = rgba(frame, width: bw, height: bh)
        func luma(_ p: [UInt8], _ i: Int) -> Float { 0.299 * Float(p[i]) + 0.587 * Float(p[i + 1]) + 0.114 * Float(p[i + 2]) }
        // The model's brightness from `mdy` above the band to `mdy` under the edge, its sides repeated so every shift of every window stays inside.
        let P = step + mdx + 1, LW = W + 2 * P, r0 = b - hb - mdy, LH = hb + 2 * mdy
        var ai = [Float](repeating: 0, count: LW * LH), sums = [Double](repeating: 0, count: (LW + 1) * LH)
        for r in 0..<LH {
            for i in 0..<LW {
                let v = luma(source, ((r0 + r) * W + min(max(i - P, 0), W - 1)) * 4)
                ai[r * LW + i] = v
                sums[r * (LW + 1) + i + 1] = sums[r * (LW + 1) + i] + Double(v)
            }
        }
        var re = [Float](repeating: 0, count: bw * hb)
        for r in 0..<hb { for x in 0..<bw { re[r * bw + x] = luma(real, ((bh - hb + r) * bw + x) * 4) } }
        // Every shift, smallest first, so of equal fits the smallest wins (a straight up and down bar fits any dy).
        var shifts: [(dx: Int, dy: Int)] = []
        for dy in -mdy...mdy { for dx in -mdx...mdx { shifts.append((dx, dy)) } }
        shifts.sort { p, q in
            let a = abs(p.dx) + abs(p.dy), z = abs(q.dx) + abs(q.dy)
            return a != z ? a < z : abs(p.dy) != abs(q.dy) ? abs(p.dy) < abs(q.dy) : p.dx != q.dx ? p.dx < q.dx : p.dy < q.dy
        }
        let nb = max(1, Int((Double(bw) / Double(step)).rounded()))
        var found = [SIMD2<Float>?](repeating: nil, count: nb)
        ai.withUnsafeBufferPointer { a in
            guard let a = a.baseAddress else { return }
            for k in 0..<nb {
                let c = Double(x0) + (Double(k) + 0.5) * Double(bw) / Double(nb)
                let from = max(x0, Int((c - Double(step)).rounded())), to = min(x1, Int((c + Double(step)).rounded())), n = to - from, count = Double(n * hb)
                guard n >= 2 else { continue }
                var win = [Float](repeating: 0, count: n * hb)
                for r in 0..<hb { for x in 0..<n { win[r * n + x] = re[r * bw + from - x0 + x] } }
                let mean = win.reduce(0, +) / Float(win.count)
                for i in win.indices { win[i] -= mean }
                var energy: Float = 0
                for r in 0..<hb { for x in 0..<n {
                    if x + 1 < n { let g = win[r * n + x + 1] - win[r * n + x]; energy += g * g }
                    if r + 1 < hb { let g = win[(r + 1) * n + x] - win[r * n + x]; energy += g * g }
                } }
                guard energy / Float(n * hb) >= matchTexture else { continue }
                found[k] = .zero
                win.withUnsafeBufferPointer { w in
                    guard let w = w.baseAddress else { return }
                    // Squared difference with each window's mean taken off: the sum of (model - real)^2, less count times the model's mean squared, as the real window's mean is 0.
                    func error(_ dx: Int, _ dy: Int) -> Double {
                        var total = 0.0, sum = 0.0, d: Float = 0
                        for r in 0..<hb {
                            let row = mdy + dy + r, start = from + dx + P
                            vDSP_distancesq(a + row * LW + start, 1, w + r * n, 1, &d, vDSP_Length(n))
                            total += Double(d)
                            sum += sums[row * (LW + 1) + start + n] - sums[row * (LW + 1) + start]
                        }
                        let m = sum / count
                        return total - count * m * m
                    }
                    let none = error(0, 0)
                    var best = (dx: 0, dy: 0, e: none)
                    func consider(_ dx: Int, _ dy: Int) {
                        guard abs(dx) <= mdx, abs(dy) <= mdy else { return }
                        let e = error(dx, dy)
                        if e < best.e - 1e-6 * max(none, 1) { best = (dx, dy, e) }
                    }
                    // Every second shift, then the ones around the best: an edge's fit falls off steadily on each side of its place.
                    for s in shifts where s.dx % 2 == 0 && s.dy % 2 == 0 { consider(s.dx, s.dy) }
                    let coarse = best
                    for dy in -1...1 { for dx in -1...1 where dx != 0 || dy != 0 { consider(coarse.dx + dx, coarse.dy + dy) } }
                    if best.e <= 0.8 * none { found[k] = SIMD2(Float(best.dx), Float(best.dy)) }
                }
            }
        }
        // A plain block takes the nearest block's shift that could tell, the mean of both when as near.
        var block = [SIMD2<Float>](repeating: .zero, count: nb)
        for k in 0..<nb {
            if let f = found[k] { block[k] = f; continue }
            let left = (0..<k).last { found[$0] != nil }, right = ((k + 1)..<nb).first { found[$0] != nil }
            switch (left, right) {
            case let (l?, r?): block[k] = k - l < r - k ? found[l]! : r - k < k - l ? found[r]! : (found[l]! + found[r]!) / 2
            case let (l?, nil): block[k] = found[l]!
            case let (nil, r?): block[k] = found[r]!
            default: break
            }
        }
        guard block.contains(where: { $0 != .zero }) else { return aligned }
        func at(_ v: [SIMD2<Float>], _ i: Int) -> SIMD2<Float> { v[min(max(i, 0), v.count - 1)] }
        let median = (0..<nb).map { k in
            let a = at(block, k - 1), m = block[k], c = at(block, k + 1)
            return simd_max(simd_min(a, m), simd_min(simd_max(a, m), c))
        }
        let smooth = (0..<nb).map { (at(median, $0 - 1) + 2 * median[$0] + at(median, $0 + 1)) / 4 }
        // Per column: straight between the blocks' middles, held past the outer ones, fading outside the frame.
        let fade = max(1, 0.03 * Wd)
        func inside(_ x: Int) -> SIMD2<Float> {
            let t = (Double(x) + 0.5 - Double(x0)) / Double(bw) * Double(nb) - 0.5, i = Int(t.rounded(.down)), f = Float(t - Double(i))
            return at(smooth, i) * (1 - f) + at(smooth, i + 1) * f
        }
        var shift = [SIMD2<Float>](repeating: .zero, count: W)
        for x in 0..<W {
            if x >= x0 && x < x1 { shift[x] = inside(x); continue }
            let edge = x < x0 ? x0 : x1 - 1, t: Double = min(Double(abs(x - edge)) / fade, 1), k: Double = 1 - t * t * (3 - 2 * t)
            shift[x] = inside(edge) * Float(k)
        }
        return picture(CGSize(width: W, height: H)) { c in
            c.draw(aligned, in: CGRect(x: 0, y: 0, width: W, height: H))
            guard let data = c.data else { return }
            let px = data.assumingMemoryBound(to: UInt8.self), stride = c.bytesPerRow
            let right = Float(W - 1), bottom = Float(H - 1)
            for y in b..<min(b + reach, H) {
                let t = Double(y - b) / Double(reach), k: Double = 1 - t * t * (3 - 2 * t), w = Float(k)
                for x in 0..<W where shift[x] != .zero {
                    let sx: Float = Float(x) + shift[x].x * w, sy: Float = Float(y) + shift[x].y * w
                    let fx = min(max(sx, 0), right), fy = min(max(sy, 0), bottom)
                    let ix = Int(fx), iy = Int(fy), jx = min(ix + 1, W - 1), jy = min(iy + 1, H - 1), u = fx - Float(ix), v = fy - Float(iy)
                    let p00 = (iy * W + ix) * 4, p10 = (iy * W + jx) * 4, p01 = (jy * W + ix) * 4, p11 = (jy * W + jx) * 4
                    for ch in 0..<4 {
                        let top: Float = Float(source[p00 + ch]) * (1 - u) + Float(source[p10 + ch]) * u
                        let low: Float = Float(source[p01 + ch]) * (1 - u) + Float(source[p11 + ch]) * u
                        let mixed: Float = (top * (1 - v) + low * v).rounded()
                        px[y * stride + x * 4 + ch] = UInt8(min(max(mixed, 0), 255))
                    }
                }
            }
        }
    }

    /// The least texture, as the mean squared step in brightness between neighboring pixels, for a block to be lined up by: under it, a block is too plain to tell.
    static let matchTexture: Float = 8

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

    /// The room lit to match and healed to the frame's edge, with the real frame at `place`; and the desk layer: transparent above `desk`, the healed room below it, full width.
    /// When the model carried the frame on below its bottom edge before its desk starts (`deskTop`), the desk is first pulled up to the frame's bottom edge, full width,
    /// so the camera's bottom edge meets the desk's top: arms and hands cut off by the camera go behind the desk. Under `deskReach` only; with no step under the frame, or when `desk` says the desk already starts inside it, as it is.
    /// Then what the model carries on under the frame's bottom edge is lined up with the real frame just above it (`matchBelow`), so a mic carries straight on across the edge.
    package static func layers(aligned: CGImage, frame: CGImage, place: CGRect, desk: Double?, light: Data) -> (room: CGImage, desk: CGImage?) {
        let size = CGSize(width: aligned.width, height: aligned.height), full = CGRect(origin: .zero, size: size)
        let b = Int(place.maxY.rounded())
        var source = aligned
        if desk == nil, let d = deskTop(aligned: aligned, place: place), d > b, Double(d - b) <= deskReach * size.height { source = lift(aligned, from: d, to: b) }
        source = matchBelow(aligned: source, frame: frame, place: place)
        let lit = heal(room: render(GradeTools.apply(cube: light, to: CIImage(cgImage: source)), full) ?? source, frame: frame, place: place)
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

    // MARK: Healing

    /// The room with its light carried smoothly to the frame's at the frame's edge, so no box shows.
    /// The camera's vignette and a lamp falling off are local: one cube for the whole room can't match them, so the room is evened out near the edge.
    /// Along the edge, the gain from the room just outside to the frame just inside, from plain stretches only, with little color (see `Ratios`);
    /// each room pixel is multiplied by 1 + (gain - 1) * w, where the gain is at the nearest point of the edge and w falls from 1 there to 0 at `reach` of the height, smoothly.
    /// Never from the bottom edge: under the frame is the desk, which meets the frame along a hard line and is not the frame's light. Nothing at or below the frame's bottom row changes.
    /// Worked out at an eighth of the size and spread over the room bilinearly. Encoded sRGB, 8 bits a channel. `place` is from the top left.
    package static func heal(room: CGImage, frame: CGImage, place: CGRect) -> CGImage {
        let w = room.width, h = room.height, H = Double(h)
        let box = place.integral
        guard w >= 16, h >= 16, box.width >= 2, box.height >= 2, CGRect(x: 0, y: 0, width: w, height: h).contains(box) else { return room }
        let x0 = Int(box.minX), y0 = Int(box.minY), bw = Int(box.width), bh = Int(box.height)
        let real = rgba(frame, width: bw, height: bh)
        return picture(CGSize(width: w, height: h)) { c in
            c.draw(room, in: CGRect(x: 0, y: 0, width: w, height: h))
            guard let data = c.data else { return }
            let px = data.assumingMemoryBound(to: UInt8.self), stride = c.bytesPerRow
            let ratio = edgeRatios(room: UnsafePointer(px), stride: stride, width: w, height: h, real: real, box: (x0, y0, bw, bh))
            let k = 8, gain = gainField(ratio: ratio, box: box, width: w, height: h, cell: k, reach: healReach * H)
            apply(gain, cell: k, to: px, stride: stride, width: w, height: h, rows: y0 + bh)
        }
    }

    /// How far out the room is evened, as a fraction of its height.
    static let healReach = 0.22

    /// Points around the box, clockwise from its top left corner: along the top, down the right, back along the bottom, up the left, about every `H / 270` pixels.
    /// Each point compares the frame just inside the edge with the room just outside, each band 1% of the height deep, and holds the gain for red, green and blue.
    /// The gain is a brightness gain, held to 0.5...2, times a small color part: each channel's gain over the brightness gain stays within 0.85...1.15: enough to correct a cooler or warmer edge, never enough to paint a color.
    /// Only plain stretches are trusted: a point where either band is busy (a poster, a plant, a door frame) is a different picture, not different light, and counts for almost nothing.
    /// The bottom side's points are not trusted at all: under the frame is the desk, not more of what the frame shows.
    /// Smoothed around the box by a Gaussian of 6% of the height over the trusted points; with nothing trusted nearby, the gain goes back to 1.
    struct Ratios {
        /// How many points each side has: top, right, bottom, left.
        let counts: [Int]
        var values: [SIMD3<Float>]

        /// The gain `along` pixels down `side` (0 top, 1 right, 2 bottom, 3 left, each run clockwise) of a side `length` long, between the two nearest points.
        func at(side: Int, along: Double, length: Double) -> SIMD3<Float> {
            let n = values.count, offset = counts[..<side].reduce(0, +)
            let f = Double(offset) + along / max(length, 1) * Double(counts[side]) - 0.5, i = Int(floor(f)), t = Float(f - floor(f))
            let a = values[((i % n) + n) % n], b = values[(((i + 1) % n) + n) % n]
            return a + (b - a) * t
        }
    }

    /// Brightness from red, green and blue, as `Gray` makes it.
    static let luma = SIMD3<Float>(0.2126, 0.7152, 0.0722)
    /// How busy a point's bands may be, as their brightness variances added, in 8-bit levels squared: a plain wall's grain adds up to about 15 and keeps a weight near 0.93, a poster's edge is in the thousands and gets about 0.
    static let busy: Float = 200
    /// How far a channel's gain may stray from the brightness gain.
    static let tint: Float = 0.15

    static func edgeRatios(room px: UnsafePointer<UInt8>, stride: Int, width w: Int, height h: Int, real: [UInt8], box: (x: Int, y: Int, w: Int, h: Int)) -> Ratios {
        let H = Double(h), depth = max(1, Int((0.01 * H).rounded())), gap = max(2, Int((0.002 * H).rounded())), step = max(1.0, H / 270)
        let (bx, by, bw, bh) = box
        /// The mean of red, green and blue over a rect of `bytes`, cut to `limit`, and the variance of its brightness. nil: nothing left.
        func band(_ bytes: UnsafePointer<UInt8>, _ rowBytes: Int, _ limit: (Int, Int), _ x: Int, _ y: Int, _ rw: Int, _ rh: Int) -> (mean: SIMD3<Float>, busy: Float)? {
            let xa = max(0, x), ya = max(0, y), xb = min(limit.0, x + rw), yb = min(limit.1, y + rh)
            guard xb > xa, yb > ya else { return nil }
            var sum = SIMD3<Float>.zero, squares: Float = 0
            for yy in ya..<yb { for xx in xa..<xb {
                let i = yy * rowBytes + xx * 4, c = SIMD3(Float(bytes[i]), Float(bytes[i + 1]), Float(bytes[i + 2]))
                sum += c
                let y = simd_dot(c, luma)
                squares += y * y
            } }
            let n = Float((xb - xa) * (yb - ya)), mean = sum / n, y = simd_dot(mean, luma)
            return (mean, max(0, squares / n - y * y))
        }
        /// One point: its brightness gain, the color part (each channel's gain over the brightness gain, less 1) and how much it is trusted.
        struct Point { var gain: Float, color: SIMD3<Float>, trust: Float }
        var points: [Point] = [], counts: [Int] = []
        real.withUnsafeBufferPointer { f in
            guard let fp = f.baseAddress else { return }
            // Inside: the frame, its top left at 0. Outside: the room, from the picture's top left.
            func add(_ inside: (Int, Int, Int, Int), _ outside: (Int, Int, Int, Int)) {
                guard let i = band(fp, bw * 4, (bw, bh), inside.0, inside.1, inside.2, inside.3),
                      let o = band(px, stride, (w, h), outside.0, outside.1, outside.2, outside.3) else { points.append(Point(gain: 1, color: .zero, trust: 0)); return }
                let gain = min(max((simd_dot(i.mean, luma) + 2) / (simd_dot(o.mean, luma) + 2), 0.5), 2)
                var color = (i.mean + 2) / (o.mean + 2) / gain - 1
                // No change in brightness from the color part, and no channel more than `tint` off; the color's direction is kept.
                color -= SIMD3(repeating: simd_dot(color, luma))
                let most = simd_reduce_max(simd_abs(color))
                if most > tint { color *= tint / most }
                points.append(Point(gain: gain, color: color, trust: exp(-(i.busy + o.busy) / busy)))
            }
            for (side, length) in [bw, bh, bw, bh].enumerated() {
                let n = max(1, Int((Double(length) / step).rounded()))
                counts.append(n)
                for j in 0..<n {
                    guard side != 2 else { points.append(Point(gain: 1, color: .zero, trust: 0)); continue }
                    // Each point covers a...b along its side, clockwise.
                    let a = j * length / n, b = (j + 1) * length / n, s = b - a
                    switch side {
                    case 0: add((a, 0, s, depth), (bx + a, by - gap - depth, s, depth))
                    case 1: add((bw - depth, a, depth, s), (bx + bw + gap, by + a, depth, s))
                    case 2: add((bw - b, bh - depth, s, depth), (bx + bw - b, by + bh + gap, s, depth))
                    default: add((0, bh - b, depth, s), (bx - gap - depth, by + bh - b, depth, s))
                    }
                }
            }
        }
        // Around the loop, each point the trusted mean of its neighbors. Where under a tenth of a full plain neighborhood is trusted, it goes that much of the way back to 1.
        let n = points.count, sigma = 0.06 * H / step, radius = min(n / 2, Int((3 * sigma).rounded(.up)))
        var kernel = (-radius...radius).map { Float(exp(-Double($0 * $0) / (2 * sigma * sigma))) }
        let total = kernel.reduce(0, +)
        kernel = kernel.map { $0 / total }
        var values = [SIMD3<Float>](repeating: .one, count: n)
        for i in 0..<n {
            var gain: Float = 0, color = SIMD3<Float>.zero, weight: Float = 0
            for (j, k) in kernel.enumerated() {
                let p = points[((i + j - radius) % n + n) % n], q = p.trust * k
                gain += p.gain * q; color += p.color * q; weight += q
            }
            guard weight > 1e-6 else { continue }
            let sure = min(1, weight / 0.1)
            values[i] = (1 + (gain / weight - 1) * sure) * (1 + color / weight * sure)
        }
        return Ratios(counts: counts, values: values)
    }

    /// The gain for red, green and blue at the center of each `cell` x `cell` square of the picture, one plane each, the top row first.
    /// At a point, the nearest point of `box` and the distance t to it: 1 + (ratio - 1) * w, w a smoothstep from 1 at t = 0 to 0 at t = `reach`. Inside the box t is 0.
    /// 1 at and below the box's bottom: nothing under the frame is evened.
    static func gainField(ratio: Ratios, box: CGRect, width: Int, height: Int, cell k: Int, reach: Double) -> (width: Int, height: Int, planes: [[Float]]) {
        let gw = max(2, (width + k - 1) / k), gh = max(2, (height + k - 1) / k)
        var planes = [[Float]](repeating: [Float](repeating: 1, count: gw * gh), count: 3)
        let x0 = Double(box.minX), y0 = Double(box.minY), x1 = Double(box.maxX), y1 = Double(box.maxY), bw = x1 - x0, bh = y1 - y0
        for j in 0..<gh { for i in 0..<gw {
            let x = (Double(i) + 0.5) * Double(k), y = (Double(j) + 0.5) * Double(k)
            guard y < y1 else { continue }
            let cx = min(max(x, x0), x1), cy = min(max(y, y0), y1), t = hypot(x - cx, y - cy)
            guard t < reach else { continue }
            let u = 1 - t / reach, weight = Float(u * u * (3 - 2 * u))
            // The side the nearest point is on; inside the box, the nearest side.
            let side: Int
            if t > 0 { side = cy == y0 && cx < x1 ? 0 : cx == x1 && cy < y1 ? 1 : cy == y1 && cx > x0 ? 2 : 3 }
            else { let d = [cy - y0, x1 - cx, y1 - cy, cx - x0]; side = d.indices.min { d[$0] < d[$1] } ?? 0 }
            let along = [cx - x0, cy - y0, x1 - cx, y1 - cy][side]
            let g = 1 + (ratio.at(side: side, along: along, length: side % 2 == 0 ? bw : bh) - 1) * weight
            for c in 0..<3 { planes[c][j * gw + i] = g[c] }
        } }
        return (gw, gh, planes)
    }

    /// Multiplies each pixel's red, green and blue by the gain, spread bilinearly from the cell centers, rounded and held to 0...255. Alpha is left as it is.
    /// Only the rows above `rows` (from the top); the rest are left as they are. nil: every row.
    static func apply(_ gain: (width: Int, height: Int, planes: [[Float]]), cell k: Int, to px: UnsafeMutablePointer<UInt8>, stride: Int, width w: Int, height h: Int, rows: Int? = nil) {
        let gw = gain.width, gh = gain.height
        // Where each column falls between cell centers, for vDSP_vlint: the whole part is the center to its left, the fraction the way to the next.
        let last = Double(gw - 1) - 1e-3, cell = Double(k)
        let columns = (0..<w).map { x -> Float in Float(min(max((Double(x) + 0.5) / cell - 0.5, 0), last)) }
        var line = [Float](repeating: 0, count: gw), row = [Float](repeating: 0, count: w), value = [Float](repeating: 0, count: w)
        var low: Float = 0, high: Float = 255
        for y in 0..<min(h, rows ?? h) {
            let fy = min(max((Double(y) + 0.5) / cell - 0.5, 0), Double(gh - 1)), j = min(Int(fy), gh - 2)
            var ty = Float(fy - Double(j))
            let out = px + y * stride
            for c in 0..<3 {
                gain.planes[c].withUnsafeBufferPointer { p in
                    guard let at = p.baseAddress else { return }
                    vDSP_vintb(at + j * gw, 1, at + (j + 1) * gw, 1, &ty, &line, 1, vDSP_Length(gw))
                }
                vDSP_vlint(line, columns, 1, &row, 1, vDSP_Length(w), vDSP_Length(gw))
                vDSP_vfltu8(out + c, 4, &value, 1, vDSP_Length(w))
                vDSP_vmul(value, 1, row, 1, &value, 1, vDSP_Length(w))
                vDSP_vclip(value, 1, &low, &high, &value, 1, vDSP_Length(w))
                vDSP_vfixru8(value, 1, out + c, 4, vDSP_Length(w))
            }
        }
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
