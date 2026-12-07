import AVFoundation
import Document
import Editing
import Render
import SwiftUI
import Transcription

struct EditorView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var edit: EditorModel

    var body: some View {
        HStack(spacing: 1) {
            VStack(spacing: 1) {
                header
                ZStack {
                    PlayerView(player: edit.player)
                    if let flash = model.flash {
                        Text(flash).font(.system(size: 22, weight: .bold))
                            .padding(.horizontal, 20).padding(.vertical, 10)
                            .background(.black.opacity(0.75), in: Capsule())
                            .frame(maxHeight: .infinity, alignment: .bottom).padding(20)
                    }
                }
                .contentShape(Rectangle())
                .onTapGesture { if case .blur? = edit.selection { edit.clearSelection() } else { edit.togglePlay() } }
                .overlay { BlurLayer(edit: edit, head: edit.head) }
                EditTimeline(edit: edit) { model.recordMore() }
            }
            CutsPanel(model: model, edit: edit).frame(width: 300)
        }
        .background(Color.windowBack)
    }

    private var header: some View {
        HStack(spacing: 14) {
            Text(edit.take.title).font(.system(size: 16, weight: .bold)).lineLimit(1)
            HeadClock(head: edit.head, length: edit.length, edited: edit.editedLength)
            Spacer()
            Button { model.recordMore() } label: { Label("Continue recording", systemImage: "record.circle").fixedSize() }
                .focusable(false)
                .disabled(edit.media == nil)
                .howTo("Continue recording")
            Menu {
                ForEach(Blur.Shape.allCases, id: \.self) { s in Button { edit.startBlur(s) } label: { Label(s.label, systemImage: s.icon) }.help(HelpCatalog.tip(s == .drawn ? "Draw it" : "Blur")) }
            } label: {
                Label("Blur", systemImage: "eye.slash")
            }
            .fixedSize().focusable(false).disabled(edit.frameSize == .zero)
            .howTo("Blur")
            Picker("Frame", selection: Binding(get: { edit.frame }, set: { new in
                let changed = new != edit.frame && !edit.timeline.hidden.isEmpty
                edit.setFrame(new)
                if changed { model.say("New frame. Check that your blurs still cover things.") }
            })) {
                ForEach(FrameShape.allCases) { Text($0.label).tag($0) }
            }
            .labelsHidden().frame(width: 140).focusable(false)
            .howTo("Frame")
            Toggle(isOn: Binding(get: { edit.original }, set: { _ in edit.toggleOriginal() })) { Text("Show original").fixedSize() }
                .toggleStyle(.switch).focusable(false)
                .howTo("Show original")
            if let job = model.export { ExportStatus(job: job, model: model) }
        }
        .padding(.horizontal, 14)
        .frame(height: 40)
        .background(Color.panel)
    }
}

private struct HeadClock: View {
    @ObservedObject var head: Playhead
    let length: Double, edited: Double

    var body: some View {
        Text("\(clockText(head.time)) of \(clockText(length))   \(clockText(edited)) after cuts")
            .font(.system(size: 13)).monospacedDigit().foregroundStyle(.secondary).fixedSize()
    }
}

private struct ExportStatus: View {
    @ObservedObject var job: ExportJob
    let model: AppModel

    var body: some View {
        if let url = job.done {
            HStack {
                Label("Exported", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([url]) }
            }
            .help(url.path).focusable(false)
        } else if let problem = job.problem {
            Text(problem).foregroundStyle(.red).lineLimit(1).help(problem)
        } else {
            HStack {
                if let part = job.part {
                    ProgressView(value: part).frame(width: 110)
                    Text("\(Int(part * 100))%").monospacedDigit()
                } else {
                    ProgressView().controlSize(.small)
                    Text("Copying").fixedSize()
                }
                Button("Cancel") { job.cancel() }.focusable(false).help("Stops the export.")
            }
        }
    }
}

private struct PlayerView: NSViewRepresentable {
    let player: AVPlayer

    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        let layer = AVPlayerLayer(player: player)
        layer.videoGravity = .resizeAspect
        layer.backgroundColor = NSColor.black.cgColor
        view.layer = layer
        view.wantsLayer = true
        return view
    }

    func updateNSView(_ view: NSView, context: Context) { (view.layer as? AVPlayerLayer)?.player = player }
}

// MARK: Timeline

/// Picture and voice on separate rows, in recording time. Cuts are shaded in place.
struct EditTimeline: View {
    @ObservedObject var edit: EditorModel
    var more: () -> Void = {}
    @State private var drag: Drag?
    /// What a press would grab, and where the mouse is.
    @State private var over: Drag?
    @State private var mouse = CGPoint.zero

    private enum Drag: Equatable { case head, edge(UUID, Bool), blurEnd(UUID, Bool), blur(UUID), screen(EditorModel.ScreenPart), screenEnd(EditorModel.ScreenPart, Bool), screenRow(Double) }
    private static let ruler = 22.0, row = 62.0, gap = 4.0, blurRow = 20.0
    private static let blurTop = ruler + row * 2 + gap * 2
    private var height: Double {
        let rows = (edit.timeline.blurRows.map(\.row).max() ?? -1) + 1
        return Self.blurTop - Self.gap + (rows > 0 ? Self.gap + Double(rows) * Self.blurRow : 0) + (edit.hasScreen ? Self.gap + Self.blurRow : 0)
    }
    /// Several rows of blurs have one label.
    private var rowsGap: Double { Double(max(0, edit.timeline.blurRows.map(\.row).max() ?? 0)) * Self.blurRow }
    private var screenTop: Double { edit.hasScreen ? height - Self.blurRow : .infinity }

    private func screen(at p: CGPoint, _ per: Double) -> Drag? {
        guard p.y >= screenTop else { return nil }
        let t = edit.axis.time(edit.left + p.x * per), slack = 6 * per
        guard let part = edit.screenParts.last(where: { t >= $0.range.start - slack && t <= $0.range.end + slack }) else { return .screenRow(t) }
        if abs(t - part.range.end) <= slack { return .screenEnd(part, false) }
        return abs(t - part.range.start) <= slack ? .screenEnd(part, true) : .screen(part)
    }

    var body: some View {
        HStack(spacing: 8) {
            labels.frame(width: 140)
            GeometryReader { geo in
                let width = max(Double(geo.size.width), 1)
                ZStack(alignment: .topLeading) {
                    Canvas { context, _ in draw(&context, width) }
                    HeadLine(head: edit.head, axis: edit.axis, left: edit.left, perPoint: perPoint(width))
                        .allowsHitTesting(false)
                }
                .contentShape(Rectangle())
                .gesture(gesture(width))
                .onContinuousHover { phase in
                    if case let .active(p) = phase {
                        mouse = p
                        let new = grab(p, perPoint(width))
                        if new != over { over = new }
                        if case .blur? = new { edit.prepareLive() }
                        if case .blurEnd? = new { edit.prepareLive() }
                    } else {
                        over = nil
                    }
                }
                .pointer(pointer)
                .contextMenu {
                    if let id = overBlur { BlurMenu(edit: edit, id: id) }
                    switch over {
                    case let .screen(part)?, let .screenEnd(part, _)?:
                        Button("Screen Over Me") { edit.setScreen(part, .overlay) }
                        Button("Me Over Screen") { edit.setScreen(part, .background) }
                        Button("Just Me") { edit.setScreen(part, .camera) }
                    case let .screenRow(t)?:
                        Button("Show Screen Over Me Here") { edit.showScreen(at: t, .overlay) }.disabled(!edit.canShowScreen(at: t))
                        Button("Show Me Over Screen Here") { edit.showScreen(at: t, .background) }.disabled(!edit.canShowScreen(at: t))
                    default: EmptyView()
                    }
                }
                .overlay(alignment: .topLeading) {
                    if let text = hint { DragHint(text: text).position(x: min(max(mouse.x, 120), max(width - 120, 120)), y: 11) }
                }
                .overlay(Wheel { x, y, pinch, at in wheel(x, y, pinch, at, width) })
                .clipped()
            }
            .frame(height: height)
            Button { more() } label: {
                Image(systemName: "plus").font(.system(size: 16, weight: .bold))
                    .frame(width: 30, height: Self.row * 2 + Self.gap)
                    .background(Color.red.opacity(0.8), in: RoundedRectangle(cornerRadius: 6))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusable(false).disabled(edit.media == nil)
            .howTo("Continue recording", "Records more, from the end of this take.")
            .padding(.top, Self.ruler).frame(height: height, alignment: .top)
        }
        .padding(10)
        .background(Color.panel)
    }

    private var labels: some View {
        VStack(alignment: .leading, spacing: Self.gap) {
            HStack(spacing: 4) {
                Button { edit.setZoom(edit.zoom / 1.6) } label: { Image(systemName: "minus.magnifyingglass") }.howTo("Move around", "Zoom out. You can also pinch the timeline.")
                Button { edit.setZoom(edit.zoom * 1.6) } label: { Image(systemName: "plus.magnifyingglass") }.howTo("Move around", "Zoom in. You can also pinch the timeline.")
            }
            .buttonStyle(.plain).focusable(false)
            .frame(height: Self.ruler)
            Toggle("Picture", isOn: Binding(get: { edit.timeline.pictureOn }, set: { _ in edit.togglePicture() }))
                .frame(height: Self.row)
                .howTo("Picture and Voice", "Show or hide the picture, here and in the export.")
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Voice", isOn: Binding(get: { edit.timeline.voiceOn }, set: { _ in edit.toggleVoice() }))
                    .howTo("Picture and Voice", "Turn the voice on or off, here and in the export.")
                HStack(spacing: 6) {
                    Toggle("Clean", isOn: Binding(get: { edit.timeline.clean }, set: { _ in edit.toggleClean() }))
                        .disabled(!edit.canClean || edit.cleaning)
                        .howTo("Clean")
                    if edit.cleaning { ProgressView().controlSize(.mini) }
                }
                LetGoSlider(value: edit.timeline.volume) { edit.setVolume($0) }.controlSize(.mini).howTo("Picture and Voice", "Voice volume")
            }
            .frame(height: Self.row)
            if !edit.timeline.hidden.isEmpty { Text("Blur").frame(height: Self.blurRow).howTo("When it shows") }
            if edit.hasScreen { Text("Screen").frame(height: Self.blurRow).padding(.top, rowsGap).howTo("Change it later") }
            Spacer(minLength: 0)
        }
        .font(.system(size: 13))
        .focusable(false)
        .frame(height: height, alignment: .top)
    }

    private func grab(_ p: CGPoint, _ per: Double) -> Drag? {
        if let hit = screen(at: p, per) ?? blur(at: p, per) { return hit }
        guard p.y < Self.blurTop, edit.axis.inside(edit.left + p.x * per) == nil else { return nil }
        return edit.edge(near: edit.axis.time(edit.left + p.x * per), tolerance: 6 * per).map { .edge($0.id, $0.start) }
    }

    private var held: Drag? { drag ?? over }

    private var pointer: Pointer? {
        switch held {
        case .edge?, .blurEnd?, .screenEnd?: return .sideways
        case .blur?: return .move
        case .head?, .screen?, .screenRow?, nil: return nil
        }
    }

    private var overBlur: UUID? {
        switch over {
        case let .blur(id)?, let .blurEnd(id, _)?: return id
        default: return nil
        }
    }

    /// While dragging, the time it is at.
    private var hint: String? {
        func time(_ t: Double?) -> String { t.map { String(format: "%d:%05.2f", Int($0) / 60, $0.truncatingRemainder(dividingBy: 60)) } ?? "" }
        switch held {
        case let .edge(id, start)?:
            let cut = edit.timeline.cuts.first { $0.id == id }
            if drag != nil { return time(start ? cut?.start : cut?.end) }
            return start ? "Drag to change where the cut starts" : "Drag to change where the cut ends"
        case let .blurEnd(id, start)?:
            let b = edit.timeline.blur(id)
            if drag != nil { return time(start ? b?.start : b?.end) }
            return start ? "Drag to change when the blur starts" : "Drag to change when the blur ends"
        case let .blur(id)?:
            return drag != nil ? time(edit.timeline.blur(id)?.start) : "Drag to move. Right-click for more."
        case let .screenEnd(_, start)?: return start ? "Drag to change when the screen shows up" : "Drag to change when the screen goes away"
        case .screen?: return "Right-click to change how the screen shows"
        case .screenRow?: return "Right-click to show the screen here"
        case .head?, nil: return nil
        }
    }

    /// The blur under the mouse, and which end of it.
    private func blur(at p: CGPoint, _ per: Double) -> Drag? {
        guard p.y >= Self.blurTop else { return nil }
        let t = edit.axis.time(edit.left + p.x * per), slack = 6 * per
        guard let b = edit.timeline.blurRows.last(where: { $0.row == Int((p.y - Self.blurTop) / Self.blurRow) && t >= $0.blur.start - slack && t <= $0.blur.end + slack })?.blur
        else { return nil }
        if abs(t - b.end) <= slack { return .blurEnd(b.id, false) }
        return abs(t - b.start) <= slack ? .blurEnd(b.id, true) : .blur(b.id)
    }

    private func perPoint(_ width: Double) -> Double { max(edit.axis.total, 0.1) / edit.zoom / width }

    private func gesture(_ width: Double) -> some Gesture {
        DragGesture(minimumDistance: 0)
            .onChanged { g in
                let per = perPoint(width)
                let axis = edit.axis
                mouse = g.location
                let at = { (x: CGFloat) in axis.time(edit.left + Double(x) * per) }
                if drag == nil {
                    if let hit = screen(at: g.startLocation, per) {
                        if case .screenEnd = hit { drag = hit } else { drag = .head }
                        edit.pause()
                    } else if let hit = blur(at: g.startLocation, per) {
                        drag = hit
                        edit.pause()
                        edit.prepareLive()
                        if case let .blur(id) = hit { edit.selection = .blur(id) }
                        if case let .blurEnd(id, _) = hit { edit.selection = .blur(id) }
                    } else if g.startLocation.y < Self.blurTop, axis.inside(edit.left + Double(g.startLocation.x) * per) == nil, let e = edit.edge(near: at(g.startLocation.x), tolerance: 6 * per) {
                        drag = .edge(e.id, e.start)
                        edit.selection = .cut(e.id)
                    } else {
                        drag = .head
                        edit.pause()
                    }
                }
                switch drag {
                case let .edge(id, start)? where abs(g.translation.width) >= 2: edit.dragEdge(id, start: start, to: at(g.location.x))
                case let .blurEnd(id, start)? where abs(g.translation.width) >= 2:
                    edit.drag { $0.changeBlur(id) { $0.moveEnd(start: start, to: at(g.location.x), in: edit.length) } }
                case let .blur(id)? where abs(g.translation.width) >= 2:
                    edit.drag { $0.changeBlur(id) { $0.shift(Double(g.translation.width) * per, in: edit.length) } }
                case let .screenEnd(part, start)? where abs(g.translation.width) >= 2: edit.dragScreen(part, start: start, to: at(g.location.x))
                case .head?: edit.scrub(to: edit.left + Double(g.location.x) * per)
                default: break
                }
            }
            .onEnded { g in
                if case .head? = drag, abs(g.translation.width) < 3 { edit.select(view: edit.left + Double(g.location.x) * perPoint(width)) }
                if case .edge? = drag { edit.endDrag("Move Cut") } else if case .screenEnd? = drag { edit.endDrag("Move Screen") } else { edit.endDrag("Move Blur") }
                drag = nil
            }
    }

    private func wheel(_ x: Double, _ y: Double, _ pinch: Double, _ at: Double, _ width: Double) {
        if pinch != 0 {
            edit.setZoom(edit.zoom * (1 + pinch), around: edit.left + at * perPoint(width))
        } else {
            edit.scroll(to: edit.left - (abs(x) > abs(y) ? x : y) * perPoint(width))
        }
    }

    private func draw(_ c: inout GraphicsContext, _ width: Double) {
        let length = edit.length
        guard length > 0 else { return }
        let per = perPoint(width), axis = edit.axis, shownLeft = edit.left, shownRight = shownLeft + width * per
        let left = axis.time(shownLeft), right = axis.time(shownRight)
        let t = edit.timeline
        func x(_ time: Double) -> Double { (axis.view(time) - shownLeft) / per }
        func rect(_ a: Double, _ b: Double, _ y: Double, _ h: Double) -> CGRect {
            let from = max(-4, x(a)), to = min(width + 4, x(b))
            return CGRect(x: from, y: y, width: max(1, to - from), height: h)
        }
        let top = Self.ruler, voiceTop = Self.ruler + Self.row + Self.gap, both = Self.row * 2 + Self.gap

        // Ruler
        let step = [0.5, 1, 2, 5, 10, 15, 30, 60, 120, 300, 600, 1800].first { $0 / per >= 70 } ?? 3600
        var mark = (shownLeft / step).rounded(.down) * step
        while mark <= shownRight {
            let at = (mark - shownLeft) / per
            c.draw(Text(clockText(mark) + (step < 1 && mark != mark.rounded() ? ".5" : "")).font(.system(size: 11)).foregroundColor(.secondary),
                   at: CGPoint(x: at + 3, y: 8), anchor: .leading)
            c.fill(Path(CGRect(x: at, y: 2, width: 1, height: 14)), with: .color(.white.opacity(0.25)))
            mark += step
        }

        // Every part is a block of its own, with a gap between.
        var blocks: [CGRect] = []
        for part in edit.blocks where part.end > left && part.start < right {
            let from = max(-8, (axis.view(part.start) + axis.added(at: part.start) - shownLeft) / per), to = min(width + 8, x(part.end))
            if to > from { blocks.append(CGRect(x: from, y: top, width: to - from, height: Self.row)) }
        }
        func shape(_ y: Double) -> Path {
            var p = Path()
            for b in blocks {
                let r = CGRect(x: b.minX + 1.5, y: y, width: max(1, b.width - 3), height: Self.row)
                p.addRoundedRect(in: r, cornerSize: CGSize(width: min(6, r.width / 2), height: 6))
            }
            return p
        }
        // Picture
        c.fill(shape(top), with: .color(Color.blue.opacity(0.25)))
        var pictures = c
        pictures.clip(to: shape(top))
        pictures.opacity = t.pictureOn || edit.original ? 1 : 0.2
        var next = -Double.infinity
        for (time, image) in edit.pictures {
            let w = Self.row * Double(image.width) / Double(max(image.height, 1))
            guard !axis.gone.contains(where: { $0.contains(time) }), x(time) >= next, x(time) < width, x(time) + w > 0 else { continue }
            pictures.draw(Image(decorative: image, scale: 1), in: CGRect(x: x(time), y: top, width: w, height: Self.row))
            next = x(time) + w
        }

        // Voice
        c.fill(shape(voiceTop), with: .color(Color.green.opacity(0.12)))
        var voice = c
        voice.clip(to: shape(voiceTop))
        let rate = EditMedia.peakRate, mid = voiceTop + Self.row / 2
        var wave = Path()
        if !edit.peaks.isEmpty {
            let tallest = max(edit.peaks.max() ?? 1, 0.05)
            for px in 0..<Int(width) {
                let from = axis.time(shownLeft + Double(px) * per), a = Int(from * rate), b = Int((from + per) * rate)
                guard a >= 0, a < edit.peaks.count else { break }
                let peak = edit.peaks[a..<min(max(b, a + 1), edit.peaks.count)].max() ?? 0
                let h = max(1, Double(peak / tallest) * (Self.row - 6))
                wave.addRect(CGRect(x: Double(px), y: mid - h / 2, width: 1, height: h))
            }
        }
        voice.fill(wave, with: .color(.green.opacity(t.voiceOn || edit.original ? 0.9 : 0.25)))
        for q in t.quiet {
            c.fill(Path(rect(q.start, q.end, voiceTop, Self.row)), with: .color(.black.opacity(0.8)))
            c.draw(Text("silent").font(.system(size: 11)).foregroundColor(.white.opacity(0.7)), at: CGPoint(x: x((q.start + q.end) / 2), y: mid))
        }

        // Clips, cuts, splits
        c.stroke(shape(top), with: .color(.white.opacity(0.35)), lineWidth: 1)
        c.stroke(shape(voiceTop), with: .color(.white.opacity(0.35)), lineWidth: 1)
        func tag(_ text: String, _ r: CGRect) {
            let seen = r.intersection(CGRect(x: 0, y: 0, width: width, height: height))
            guard seen.width > 34 else { return }
            c.draw(Text(text).font(.system(size: 11, weight: .bold)).foregroundColor(.white), at: CGPoint(x: seen.midX, y: top + 10))
        }
        for part in edit.freshParts where part.end > left && part.start < right {
            let r = rect(part.start, part.end, top, both)
            c.fill(Path(r), with: .color(.mint.opacity(0.22)))
            tag("New", r)
        }
        for part in axis.inserts {
            let from = (part.view - shownLeft) / per, to = from + part.length / per
            guard to > 0, from < width, let cut = t.cuts.first(where: { $0.id == part.id }) else { continue }
            let isNew = EditorModel.fresh.contains(cut.fill?.file ?? ""), on = edit.selection == .cut(part.id)
            for y in [top, voiceTop] {
                let r = CGRect(x: from + 1.5, y: y, width: max(1, to - from - 3), height: Self.row)
                let p = Path(roundedRect: r, cornerRadius: min(6, r.width / 2))
                c.fill(Path(CGRect(x: from, y: y, width: to - from, height: Self.row)), with: .color(.panel))
                c.fill(p, with: .color((isNew ? Color.mint : .blue).opacity(0.5)))
                c.stroke(p, with: .color(.white.opacity(on ? 1 : 0.5)), lineWidth: on ? 3 : 1)
            }
            if let fill = cut.fill {
                func clipped(_ y: Double, _ opacity: Double) -> GraphicsContext {
                    var g = c
                    g.clip(to: Path(roundedRect: CGRect(x: from + 1.5, y: y, width: max(1, to - from - 3), height: Self.row), cornerRadius: min(6, max(1, to - from - 3) / 2)))
                    g.opacity = opacity
                    return g
                }
                if let images = edit.partPictures[fill.file], let first = images.first?.image {
                    let g = clipped(top, t.pictureOn || edit.original ? 0.6 : 0.15)
                    let w = max(8, Self.row * Double(first.width) / Double(max(first.height, 1)))
                    var at = from + max(0, (-from / w).rounded(.down)) * w
                    while at < min(to, width) {
                        let time = fill.time((at + w / 2 - from) * per)
                        if let near = images.min(by: { abs($0.time - time) < abs($1.time - time) }) {
                            g.draw(Image(decorative: near.image, scale: 1), in: CGRect(x: at, y: top, width: w, height: Self.row))
                        }
                        at += w
                    }
                }
                if let peaks = edit.partPeaks[fill.file], !peaks.isEmpty {
                    // As tall as the rest, so a quiet part looks quiet.
                    let tallest = max(edit.peaks.max() ?? 0, peaks.max() ?? 0, 0.05)
                    var wave = Path()
                    for px in Int(max(0, from))..<max(Int(max(0, from)), Int(min(width, to))) {
                        let a = Int(fill.time((Double(px) - from) * per) * rate)
                        guard a >= 0, a < peaks.count else { continue }
                        let h = max(1, Double((peaks[a..<min(a + max(1, Int(per * rate)), peaks.count)].max() ?? 0) / tallest) * (Self.row - 6))
                        wave.addRect(CGRect(x: Double(px), y: mid - h / 2, width: 1, height: h))
                    }
                    clipped(voiceTop, 1).fill(wave, with: .color(.green.opacity(t.voiceOn || edit.original ? 0.9 : 0.25)))
                }
            }
            let r = CGRect(x: from, y: top, width: to - from, height: both)
            tag(isNew ? "New" : "Added", r)
            if r.width > 60 { c.draw(Text(clockText(part.length)).font(.system(size: 11)).foregroundColor(.white.opacity(0.8)), at: CGPoint(x: r.midX, y: mid)) }
        }
        for cut in t.cuts where cut.on && cut.gone != true && !cut.isInsert && cut.end >= left && cut.start < right {
            let r = rect(cut.start, cut.end, top, both)
            c.fill(Path(r), with: .color(.black.opacity(cut.settled == true ? 1 : 0.55)))
            let color = cut.fill == nil ? Color.red : .blue
            c.fill(Path(r), with: .color(color.opacity(0.4)))
            for edge in [r.minX, r.maxX - 3] { c.fill(Path(CGRect(x: edge, y: r.minY, width: 3, height: r.height)), with: .color(color)) }
            if let file = cut.fill?.file, r.width > 70 {
                c.draw(Text(EditorModel.fresh.contains(file) ? "New" : "recorded over").font(.system(size: 12, weight: .semibold)).foregroundColor(.white), at: CGPoint(x: r.midX, y: top + Self.row / 2))
            }
        }
        var selected: Timeline.Range?
        switch edit.selection {
        case let .clip(r)?: selected = r
        case let .cut(id)?: selected = t.cuts.first { $0.id == id }.map { .init(start: $0.start, end: $0.end) }
        case .blur?, nil: break
        }
        for (b, row) in t.blurRows where b.end > left && b.start < right {
            let r = rect(b.start, b.end, Self.blurTop + Double(row) * Self.blurRow, Self.blurRow - 2), on = edit.selection == .blur(b.id)
            c.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(.purple.opacity(on ? 1 : 0.7)))
            if on { c.stroke(Path(roundedRect: r.insetBy(dx: 1, dy: 1), cornerRadius: 4), with: .color(.white), lineWidth: 2) }
            if b.moves {
                for k in b.keys where b.covers(k.at) {
                    c.draw(Text(Image(systemName: "diamond.fill")).font(.system(size: 8)).foregroundColor(.white), at: CGPoint(x: x(k.at), y: r.midY))
                }
            }
        }
        if edit.hasScreen {
            for part in edit.screenParts where part.range.end > left && part.range.start < right {
                let r = rect(part.range.start, part.range.end, screenTop, Self.blurRow - 2)
                c.fill(Path(roundedRect: r, cornerRadius: 4), with: .color(part.shown.scene.mode == .overlay ? .teal.opacity(0.8) : .indigo.opacity(0.8)))
                let seen = r.intersection(CGRect(x: 0, y: 0, width: width, height: height))
                if seen.width > 100 {
                    c.draw(Text(part.shown.scene.mode == .overlay ? "Screen over me" : "Me over screen").font(.system(size: 11)).foregroundColor(.white), at: CGPoint(x: seen.midX, y: r.midY))
                }
            }
        }
        switch held {  // the edge that would move
        case let .screenEnd(part, start)?:
            c.fill(Path(roundedRect: CGRect(x: x(drag == nil ? (start ? part.range.start : part.range.end) : axis.time(shownLeft + mouse.x * per)) - 3, y: screenTop, width: 6, height: Self.blurRow - 2), cornerRadius: 3), with: .color(.yellow))
        case let .edge(id, start)?:
            if let cut = t.cuts.first(where: { $0.id == id }) {
                c.fill(Path(roundedRect: CGRect(x: x(start ? cut.start : cut.end) - 3, y: top, width: 6, height: both), cornerRadius: 3), with: .color(.yellow))
            }
        case let .blurEnd(id, start)?:
            if let (b, row) = t.blurRows.first(where: { $0.blur.id == id }) {
                c.fill(Path(roundedRect: CGRect(x: x(start ? b.start : b.end) - 3, y: Self.blurTop + Double(row) * Self.blurRow, width: 6, height: Self.blurRow - 2), cornerRadius: 3), with: .color(.yellow))
            }
        default: break
        }
        if let s = selected, s.length > 0 { c.stroke(Path(roundedRect: rect(s.start, s.end, top, both), cornerRadius: 3), with: .color(.white), lineWidth: 3) }
        if let start = edit.cutIn { c.fill(Path(CGRect(x: x(start) - 1, y: 0, width: 3, height: height)), with: .color(.orange)) }
        for s in t.stars {
            c.draw(Text(Image(systemName: "star.fill")).font(.system(size: 13)).foregroundColor(.yellow), at: CGPoint(x: x(s), y: 12))
        }
    }
}

private struct HeadLine: View {
    @ObservedObject var head: Playhead
    let axis: Timeline.Axis
    let left: Double, perPoint: Double

    var body: some View {
        Canvas { c, size in
            c.fill(Path(CGRect(x: (axis.view(head.time) + head.inside - left) / perPoint - 1, y: 0, width: 2, height: size.height)), with: .color(.white))
        }
    }
}

/// Scrolling and pinching. Every other event goes through.
private struct Wheel: NSViewRepresentable {
    let action: (_ x: Double, _ y: Double, _ pinch: Double, _ at: Double) -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }

    final class Catcher: NSView {
        var action: (Double, Double, Double, Double) -> Void = { _, _, _, _ in }

        override func hitTest(_ point: NSPoint) -> NSView? {
            switch NSApp.currentEvent?.type {
            case .scrollWheel?, .magnify?: return super.hitTest(point)
            default: return nil
            }
        }

        private func at(_ e: NSEvent) -> Double { Double(convert(e.locationInWindow, from: nil).x) }
        override func scrollWheel(with e: NSEvent) { action(Double(e.scrollingDeltaX), Double(e.scrollingDeltaY), 0, at(e)) }
        override func magnify(with e: NSEvent) { action(0, 0, Double(e.magnification), at(e)) }
    }
}

// MARK: Cuts

private struct CutsPanel: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel
    @AppStorage("editPanel") private var panel = "cuts"
    @AppStorage("pauseLength") private var pause = 1.0

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $panel) {
                Text("Cuts").tag("cuts")
                Text("Transcript").tag("transcript")
            }
            .pickerStyle(.segmented).labelsHidden().focusable(false)
            .howTo("Make transcript", "Edit by cutting parts of the timeline, or by deleting words.")
            if let problem = edit.problem { Text(problem).font(.system(size: 13)).foregroundStyle(.yellow) }
            HStack {
                Button("Cut long pauses") {
                    let n = edit.cutPauses(atLeast: pause)
                    model.say(n == 0 ? "No long pauses found" : "Cut \(n) \(n == 1 ? "pause" : "pauses")")
                }
                .howTo("Cut long pauses")
                .disabled(edit.peaks.isEmpty)
                Picker("", selection: $pause) {
                    ForEach([0.5, 1, 2, 3], id: \.self) { Text("\($0.formatted()) s").tag($0) }
                }
                .labelsHidden().frame(width: 76).howTo("Cut long pauses", "How long a pause has to be.")
            }
            .focusable(false)
            if let blur = edit.selectedBlur { BlurSettings(edit: edit, blur: blur) }
            CleanUp(model: model, library: model.library, takes: [edit.take])
            if panel == "transcript" { TranscriptPanel(model: model, edit: edit) } else { list }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.panel)
    }

    @ViewBuilder private var list: some View {
        Group {
            if edit.timeline.cuts.allSatisfy({ $0.gone == true }) {
                Text("No cuts yet. Press I where a bad part starts and O where it ends. Or click Transcript above and delete words.")
                    .font(.callout).foregroundStyle(.secondary)
            }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(edit.timeline.cuts.filter { $0.gone != true }) { row($0) }
                    if !edit.timeline.hidden.isEmpty {
                        Text("BLURS").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                        ForEach(edit.timeline.hidden) { b in
                            HStack {
                                Image(systemName: "eye.slash").foregroundStyle(.purple)
                                Text("\(clockText(b.start)) to \(clockText(b.end))").monospacedDigit()
                                Spacer()
                            }
                            .padding(8)
                            .background(Color.control, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                            .onTapGesture { edit.pause(); edit.seek(b.start); edit.selection = .blur(b.id) }
                        }
                    }
                    if !edit.timeline.stars.isEmpty {
                        Text("STARS").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 8)
                        ForEach(edit.timeline.stars, id: \.self) { t in
                            HStack {
                                Image(systemName: "star.fill").foregroundStyle(.yellow)
                                Text(clockText(t)).monospacedDigit()
                                Spacer()
                            }
                            .padding(8)
                            .background(Color.control, in: RoundedRectangle(cornerRadius: 6))
                            .contentShape(Rectangle())
                            .onTapGesture { edit.seek(t) }
                        }
                    }
                }
            }
        }
    }

    private func row(_ cut: Timeline.Cut) -> some View {
        HStack {
            Toggle("", isOn: Binding(get: { cut.on }, set: { edit.setCut(cut.id, on: $0) })).labelsHidden().disabled(cut.settled == true)
                .help(cut.fill == nil ? "Off plays this part again." : cut.isInsert ? "Off leaves this part out." : "Off plays the original again.")
            VStack(alignment: .leading, spacing: 1) {
                Text(cut.why).font(.system(size: 13, weight: .semibold))
                Text("\(clockText(cut.start)), \(String(format: "%.1f s", cut.fill?.length ?? cut.end - cut.start))")
                    .font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
            Spacer()
            if cut.fill == nil {
                Button { edit.restore(cut.id) } label: { Image(systemName: "xmark") }.buttonStyle(.plain).howTo("Delete or Put back", "Put this part back")
            } else {
                Menu {
                    if !cut.isInsert, cut.settled != true {
                        Button("Go Back to the Original") { edit.restore(cut.id) }.help("Plays what you recorded first.")
                        Button("Delete the Original") { edit.deleteOriginal(of: cut.id) }.help("Keeps only the new part. Undo brings the original back.")
                    }
                    Button("Delete This Part") { edit.deletePart(cut.id) }.help(cut.isInsert ? "Takes it out of the video." : "Takes it out of the video, along with what it replaced.")
                } label: { Image(systemName: "ellipsis.circle") }
                .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize().howTo("Delete a part")
            }
        }
        .focusable(false)
        .padding(8)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(edit.selection == .cut(cut.id) ? Color.white : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture {
            edit.selection = .cut(cut.id)
            edit.seek(max(0, cut.start - 1.5))
        }
    }
}

/// Shows up when there is something to clean up.
struct CleanUp: View {
    let model: AppModel
    @ObservedObject var library: TakeLibrary
    let takes: [TakeItem]
    @State private var asking = false

    var body: some View {
        let parts = library.unused(in: takes.map(\.name)), size = sizeText(parts.reduce(0) { $0 + $1.bytes })
        if !parts.isEmpty {
            Button("Clean up unused parts (\(size))") { asking = true }
                .focusable(false).howTo("Clean up unused parts")
                .confirmationDialog("Move \(parts.count) unused \(parts.count == 1 ? "part" : "parts") to the Trash?", isPresented: $asking) {
                    Button("Move to Trash", role: .destructive) { model.cleanUp(parts) }
                } message: {
                    Text("This frees \(size) once you empty the Trash. They're recordings you deleted or undid, and nothing uses them.")
                }
        }
    }
}

/// What is being recorded into the take, and the countdown to it.
struct OverBadge: View {
    let over: AppModel.Over
    let count: Int?

    var body: some View {
        ZStack(alignment: .top) {
            if let count {
                Text("\(count)").font(.system(size: 120, weight: .black)).monospacedDigit().shadow(radius: 12)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            Text("\(over.take.title): \(text)   Esc cancels").lineLimit(1).font(.system(size: 15, weight: .semibold))
                .padding(.horizontal, 14).padding(.vertical, 7)
                .background(.blue.opacity(0.9), in: Capsule()).padding(12)
        }
        .foregroundStyle(.white)
        .allowsHitTesting(false)
    }

    private var text: String {
        let start = clockText(over.range.start)
        switch over.kind {
        case .part: return over.range.length == 0 ? "Recording over the part at \(start)" : "Recording over \(start) to \(clockText(over.range.end))"
        case .from: return "Recording over from \(start)"
        case .insert: return "Inserting at \(start), nothing removed"
        case .more: return "Continuing from \(start)"
        }
    }
}

/// The take, and the new part growing in it.
struct OverStrip: View {
    @ObservedObject var model: AppModel
    let edit: EditorModel
    @ObservedObject var clock: ClockModel
    let over: AppModel.Over

    /// How long the take is before and after the new part.
    static func sides(_ over: AppModel.Over, _ axis: Timeline.Axis, recorded: Double) -> (before: Double, after: Double) {
        let start = min(axis.view(over.range.start), axis.total)
        switch over.kind {
        case .more: return (axis.total, 0)
        case .insert: return (start, axis.total - start)
        case .from: return (start, max(0, axis.total - start - recorded))
        case .part:
            let old = axis.inserts.first { $0.id == over.cut }
            return (old?.view ?? start, max(0, axis.total - (old.map { $0.view + $0.length } ?? axis.view(over.range.end))))
        }
    }

    var body: some View {
        // Until it starts, the clock still has the last take's time.
        let recorded = model.count == nil ? clock.take?.duration ?? 0 : 0
        let (before, after) = Self.sides(over, edit.axis, recorded: recorded)
        GeometryReader { geo in
            let new = max(90, geo.size.width * recorded / max(before + recorded + after, 1))
            let room = max(0, geo.size.width - new - 8), k = room / max(before + after, 0.01)
            HStack(spacing: 4) {
                if before > 0 { block(Color.blue.opacity(0.35)).frame(width: before * k) }
                block(.red).frame(width: new)
                    .overlay { Text("Recording \(clockText(recorded))").font(.system(size: 11, weight: .bold)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.7).padding(.horizontal, 4) }
                if after > 0 { block(Color.blue.opacity(0.35)).frame(width: after * k) }
            }
        }
        .padding(.horizontal, 8).padding(.vertical, 5)
        .frame(height: 36)
        .background(Color.panel)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("The new part in your take")
    }

    private func block(_ color: Color) -> some View { RoundedRectangle(cornerRadius: 5).fill(color) }
}

struct EditorBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var edit: EditorModel

    var body: some View {
        HStack(spacing: 12) {
            ControlButton("Record", "R", "record.circle", help: "Back to recording", tint: .red, filled: true) { model.closeEditor() }
                .frame(maxWidth: 110)
            ControlButton(edit.playing ? "Pause" : "Play", "Space", edit.playing ? "pause.fill" : "play.fill", help: "Play, Pause",
                          tint: .green) { edit.togglePlay() }
                .frame(maxWidth: 110)
            HStack(spacing: 8) {
                ControlButton("Cut in", "I", "arrow.right.to.line", help: "Cut in and Cut out", tint: .orange, filled: edit.cutIn != nil) { edit.markIn() }
                ControlButton("Cut out", "O", "arrow.left.to.line", help: "Cut in and Cut out") { edit.markOut() }.disabled(edit.cutIn == nil)
                ControlButton("Split", "S", "square.split.2x1", help: "Split") { edit.split() }
                ControlButton(isCut ? "Put back" : edit.selectedBlur != nil ? "Unblur" : "Delete", "Delete", isCut ? "plus.rectangle" : edit.selectedBlur != nil ? "eye" : "trash", help: "Delete or Put back") { edit.deleteSelection() }
                    .disabled(edit.selection == nil)
                ControlButton("Record over", "N", "record.circle", help: "Record over", tint: .red) { model.recordOver() }
                ControlButton("Insert", "A", "plus.circle", help: "Insert", tint: .red) { model.insertHere() }
                ControlButton("Silence", "M", "speaker.slash.fill", help: "Silence") { edit.silence() }.disabled(!edit.canSilence)
                ControlButton("Star", "K", "star.fill", help: "Star", tint: .yellow) { edit.star() }
                ControlButton("Undo", "Cmd Z", "arrow.uturn.backward", help: "Undo an edit") { edit.undo() }.disabled(!edit.canUndo)
            }
            Menu {
                Section("Final video, with your cuts") {
                    ForEach(ExportKind.allCases, id: \.self) { kind in Button(kind.label) { model.startExport(kind) }.help("Your edit, as one file. It never replaces an earlier one.") }
                }
                Section("Raw package, for an editor") {
                    Button("Raw Package") { model.startRaw(elsewhere: false) }.help(HelpCatalog.tip("Raw package"))
                    Button("Raw Package in Another Folder...") { model.startRaw(elsewhere: true) }.help("The same, on another drive or in a shared folder.")
                }
            } label: {
                Label("Export", systemImage: "square.and.arrow.up").font(.system(size: 16, weight: .semibold))
            }
            .menuStyle(.borderlessButton)
            .frame(width: 100, height: 64)
            .background(Color.control, in: RoundedRectangle(cornerRadius: 10))
            .disabled(!edit.ready || model.exporting)
            .focusable(false)
            .howTo("Export")
        }
        .padding(10)
        .background(Color.panel)
    }

    /// A cut, and not a part that was recorded in.
    private var isCut: Bool { if case let .cut(id)? = edit.selection { return edit.timeline.cuts.first { $0.id == id }?.fill == nil } else { return false } }
}
