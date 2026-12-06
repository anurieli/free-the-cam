import CoreImage
import Foundation

/// Hides part of the picture for a while. Times are seconds in the recording, places are fractions of the frame from the top left.
struct Blur: Codable, Equatable, Identifiable {
    enum Shape: String, Codable, CaseIterable { case box, round, oval, drawn }

    struct Point: Codable, Equatable { var x: Double, y: Double }

    struct Box: Codable, Equatable {
        var x: Double, y: Double, width: Double, height: Double

        func mixed(with b: Box, _ k: Double) -> Box {
            Box(x: x + (b.x - x) * k, y: y + (b.y - y) * k, width: width + (b.width - width) * k, height: height + (b.height - height) * k)
        }

        func moved(_ dx: Double, _ dy: Double) -> Box {
            // Some of it always stays in the picture.
            Box(x: min(max(x + dx, 0.02 - width), 0.98), y: min(max(y + dy, 0.02 - height), 0.98), width: width, height: height)
        }
    }

    /// Where it is at a moment. In between, it glides.
    struct Key: Codable, Equatable { var at: Double, box: Box }

    var id = UUID()
    var start: Double, end: Double
    var shape: Shape
    /// A drawn shape's corners, as fractions of its box.
    var points: [Point] = []
    /// 0 to 1.
    var strength = 0.5
    var feather = 0.2
    var pixels = false
    /// Moving it at another time adds a place, instead of changing the only one.
    var moves = false
    var keys: [Key]

    init(_ shape: Shape, box: Box, points: [Point] = [], from start: Double, to end: Double) {
        self.shape = shape
        self.points = points
        self.start = start
        self.end = end
        keys = [.init(at: start, box: box)]
    }

    /// `corners` are places in the frame.
    init(drawn corners: [Point], from start: Double, to end: Double) {
        let xs = corners.map(\.x), ys = corners.map(\.y)
        let box = Box(x: xs.min() ?? 0, y: ys.min() ?? 0, width: max((xs.max() ?? 0) - (xs.min() ?? 0), 0.001), height: max((ys.max() ?? 0) - (ys.min() ?? 0), 0.001))
        self.init(.drawn, box: box, points: corners.map { Point(x: ($0.x - box.x) / box.width, y: ($0.y - box.y) / box.height) }, from: start, to: end)
    }

    func covers(_ t: Double) -> Bool { t >= start - 0.001 && t < end + 0.001 }

    func box(at t: Double) -> Box {
        guard let first = keys.first, let last = keys.last else { return Box(x: 0, y: 0, width: 1, height: 1) }
        guard t > first.at else { return first.box }
        guard let i = keys.firstIndex(where: { $0.at >= t }), i > 0 else { return last.box }
        let a = keys[i - 1], b = keys[i]
        return a.box.mixed(with: b.box, (t - a.at) / max(b.at - a.at, 0.0001))
    }

    static let sameMoment = 0.02

    mutating func place(_ box: Box, at t: Double) {
        if !moves {
            keys = [.init(at: start, box: box)]
        } else if let i = keys.firstIndex(where: { abs($0.at - t) < Self.sameMoment }) {
            keys[i].box = box
        } else {
            keys.append(.init(at: t, box: box))
            keys.sort { $0.at < $1.at }
        }
    }

    /// Off keeps only where it is now.
    mutating func setMoves(_ on: Bool, at t: Double) {
        let now = box(at: t)
        moves = on
        keys = [.init(at: on ? t : start, box: now)]
    }

    mutating func removeKey(at t: Double) {
        guard keys.count > 1 else { return }
        keys.removeAll { abs($0.at - t) < Self.sameMoment }
    }

    mutating func shift(_ seconds: Double, in length: Double) {
        let by = min(max(seconds, -start), max(length - end, 0))
        start += by
        end += by
        for i in keys.indices { keys[i].at += by }
    }

    mutating func moveEnd(start atStart: Bool, to t: Double, in length: Double) {
        if atStart { start = max(0, min(t, end - 0.1)) } else { end = min(length, max(t, start + 0.1)) }
    }

    /// In a frame of this size, from the top left.
    func path(at t: Double, in frame: CGSize) -> CGPath {
        let b = box(at: t)
        let r = CGRect(x: b.x * frame.width, y: b.y * frame.height, width: b.width * frame.width, height: b.height * frame.height)
        switch shape {
        case .drawn where points.count > 2:
            let path = CGMutablePath()
            path.addLines(between: points.map { CGPoint(x: r.minX + $0.x * r.width, y: r.minY + $0.y * r.height) })
            path.closeSubpath()
            return path
        case .box, .drawn: return CGPath(rect: r, transform: nil)
        case .round:
            let radius = min(r.width, r.height) * 0.2
            return CGPath(roundedRect: r, cornerWidth: radius, cornerHeight: radius, transform: nil)
        case .oval: return CGPath(ellipseIn: r, transform: nil)
        }
    }

    // MARK: Drawing

    static func draw(_ blurs: [Blur], at t: Double, on picture: CIImage, size: CGSize) -> CIImage {
        blurs.filter { $0.covers(t) }.reduce(picture) { $1.draw(at: t, on: $0, size: size) }
    }

    private func draw(at t: Double, on picture: CIImage, size: CGSize) -> CIImage {
        let whole = CGRect(origin: .zero, size: size), short = min(size.width, size.height)
        let soft = feather * short * 0.04
        guard var mask = mask(at: t, size: size, around: soft * 4) else { return picture }
        if soft > 0.5 {
            // The soft edge is outside the shape. Inside, everything stays hidden.
            let edge = mask.applyingGaussianBlur(sigma: soft).applyingFilter("CIColorMatrix", parameters: ["inputAVector": CIVector(x: 0, y: 0, z: 0, w: 2)])
                .applyingFilter("CIColorClamp")
            mask = mask.composited(over: edge)
        }
        let all = picture.clampedToExtent()
        let hidden = pixels
            ? all.applyingFilter("CIPixellate", parameters: [kCIInputCenterKey: CIVector(x: 0, y: 0), kCIInputScaleKey: short * (0.015 + 0.06 * strength)])
            : all.applyingGaussianBlur(sigma: short * (0.012 + 0.05 * strength))
        return hidden.cropped(to: whole).applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: picture, kCIInputMaskImageKey: mask,
        ]).cropped(to: whole)
    }

    /// White where it hides, clear elsewhere.
    private func mask(at t: Double, size: CGSize, around: CGFloat) -> CIImage? {
        var flip = CGAffineTransform(a: 1, b: 0, c: 0, d: -1, tx: 0, ty: size.height)
        guard let path = path(at: t, in: size).copy(using: &flip) else { return nil }
        let area = path.boundingBox.intersection(CGRect(origin: .zero, size: size).insetBy(dx: -around, dy: -around)).integral
        guard !area.isNull, area.width >= 1, area.height >= 1 else { return nil }
        let k = min(1, 1024 / max(area.width, area.height))
        let w = Int((area.width * k).rounded(.up)), h = Int((area.height * k).rounded(.up))
        guard let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.scaleBy(x: CGFloat(w) / area.width, y: CGFloat(h) / area.height)
        c.translateBy(x: -area.minX, y: -area.minY)
        c.addPath(path)
        c.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        c.fillPath()
        guard let image = c.makeImage() else { return nil }
        return CIImage(cgImage: image).transformed(by: CGAffineTransform(scaleX: area.width / CGFloat(w), y: area.height / CGFloat(h))
            .concatenating(CGAffineTransform(translationX: area.minX, y: area.minY)))
    }
}

extension Timeline {
    var hidden: [Blur] { blurs ?? [] }

    func blur(_ id: UUID) -> Blur? { hidden.first { $0.id == id } }

    mutating func changeBlur(_ id: UUID, _ body: (inout Blur) -> Void) {
        guard let i = hidden.firstIndex(where: { $0.id == id }) else { return }
        body(&blurs![i])
    }

    mutating func removeBlur(_ id: UUID) {
        blurs?.removeAll { $0.id == id }
        if hidden.isEmpty { blurs = nil }
    }

    /// Which row each blur is on, so none overlap on the timeline.
    var blurRows: [(blur: Blur, row: Int)] {
        var ends: [Double] = []
        return hidden.sorted { $0.start < $1.start }.map { b in
            let row = ends.firstIndex { $0 <= b.start } ?? ends.count
            if row == ends.count { ends.append(b.end) } else { ends[row] = b.end }
            return (b, row)
        }
    }
}
