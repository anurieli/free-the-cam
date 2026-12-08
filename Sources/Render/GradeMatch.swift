import CoreGraphics
import Foundation
import simd

extension GradeTools {
    /// The five main colors of a picture, dark to light. The same picture always gives the same colors.
    package static func palette(of image: CGImage) -> [[Double]] {
        let labs = pixels(image, width: 48).map(lab).sorted { $0.x < $1.x }
        guard labs.count >= 5 else { return [] }
        var centers = [0.1, 0.3, 0.5, 0.7, 0.9].map { labs[min(labs.count - 1, Int($0 * Double(labs.count)))] }
        for _ in 0..<12 {
            var sums = [V](repeating: .zero, count: 5), counts = [Float](repeating: 0, count: 5)
            for p in labs {
                var best = 0, distance = Float.infinity
                for (i, c) in centers.enumerated() { let d = simd_distance_squared(p, c); if d < distance { distance = d; best = i } }
                sums[best] += p
                counts[best] += 1
            }
            for i in 0..<5 where counts[i] > 0 { centers[i] = sums[i] / counts[i] }
        }
        return centers.sorted { $0.x < $1.x }.map { c in let o = fit(c); return [Double(o.x), Double(o.y), Double(o.z)] }
    }

    /// .cube text that gives `frame` the color of `photo`: Lab mean and spread, a soft tone curve, and skin moved less.
    package static func matchCube(_ frame: CGImage, to photo: CGImage) -> String {
        let f = pixels(frame).map(lab).filter { $0.x > 2 }, p = pixels(photo).map(lab).filter { $0.x > 2 }
        let colors = palette(of: photo)
        var out = "TITLE \"Matched look\"\n" + (colors.isEmpty ? "" : palette(colors))
        out += "LUT_3D_SIZE \(points)\nDOMAIN_MIN 0 0 0\nDOMAIN_MAX 1 1 1\n"
        guard f.count > 16, p.count > 16 else { return out + text { $0 } }
        func stats(_ v: [V]) -> (a: Float, b: Float, sa: Float, sb: Float) {
            let n = Float(v.count), ma = v.reduce(0) { $0 + $1.y } / n, mb = v.reduce(0) { $0 + $1.z } / n
            return (ma, mb, sqrtf(v.reduce(0) { $0 + ($1.y - ma) * ($1.y - ma) } / n), sqrtf(v.reduce(0) { $0 + ($1.z - mb) * ($1.z - mb) } / n))
        }
        let from = stats(f), to = stats(p)
        let ra = min(max(to.sa / max(from.sa, 0.5), 0.6), 1.6), rb = min(max(to.sb / max(from.sb, 0.5), 0.6), 1.6)
        let curve = toneCurve(f.map(\.x).sorted(), p.map(\.x).sorted())
        return out + text { enc in
            let l = lab(enc), fade = edges(l.x) * (1 - 0.8 * skin(l))
            let a = l.y + ((l.y - from.a) * ra + to.a - l.y) * fade, b = l.z + ((l.z - from.b) * rb + to.b - l.z) * fade
            return fit(V(curve(l.x), a, b))
        }
    }

    /// Histogram matching, smoothed and kept from getting steep or flat.
    static func toneCurve(_ from: [Float], _ to: [Float]) -> (Float) -> Float {
        let steps = 40, h = 100 / Float(steps)
        var y = (0...steps).map { i -> Float in
            let x = Float(i) * h
            var low = 0, high = from.count
            while low < high { let mid = (low + high) / 2; if from[mid] <= x { low = mid + 1 } else { high = mid } }
            return mix(x, percentile(to, Float(low) / Float(from.count)), 0.95)
        }
        for _ in 0..<2 {
            y = y.indices.map { i in
                func at(_ k: Int) -> Float { y[min(max(k, 0), steps)] }
                return (at(i - 2) + 4 * at(i - 1) + 6 * at(i) + 4 * at(i + 1) + at(i + 2)) / 16
            }
        }
        y[0] = 0
        y[steps] = 100
        var d = (0..<steps).map { y[$0 + 1] - y[$0] }
        for _ in 0..<10 {
            d = d.map { min(max($0, 0.4 * h), 3 * h) }
            let sum = d.reduce(0, +)
            d = d.map { $0 * 100 / sum }
        }
        var ys: [Float] = [0]
        for v in d { ys.append(ys[ys.count - 1] + v) }
        return { x in
            let t = min(max(x, 0), 100) / h, i = min(Int(t), steps - 1)
            return ys[i] + (ys[i + 1] - ys[i]) * (t - Float(i))
        }
    }
}
