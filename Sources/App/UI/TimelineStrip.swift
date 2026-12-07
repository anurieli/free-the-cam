import Document
import SwiftUI
import Transcription

/// What the recording bar shows besides the take itself.
struct RecordingBar {
    struct Picture { let image: CGImage, t: Double }
    struct Level { let t: Double, db: Float }

    /// At most this much is drawn large.
    static let seconds = 90.0

    var words: Transcriber.Ready?
    var said: [Word] = []
    var sentences: [ClosedRange<Double>] = []
    /// Mic levels, when there are no words.
    var sound: [Level] = []
    var pictures: [Picture] = []
    /// What Scrap would cut if it was pressed now.
    var next: ClosedRange<Double>?
    /// What Scrap just cut. Pressing it again cuts `next` too.
    var done: ClosedRange<Double>?

    func text(in span: ClosedRange<Double>) -> String { said.filter { span.contains($0.middle) }.map(\.text).joined(separator: " ") }
}

/// The take as it is recorded. Large: the last part, a block for each sentence with its words. Thin: all of it.
struct TimelineStrip: View {
    let model: AppModel
    @ObservedObject var clock: ClockModel
    @Environment(\.fit) private var fit
    /// Where the large part started when a drag began. It stays there until the drag ends.
    @State private var held: Double?

    static let perSecond = 40.0
    private let ruler = 15.0, whole = 10.0
    private var pictures: Double { fit < 0.8 ? 0 : 34 }
    private var text: Double { fit < 0.8 ? 34 : 50 }
    private var large: Double { ruler + pictures + text }

    private func start(_ width: Double) -> Double { held ?? max(0, (clock.take?.duration ?? 0) - (width - 4) / Self.perSecond) }

    var body: some View {
        VStack(spacing: 3) {
            GeometryReader { geo in
                Canvas { draw($0, $1) }
                    .contentShape(Rectangle())
                    .gesture(drag(geo.size.width))
            }
            .frame(height: large + 4 + whole)
            caption.frame(height: 17)
        }
        .padding(.bottom, 3)
        .apart()
        .frame(height: large + 4 + whole + 3 + 17 + 3)
        .background(Color.panel)
        .howTo("The recording bar")
    }

    private func drag(_ width: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { drag in
                guard let length = clock.take?.duration, length > 0, width > 0 else { return }
                let big = drag.startLocation.y < large
                if big, held == nil { held = start(width) }
                let perPoint = big ? 1 / Self.perSecond : max(length, 30) / width
                let from = big ? start(width) : 0
                let moved = abs(drag.translation.width) < 2 ? 0 : Double(drag.translation.width)
                let grab = from + Double(drag.startLocation.x) * perPoint
                model.dragMark(from: grab, to: grab + moved * perPoint, tolerance: 6 * perPoint)
            }
            .onEnded { _ in
                held = nil
                model.endDrag()
            }
    }

    // MARK: Words below

    private var caption: some View {
        HStack(spacing: 10) {
            message.lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
            HStack(spacing: 8) {
                key(.blue, "Kept")
                key(.red, "Cut")
                key(Color(white: 0.5), "Muted")
            }
            .fixedSize()
        }
        .font(.system(size: 12))
        .foregroundStyle(.secondary)
        .padding(.horizontal, 6)
    }

    private func key(_ color: Color, _ name: String) -> some View {
        HStack(spacing: 3) {
            RoundedRectangle(cornerRadius: 2).fill(color.opacity(0.8)).frame(width: 9, height: 9)
            Text(name)
        }
    }

    @ViewBuilder private var message: some View {
        let bar = clock.bar
        if let done = bar.done {
            Text("Cut \(amount(done))").foregroundStyle(.red).bold() + Text("  X again cuts more. Cmd Z puts it back.")
        } else if let next = bar.next {
            Text("X cuts \(amount(next))").foregroundStyle(Color(red: 1, green: 0.6, blue: 0.55))
        } else if bar.words == .no {
            Text("Your sound shows here as you record. Seeing your words needs macOS 26.")
        } else if bar.words == .needsDownload {
            Text("Your sound shows here as you record. To see your words, get the transcript of any take once.")
        } else {
            Text("Your words show here as you record.")
        }
    }

    private func amount(_ span: ClosedRange<Double>) -> String {
        let said = clock.bar.text(in: span)
        return String(format: "%.1f s", span.upperBound - span.lowerBound) + (said.isEmpty ? "" : ": \u{201C}\(said)\u{201D}")
    }

    // MARK: Drawing

    private func draw(_ context: GraphicsContext, _ size: CGSize) {
        guard let take = clock.take, take.duration > 0 else { return }
        let from = start(size.width), to = from + size.width / Self.perSecond
        drawLarge(context, size, take, from, to)
        drawWhole(context, size, take, from, to)
    }

    private func drawLarge(_ context: GraphicsContext, _ size: CGSize, _ take: Take, _ from: Double, _ to: Double) {
        func x(_ t: Double) -> Double { (t - from) * Self.perSecond }
        let body = CGRect(x: 0, y: ruler, width: size.width, height: pictures + text)
        func box(_ a: Double, _ b: Double, inset: Double = 0) -> CGRect {
            CGRect(x: x(a), y: body.minY + inset, width: max(2, (b - a) * Self.perSecond - 2), height: body.height - inset * 2)
        }

        for second in stride(from: (from / 5).rounded(.up) * 5, through: to, by: 5) {
            context.fill(Path(CGRect(x: x(second), y: ruler - 4, width: 1, height: 4)), with: .color(.gray))
            context.draw(Text(Self.time(second)).font(.system(size: 10).monospacedDigit()).foregroundColor(.gray),
                         at: CGPoint(x: x(second) + 4, y: 6), anchor: .leading)
        }

        let cuts = take.marks.compactMap { mark -> ClosedRange<Double>? in
            if case let .cut(a, b, _, _) = mark { return a...max(a, b) } else { return nil }
        }
        let sentences = clock.bar.sentences.isEmpty ? [0...take.duration] : clock.bar.sentences
        for s in sentences where s.upperBound > from {
            context.fill(Path(roundedRect: box(s.lowerBound, s.upperBound), cornerRadius: 5), with: .color(.blue.opacity(0.45)))
        }
        if pictures > 0 {
            for p in clock.bar.pictures where p.t > from - 3 && p.t <= take.duration {
                let width = pictures * Double(p.image.width) / Double(max(1, p.image.height))
                var clipped = context
                clipped.clip(to: Path(box(p.t, min(p.t + 1.5, take.duration))))
                clipped.draw(Image(decorative: p.image, scale: 1), in: CGRect(x: x(p.t), y: body.minY, width: width, height: pictures))
            }
        }
        for m in take.mutes where m.end > from {
            context.fill(Path(box(m.start, m.end)), with: .color(Color(white: 0.45)))
            context.draw(Text("Muted").font(.system(size: 11)), at: CGPoint(x: box(m.start, m.end).midX, y: body.midY))
        }
        for c in cuts where c.upperBound > from {
            context.fill(Path(roundedRect: box(c.lowerBound, c.upperBound), cornerRadius: 5), with: .color(.red.opacity(0.55)))
        }
        if let next = clock.bar.next {
            let path = Path(roundedRect: box(next.lowerBound, next.upperBound, inset: 1), cornerRadius: 5)
            if clock.aiming { context.fill(path, with: .color(.red.opacity(0.4))) }
            context.stroke(path, with: .color(.red), style: .init(lineWidth: 2, dash: [5, 3]))
        }

        let words = Rows(y: body.maxY - text, height: text)
        for level in clock.bar.sound where level.t >= from {
            let height = words.height * Double(min(1, max(0.03, (level.db + 60) / 50)))
            context.fill(Path(CGRect(x: x(level.t), y: words.y + (words.height - height) / 2, width: 1.2, height: height)), with: .color(.white.opacity(0.7)))
        }
        for s in sentences where s.upperBound > from {
            let said = clock.bar.said.filter { word in
                s.contains(word.middle) && !take.mutes.contains { word.middle > $0.start && word.middle < $0.end }
            }
            guard !said.isEmpty else { continue }
            let line = said.reduce(Text("")) { text, word in
                let gone = cuts.contains { $0.contains(word.middle) }
                let aimed = clock.aiming && clock.bar.next?.contains(word.middle) == true
                return text + Text(word.text).strikethrough(gone || aimed).foregroundColor(gone || aimed ? Color(red: 1, green: 0.75, blue: 0.7) : .white) + Text(" ")
            }
            let frame = box(s.lowerBound, s.upperBound)
            var clipped = context
            clipped.clip(to: Path(frame))
            // The start of a long sentence has scrolled away: its words stay where they were said.
            clipped.draw(line.font(.system(size: 12, weight: .medium)),
                         in: CGRect(x: frame.minX + 5, y: words.y + 2, width: max(8, frame.width - 8), height: words.height - 2))
        }

        for segment in take.segments.dropFirst() where segment.start > from {
            context.fill(Path(CGRect(x: x(segment.start) - 2, y: body.minY, width: 2, height: body.height)), with: .color(.yellow))
        }
        for case let .keeper(at) in take.marks where at > from {
            context.draw(Text(Image(systemName: "star.fill")).font(.system(size: 14)).foregroundColor(.yellow), at: CGPoint(x: max(9, x(at)), y: body.minY + 9))
        }
        if let span = clock.selected, span.upperBound >= from {
            let frame = span.lowerBound == span.upperBound
                ? CGRect(x: x(span.lowerBound) - 11, y: body.minY, width: 22, height: 19) : box(span.lowerBound, span.upperBound, inset: 1)
            context.stroke(Path(roundedRect: frame, cornerRadius: 4), with: .color(.white), lineWidth: 2)
        }
        context.fill(Path(CGRect(x: x(take.duration) - 1, y: 0, width: 2, height: large)), with: .color(.white))
    }

    private struct Rows { let y: Double, height: Double }

    private func drawWhole(_ context: GraphicsContext, _ size: CGSize, _ take: Take, _ from: Double, _ to: Double) {
        let scale = size.width / max(take.duration, 30), y = large + 4
        func block(_ a: Double, _ b: Double, _ color: Color) {
            context.fill(Path(CGRect(x: a * scale, y: y + 2, width: max(1.5, (b - a) * scale), height: whole - 4)), with: .color(color))
        }
        for s in take.segments { block(s.start, s.end, .blue.opacity(0.7)) }
        for m in take.mutes { block(m.start, m.end, Color(white: 0.5)) }
        for mark in take.marks { if case let .cut(a, b, _, _) = mark { block(a, b, .red) } }
        for case let .keeper(at) in take.marks { block(at, at, .yellow) }
        // The part shown large.
        if from > 0 {
            let frame = CGRect(x: from * scale, y: y, width: (min(to, take.duration) - from) * scale, height: whole)
            context.stroke(Path(roundedRect: frame, cornerRadius: 2), with: .color(.white), lineWidth: 1.5)
        }
    }

    private static func time(_ t: Double) -> String { String(format: "%d:%02d", Int(t) / 60, Int(t) % 60) }
}
