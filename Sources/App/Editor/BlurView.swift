import Document
import Editing
import SwiftUI

extension Blur.Shape {
    var label: String {
        switch self {
        case .box: return "Box"
        case .round: return "Rounded box"
        case .oval: return "Oval"
        case .drawn: return "Draw it"
        }
    }

    var icon: String {
        switch self {
        case .box: return "rectangle"
        case .round: return "rectangle.roundedtop"
        case .oval: return "oval"
        case .drawn: return "scribble"
        }
    }
}

/// Over the picture: draws new blurs, and moves and reshapes the ones there.
struct BlurLayer: View {
    @ObservedObject var edit: EditorModel
    @ObservedObject var head: Playhead
    @State private var from: CGPoint?
    @State private var to: CGPoint?
    @State private var stroke: [CGPoint] = []

    var body: some View {
        GeometryReader { geo in
            let v = video(in: geo.size)
            if v.width > 1, !edit.original {
                ZStack(alignment: .topLeading) {
                    if let tool = edit.blurTool {
                        drawing(tool, v)
                    } else if !edit.playing {
                        ForEach(edit.timeline.hidden.filter { $0.covers(head.time) }) { shape($0, v) }
                    }
                }
                .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                .coordinateSpace(name: "blur")
            }
        }
        .onChange(of: edit.blurTool) { from = nil; to = nil; stroke = [] }
    }

    private func video(in size: CGSize) -> CGRect {
        let frame = edit.frameSize
        guard frame.width > 0, frame.height > 0 else { return .zero }
        let k = min(size.width / frame.width, size.height / frame.height)
        let w = frame.width * k, h = frame.height * k
        return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
    }

    private func place(_ p: CGPoint, _ v: CGRect) -> Blur.Point {
        .init(x: min(max((p.x - v.minX) / v.width, 0), 1), y: min(max((p.y - v.minY) / v.height, 0), 1))
    }

    private func spot(_ p: Blur.Point, _ v: CGRect) -> CGPoint { CGPoint(x: v.minX + p.x * v.width, y: v.minY + p.y * v.height) }

    // MARK: A new one

    @ViewBuilder private func drawing(_ tool: Blur.Shape, _ v: CGRect) -> some View {
        Color.black.opacity(0.001).contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("blur"))
                .onChanged { g in
                    if from == nil { from = g.startLocation; stroke = [g.startLocation] }
                    to = g.location
                    if let last = stroke.last, hypot(g.location.x - last.x, g.location.y - last.y) > 6 { stroke.append(g.location) }
                }
                .onEnded { g in
                    let dragged = hypot(g.translation.width, g.translation.height) > 8 || stroke.count > 3
                    defer { from = nil; to = nil; stroke = [] }
                    if tool == .drawn {
                        if dragged, edit.blurCorners.isEmpty {
                            edit.blurCorners = stroke.map { place($0, v) }
                            edit.finishDrawing()
                        } else if let last = edit.blurCorners.last.map({ spot($0, v) }), hypot(last.x - g.location.x, last.y - g.location.y) < 6 {
                            edit.finishDrawing()  // double-click
                        } else {
                            edit.blurCorners.append(place(g.location, v))
                        }
                    } else if dragged {
                        let a = place(g.startLocation, v), b = place(g.location, v)
                        edit.addBlur(tool, .init(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)))
                    }
                })
        Path { p in
            if tool == .drawn {
                p.addLines(edit.blurCorners.map { spot($0, v) })
                if edit.blurCorners.isEmpty { p.addLines(stroke) }
                for c in edit.blurCorners.map({ spot($0, v) }) { p.addEllipse(in: CGRect(x: c.x - 4, y: c.y - 4, width: 8, height: 8)) }
            } else if let from, let to {
                let r = CGRect(x: min(from.x, to.x), y: min(from.y, to.y), width: abs(from.x - to.x), height: abs(from.y - to.y))
                if tool == .oval { p.addEllipse(in: r) } else { p.addRect(r) }
            }
        }
        .stroke(.white, lineWidth: 2).shadow(radius: 2).allowsHitTesting(false)
        Text(tool == .drawn ? "Draw around what to hide, or click its corners and double-click to finish. Esc cancels." : "Drag over what to hide. Esc cancels.")
            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 7)
            .background(.purple.opacity(0.9), in: Capsule())
            .frame(maxWidth: .infinity).padding(12).allowsHitTesting(false)
    }

    // MARK: One that is there

    private func shape(_ blur: Blur, _ v: CGRect) -> some View {
        let t = head.time, on = edit.selection == .blur(blur.id)
        let outline = Path(blur.path(at: t, in: v.size)).offsetBy(dx: v.minX, dy: v.minY)
        let b = blur.box(at: t)
        return ZStack(alignment: .topLeading) {
            outline.fill(.white.opacity(0.001))
            outline.stroke(.white.opacity(on ? 1 : 0.6), style: StrokeStyle(lineWidth: on ? 2 : 1, dash: on ? [] : [5, 4])).shadow(radius: 2).allowsHitTesting(false)
            if on {
                if blur.shape == .drawn {
                    ForEach(blur.points.indices, id: \.self) { i in
                        handle(spot(.init(x: b.x + blur.points[i].x * b.width, y: b.y + blur.points[i].y * b.height), v)) { to in
                            let p = place(to, v)
                            edit.drag { $0.changeBlur(blur.id) { if i < $0.points.count { $0.points[i] = .init(x: (p.x - b.x) / b.width, y: (p.y - b.y) / b.height) } } }
                        }
                    }
                } else {
                    ForEach(0..<4, id: \.self) { i in
                        let right = i % 2 == 1, low = i > 1
                        handle(spot(.init(x: b.x + (right ? b.width : 0), y: b.y + (low ? b.height : 0)), v)) { to in
                            let p = place(to, v), x2 = b.x + b.width, y2 = b.y + b.height
                            let x = right ? b.x : min(p.x, x2 - 0.01), y = low ? b.y : min(p.y, y2 - 0.01)
                            let new = Blur.Box(x: x, y: y, width: right ? max(p.x - x, 0.01) : x2 - x, height: low ? max(p.y - y, 0.01) : y2 - y)
                            edit.drag { $0.changeBlur(blur.id) { $0.place(new, at: t) } }
                        }
                    }
                }
            }
        }
        .contentShape(outline.union(on ? handles(blur, b, v) : Path()))
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("blur"))
            .onChanged { g in
                edit.selection = .blur(blur.id)
                guard hypot(g.translation.width, g.translation.height) >= 2 else { return }
                edit.drag { $0.changeBlur(blur.id) { $0.place($0.box(at: t).moved(g.translation.width / v.width, g.translation.height / v.height), at: t) } }
            }
            .onEnded { _ in edit.endDrag("Move Blur") })
    }

    /// Handles stick out of the shape, and still have to catch the mouse.
    private func handles(_ blur: Blur, _ b: Blur.Box, _ v: CGRect) -> Path {
        let all = blur.shape == .drawn ? blur.points.map { Blur.Point(x: b.x + $0.x * b.width, y: b.y + $0.y * b.height) }
            : [(0.0, 0.0), (1, 0), (0, 1), (1, 1)].map { Blur.Point(x: b.x + $0.0 * b.width, y: b.y + $0.1 * b.height) }
        return Path { p in for c in all.map({ spot($0, v) }) { p.addEllipse(in: CGRect(x: c.x - 8, y: c.y - 8, width: 16, height: 16)) } }
    }

    private func handle(_ at: CGPoint, move: @escaping (CGPoint) -> Void) -> some View {
        Circle().fill(.white).frame(width: 10, height: 10).shadow(radius: 2)
            .frame(width: 18, height: 18).contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("blur"))
                .onChanged { move($0.location) }
                .onEnded { _ in edit.endDrag("Move Blur") })
            .position(at)
    }
}

/// The selected blur's settings.
struct BlurSettings: View {
    @ObservedObject var edit: EditorModel
    let blur: Blur

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("BLUR").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                Spacer()
                Button("Remove") { edit.deleteSelection() }.howTo("Unblur", "Removes this blur.")
            }
            row("Strength", blur.strength) { $0.strength = $1 }.howTo("How it looks", "How much it hides.")
            row("Soft edge", blur.feather) { $0.feather = $1 }.howTo("How it looks", "How gently it fades into the picture.")
            Toggle("Squares instead of blur", isOn: set(blur.pixels) { $0.pixels = $1 }).howTo("How it looks", "Hides it with big squares, like on the news.")
            Toggle("It moves", isOn: Binding(get: { blur.moves }, set: { on in
                let t = edit.head.time
                edit.changeBlur(blur.id) { $0.setMoves(on, at: t) }
            }))
            .howTo("It moves")
            if blur.moves { MoveNote(edit: edit, head: edit.head, blur: blur) }
            HStack {
                Button("Start here") { edit.endBlur(blur.id, start: true) }
                Button("End here") { edit.endBlur(blur.id, start: false) }
            }
            .howTo("When it shows", "Move to the spot first, then click. Or drag its ends on the timeline.")
        }
        .font(.system(size: 13))
        .focusable(false)
        .padding(10)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 6))
    }

    private func set<T>(_ value: T, _ change: @escaping (inout Blur, T) -> Void) -> Binding<T> {
        Binding(get: { value }, set: { new in edit.changeBlur(blur.id) { change(&$0, new) } })
    }

    private func row(_ name: String, _ value: Double, _ change: @escaping (inout Blur, Double) -> Void) -> some View {
        HStack {
            Text(name).frame(width: 70, alignment: .leading)
            LetGoSlider(value: value) { new in edit.changeBlur(blur.id) { change(&$0, new) } }.controlSize(.small)
        }
    }
}

private struct MoveNote: View {
    let edit: EditorModel
    @ObservedObject var head: Playhead
    let blur: Blur

    var body: some View {
        HStack {
            Text(blur.keys.count == 1 ? "Go to another moment and drag it into place." : "\(blur.keys.count) places. It glides between them.")
                .font(.system(size: 12)).foregroundStyle(.secondary)
            if blur.keys.count > 1, blur.keys.contains(where: { abs($0.at - head.time) < Blur.sameMoment }) {
                Button("Remove this one") { let t = head.time; edit.changeBlur(blur.id) { $0.removeKey(at: t) } }.controlSize(.small).help("The blur no longer stops at this place.")
            }
        }
    }
}

/// Saves when let go, so one drag is one undo.
struct LetGoSlider: View {
    let value: Double
    let set: (Double) -> Void
    @State private var now: Double?

    var body: some View {
        Slider(value: Binding(get: { now ?? value }, set: { now = $0 }), in: 0...1) { editing in
            if !editing, let new = now { set(new); now = nil }
        }
    }
}
