import CoreGraphics
import Foundation
import CoreImage
import CoreText
import Document

/// A caption built line by line as it is said: each line as large as it matters, numbers largest, the key word big, small joining words small.
/// Only for the kits, which have accents. The words fill in as they come, so one image is kept for each count of words lit.
final class StackedCaption: @unchecked Sendable {
    enum Weight { case number, key, plain, connector
        var scale: Double {
            switch self { case .number: 1.8; case .key: 1.4; case .plain: 1; case .connector: 0.62 }
        }
    }
    struct Token: Equatable { let text: String; let accent: Bool }
    struct Line: Equatable {
        var words: [Token], weight: Weight
        var text: String { words.map(\.text).joined(separator: " ") }
    }

    static let connectors: Set<String> = ["a", "an", "the", "of", "to", "and", "or", "but", "in", "on", "for", "than", "more", "is", "it", "that"]
    /// The last word is lit by this much of the caption's length.
    static let spoken = 0.85

    let lines: [Line]
    private let style: CaptionStyle, accent: CaptionStyle.Accent, box: CGSize, length: Double
    /// When each word lights, in seconds into the caption: by its share of the letters.
    private let times: [Double]
    private let lock = NSLock()
    private var made: [Int: CIImage] = [:]

    init?(_ l: Layer, size: CGSize) {
        let style = CaptionStyle(l.style)
        guard l.kind == .caption, l.stacked, let accent = style.accent else { return nil }
        let lines = Self.lines(l.words ?? "")
        let count = lines.reduce(0) { $0 + $1.words.count }
        guard count > 0 else { return nil }
        self.lines = lines
        self.style = style
        self.accent = accent
        box = CGSize(width: l.box.width * size.width, height: l.box.height * size.height)
        length = max(l.length, 0.1)
        // Word `i` lights once the letters before it are said, so the first is lit at once and the last at 85%.
        let weights = lines.flatMap(\.words).map { Double(max($0.text.count, 1)) }
        let before = weights.dropLast().reduce(0, +)
        var said = 0.0, times: [Double] = []
        for w in weights {
            times.append(before > 0 ? Self.spoken * l.length * said / before : 0)
            said += w
        }
        self.times = times
    }

    /// How many words are lit `t` seconds in. nil: all.
    func lit(at t: Double?) -> Int {
        guard let t else { return times.count }
        return times.filter { $0 <= t + 0.0001 }.count
    }

    func image(at t: Double?) -> CIImage? { image(lit: lit(at: t)) }

    func image(lit: Int) -> CIImage? {
        lock.lock()
        defer { lock.unlock() }
        if let have = made[lit] { return have }
        guard let new = render(lit: lit) else { return nil }
        made[lit] = new
        return new
    }

    // MARK: Breaking into lines

    /// Every accent (a starred word, or one with a digit) on a line of its own, and the plain words between them in lines of up to three, never one word alone if it can be avoided.
    static func lines(_ string: String) -> [Line] {
        let (plain, marks) = LayerDraw.accents(in: string)
        let u = Array(plain.utf16)
        var words: [Token] = [], i = 0
        while i < u.count {
            guard ![9, 10, 32].contains(u[i]) else { i += 1; continue }
            var j = i
            while j < u.count, ![9, 10, 32].contains(u[j]) { j += 1 }
            let range = NSRange(location: i, length: j - i)
            words.append(Token(text: String(decoding: u[i..<j], as: UTF16.self), accent: marks.contains { NSIntersectionRange($0, range).length > 0 }))
            i = j
        }
        var out: [Line] = [], group: [Token] = []
        func flush() {
            var at = 0
            for n in sizes(group.count) {
                let part = Array(group[at..<at + n])
                at += n
                out.append(Line(words: part, weight: part.allSatisfy { connectors.contains(bare($0.text)) } ? .connector : .plain))
            }
            group = []
        }
        for w in words {
            if w.accent {
                flush()
                out.append(Line(words: [w], weight: w.text.contains { $0.isNumber } ? .number : .key))
            } else { group.append(w) }
        }
        flush()
        return out
    }

    private static func bare(_ s: String) -> String { s.lowercased().trimmingCharacters(in: .punctuationCharacters) }

    /// Line sizes for `n` plain words: threes, with a leftover of one taken back into twos.
    private static func sizes(_ n: Int) -> [Int] {
        guard n > 0 else { return [] }
        var out = [Int](repeating: 3, count: n / 3)
        switch n % 3 {
        case 2: out.append(2)
        case 1: if out.isEmpty { out = [1] } else { out.removeLast(); out += [2, 2] }
        default: break
        }
        return out
    }

    // MARK: Drawing

    private struct Built { let line: CTLine, ascent: Double, descent: Double, width: Double, accents: [NSRange] }

    private func render(lit: Int) -> CIImage? {
        CaptionFonts.register()
        let w = Int(box.width.rounded(.up)), h = Int(box.height.rounded(.up))
        guard w > 4, h > 4, w < 10000, h < 10000,
              let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        let base = Double(h) * 0.2, white = CGColor(red: 1, green: 1, blue: 1, alpha: 1), dim = CGColor(red: 1, green: 1, blue: 1, alpha: 0.2)
        func build(_ k: Double) -> [Built] {
            var index = 0
            return lines.map { line in
                let size = base * k * line.weight.scale, text = line.text
                let made = NSMutableAttributedString(string: text, attributes: [
                    .init(kCTFontAttributeName as String): CTFontCreateWithName(style.font as CFString, size, nil), .init(kCTForegroundColorAttributeName as String): white,
                ])
                var at = 0, accents: [NSRange] = []
                for word in line.words {
                    let range = NSRange(location: at, length: word.text.utf16.count)
                    at += range.length + 1
                    let on = index < lit
                    index += 1
                    if word.accent {
                        made.addAttributes([.init(kCTFontAttributeName as String): CTFontCreateWithName(accent.font as CFString, size * accent.scale, nil), .init(kCTForegroundColorAttributeName as String): on ? accent.color : dim], range: range)
                        if on { accents.append(range) }
                    } else if !on {
                        made.addAttribute(.init(kCTForegroundColorAttributeName as String), value: dim, range: range)
                    }
                }
                let ct = CTLineCreateWithAttributedString(made)
                var ascent: CGFloat = 0, descent: CGFloat = 0, gap: CGFloat = 0
                let width = CTLineGetTypographicBounds(ct, &ascent, &descent, &gap)
                return Built(line: ct, ascent: Double(ascent), descent: Double(descent), width: width, accents: accents)
            }
        }
        func height(_ b: [Built], _ k: Double) -> Double { b.reduce(0) { $0 + $1.ascent + $1.descent } + base * k * 0.1 * Double(max(b.count - 1, 0)) }
        // Measured at the base, then the whole block made smaller to fit: every line by the same share.
        let natural = build(1)
        let wide = natural.map(\.width).max() ?? 1, tall = height(natural, 1)
        let k = min(1, Double(w) * 0.94 / max(wide, 1), Double(h) * 0.9 / max(tall, 1))
        let built = build(k), total = height(built, k)
        var top = (Double(h) + total) / 2
        var places: [(Built, CGPoint)] = []
        for b in built {
            places.append((b, CGPoint(x: (Double(w) - b.width) / 2, y: top - b.ascent)))
            top -= b.ascent + b.descent + base * k * 0.1
        }
        if let pill = accent.pill {
            c.setShadow(offset: .zero, blur: 0, color: nil)
            c.setFillColor(pill)
            for (b, at) in places {
                for r in b.accents {
                    let x1 = CTLineGetOffsetForStringIndex(b.line, r.location, nil), x2 = CTLineGetOffsetForStringIndex(b.line, r.location + r.length, nil)
                    let size = base * k, padX = size * 0.2, padY = size * 0.02
                    let rect = CGRect(x: at.x + min(x1, x2) - padX, y: at.y - b.descent - padY, width: abs(x2 - x1) + padX * 2, height: b.ascent + b.descent + padY * 2)
                    c.addPath(CGPath(roundedRect: rect, cornerWidth: rect.height * 0.3, cornerHeight: rect.height * 0.3, transform: nil))
                    c.fillPath()
                }
            }
        }
        // Only a soft shadow, to keep it readable on a bright picture.
        c.setShadow(offset: .init(width: 0, height: -base * k * 0.03), blur: base * k * 0.18, color: CGColor(red: 0, green: 0, blue: 0, alpha: 0.75))
        for (b, at) in places {
            c.textPosition = at
            CTLineDraw(b.line, c)
        }
        return c.makeImage().map { CIImage(cgImage: $0) }
    }
}
