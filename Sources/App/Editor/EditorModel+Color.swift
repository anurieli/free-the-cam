import AVFoundation
import AppKit
import Combine
import CoreImage
import Document
import Render

/// What one stretch of a recording is graded as.
struct ColorRun: Equatable {
    let file: String
    let range: Timeline.Range
    let length: Double
}

/// What the panel changes: a camera's color for the whole take, or the selected part's own.
enum ColorTarget: Equatable {
    case take(Int)
    case part([ColorRun])
}

/// Where the engine's answers come from. Tests answer themselves.
struct ColorSource {
    var auto: @Sendable (CGImage, Grade) -> Grade = { GradeTools.auto($0, from: $1) }
    var match: @Sendable (CGImage, Grade, CGImage) -> Grade = { GradeTools.match($0, with: $1, to: $2) }
    var matchCube: @Sendable (CGImage, CGImage) -> String = { GradeTools.matchCube($0, to: $1) }
    var cubeText: @Sendable (Grade) -> String = { GradeTools.cubeText($0) }
    var save: @Sendable (String, String) throws -> String = { try LUTs.save($0, named: $1) }
    var add: @Sendable (URL) throws -> String = { try LUTs.add($0) }
    var names: @Sendable () -> [String] = { LUTs.names }
    var palette: @Sendable (String) -> [[Double]]? = { LUTs.palette($0) }
}

/// The small pictures of each palette, made apart from the window and kept.
@MainActor
final class ColorThumbs: ObservableObject {
    @Published var images: [String: CGImage] = [:]
    var cache: [String: [String: CGImage]] = [:]
    var task: Task<Void, Never>?
    var renders = 0
    nonisolated static let context = CIContext(options: [.cacheIntermediates: false])
    nonisolated static let width = 240.0

    /// The frame, small, with each look on it.
    nonisolated static func render(_ frame: CGImage, _ grades: [(String, Grade?)]) -> [String: CGImage] {
        let s = min(1, width / Double(frame.width))
        let base = CIImage(cgImage: frame).transformed(by: .init(scaleX: s, y: s))
        var out: [String: CGImage] = [:]
        for (id, g) in grades {
            if let image = context.createCGImage(GradeTools.apply(g, to: base), from: base.extent) { out[id] = image }
        }
        return out
    }
}

/// What the Color panel needs that is not saved. It changes while a slider moves, so it is apart from the editor.
@MainActor
final class ColorState: ObservableObject {
    enum Scope: String { case take, part }

    @Published var scope = Scope.take
    @Published var camera = 1
    /// The grade being dragged.
    @Published var live: Grade?
    @Published var peeking = false
    @Published var note = ""
    @Published var busy = false
    @Published var luts: [String] = []
    /// What each palette made from a photo looked like, for as long as the take is open.
    @Published var photos: [String: CGImage] = [:]
    let thumbs = ColorThumbs()
    var source = ColorSource()
    var base: Timeline?, shown: Timeline?, target: ColorTarget?
    var appliedAt = Date.distantPast
    var task: Task<Void, Never>?
    var peekKey: UInt16?
    /// How many times the picture was told about color.
    var applied = 0
    private var watching: Set<AnyCancellable> = []

    /// Letting go of the key can't be seen once the window isn't the one typed at.
    func attach(_ edit: EditorModel) {
        luts = source.names()
        for name in [NSApplication.didResignActiveNotification, NSWindow.didResignKeyNotification] {
            NotificationCenter.default.publisher(for: name).sink { [weak edit] _ in MainActor.assumeIsolated { edit?.peek(false) } }.store(in: &watching)
        }
    }
}

extension Timeline {
    var withoutColor: Timeline {
        var t = self
        t.clearColor()
        return t
    }

    mutating func clearColor() {
        grade = nil
        grade2 = nil
        gradeParts = nil
    }

    /// `g` for this stretch of a recording. What was there is cut back, so no two overlap.
    mutating func setGrade(_ g: Grade?, _ file: String, in r: Range) {
        var kept: [Grade.Part] = []
        for p in gradeParts?[file] ?? [] {
            for rest in Self.subtract([r], from: [p.range]) where rest.length >= Self.shortest { kept.append(.init(range: rest, grade: p.grade)) }
        }
        if let g { kept.append(.init(range: r, grade: g)) }
        var all = gradeParts ?? [:]
        all[file] = kept.isEmpty ? nil : kept.sorted { $0.range.start < $1.range.start }
        gradeParts = all.isEmpty ? nil : all
    }

    func sameColor(_ o: Timeline) -> Bool { grade == o.grade && grade2 == o.grade2 && gradeParts == o.gradeParts }
}

/// Color: a palette, the strength of it, and sliders. Only the picture is changed, never the recording.
extension EditorModel {
    /// There is a picture to change.
    var canColor: Bool { frameSize != .zero }

    /// The stretches of the selected part, in their own recordings.
    var colorRuns: [ColorRun] {
        guard let media, let s = selectedSection else { return [] }
        return cameraRuns(1, s, media)?.map { ColorRun(file: $0.file, range: $0.range, length: $0.length) } ?? []
    }

    var colorTarget: ColorTarget {
        let runs = colorRuns
        return color.scope == .part && !runs.isEmpty ? .part(runs) : .take(hasSecondCamera ? color.camera : 1)
    }

    /// The camera that plays at the playhead.
    var cameraAtHead: Int {
        guard hasSecondCamera, let media, let place = media.files(in: .init(start: head.recorded, end: head.recorded + 0.01)).first, let m = place.media else { return 1 }
        return timeline.camera(m.movie.lastPathComponent, at: place.range.start)
    }

    func grade(_ target: ColorTarget) -> Grade {
        switch target {
        case let .take(c): return (c == 2 ? timeline.grade2 : timeline.grade) ?? Grade()
        case let .part(runs):
            guard let r = runs.first else { return Grade() }
            return timeline.gradeParts?[r.file]?.last { $0.range.contains(r.range.start) }?.grade ?? timeline.color(r.file, at: r.range.start) ?? Grade()
        }
    }

    /// The selected part has a color of its own.
    var hasOwnColor: Bool {
        guard case let .part(runs) = colorTarget else { return false }
        return runs.contains { r in timeline.gradeParts?[r.file]?.contains { $0.range.start < r.range.end && $0.range.end > r.range.start } == true }
    }

    func place(_ g: Grade?, in t: inout Timeline, _ target: ColorTarget) {
        switch target {
        case let .take(c):
            let v = g.flatMap { $0.isNone ? nil : $0 }
            if c == 2 { t.grade2 = v } else { t.grade = v }
        case let .part(runs): for r in runs { t.setGrade(g, r.file, in: r.range) }
        }
    }

    // MARK: Changing it

    /// One undo step.
    func setColor(_ name: String, _ body: (inout Grade) -> Void) {
        guard canColor else { return }
        let target = colorTarget
        var g = grade(target)
        body(&g)
        change(name) { place(g, in: &$0, target) }
    }

    /// A palette from the grid. nil: none.
    func choose(look: Grade.Look?) { setColor(look.map { "Palette \($0.name)" } ?? "No Palette") { $0.look = look; $0.lut = nil; $0.intensity = 1 } }

    /// A saved or imported one. It holds all of what was set, so the sliders start again.
    func choose(lut name: String) { setColor("Palette \(name)") { $0 = Grade(); $0.lut = name } }

    func chosen(_ g: Grade) -> String { g.lut.map { "lut:\($0)" } ?? g.look?.rawValue ?? "none" }

    func resetColor() { setColor("Reset Color") { $0 = Grade() } }

    /// Back to the take's color.
    func useTakeColor() {
        guard case let .part(runs) = colorTarget, hasOwnColor else { return }
        change("Use the Take's Color") { t in for r in runs { t.setGrade(nil, r.file, in: r.range) } }
    }

    /// A slider is moving. The picture follows at once, and the edit is made when it is let go.
    func dragColor(_ body: (inout Grade) -> Void) {
        guard canColor else { return }
        if color.base == nil {
            color.base = timeline
            color.target = colorTarget
            color.live = grade(colorTarget)
        }
        guard let target = color.target, var g = color.live, let base = color.base else { return }
        body(&g)
        color.live = g
        var t = base
        place(g, in: &t, target)
        color.shown = t
        colorChanged()
    }

    /// Let go: one undo step for the whole drag.
    func endColor(_ name: String) {
        guard let g = color.live, let target = color.target else { return }
        color.live = nil
        color.base = nil
        color.target = nil
        change(name) { place(g, in: &$0, target) }
        color.shown = nil
        colorChanged(now: true)
    }

    // MARK: On the picture

    /// The picture is told, at most 20 times a second. A newer one waits for the next turn.
    func colorChanged(now: Bool = false) {
        if now {
            color.task?.cancel()
            color.task = nil
            color.appliedAt = Date()
            return applyColor()
        }
        if color.task != nil { return }
        let wait = 0.05 - Date().timeIntervalSince(color.appliedAt)
        if wait <= 0 {
            color.appliedAt = Date()
            return applyColor()
        }
        color.task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(wait * 1000) + 1))
            guard let self, !Task.isCancelled else { return }
            self.color.task = nil
            self.color.appliedAt = Date()
            self.applyColor()
        }
    }

    /// Hold the key to see the picture without color. Nothing is saved.
    func peek(_ on: Bool, key: UInt16? = nil) {
        guard color.peeking != on, !on || canColor else { return }
        color.peeking = on
        color.peekKey = on ? key : nil
        if timeline.hasColor || color.shown != nil { colorChanged(now: true) }
    }

    /// The key may have been let go where nobody heard.
    func checkPeek() {
        if color.peeking, let k = color.peekKey, !CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(k)) { peek(false) }
    }

    // MARK: Looking at it

    /// A frame of the camera as recorded, for what is shown now.
    func colorFrame(_ target: ColorTarget) async -> CGImage? {
        guard let media, canColor else { return nil }
        switch target {
        case let .take(c): return await media.cameraFrame(timeline, at: head.recorded, camera: c)
        case let .part(runs):
            // A part's stretches are in their own recordings' time.
            let place = media.files(in: .init(start: head.recorded, end: head.recorded + 0.01)).first
            let file = place?.media?.movie.lastPathComponent, at = place?.range.start ?? 0
            let here = runs.first { $0.file == file && $0.range.contains(at) }
            guard let r = here ?? runs.first else { return nil }
            let t = here == nil ? r.range.start : at
            return await media.cameraFrame(timeline, file: r.file, at: t, camera: timeline.camera(r.file, at: t))
        }
    }

    /// A frame with what the grade does to it.
    nonisolated static func graded(_ frame: CGImage, _ g: Grade) -> CGImage? {
        let base = CIImage(cgImage: frame)
        return ColorThumbs.context.createCGImage(GradeTools.apply(g, to: base), from: base.extent)
    }

    /// Fresh small pictures for the grid, once the playhead has rested.
    func refreshThumbs(wait: Double = 0.35) {
        let thumbs = color.thumbs
        thumbs.task?.cancel()
        guard canColor else { return thumbs.images = [:] }
        let target = colorTarget, luts = color.luts
        thumbs.task = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(wait * 1000)))
            guard let self, !Task.isCancelled, !self.playing else { return }
            let key = "\(target)-\(Int(self.head.recorded * 10))-\(luts.joined(separator: ","))"
            if let hit = thumbs.cache[key] { return thumbs.images = hit }
            guard let frame = await self.colorFrame(target), !Task.isCancelled else { return }
            var grades: [(String, Grade?)] = [("none", nil)]
            for look in Grade.Look.allCases { var g = Grade(); g.look = look; grades.append((look.rawValue, g)) }
            for name in luts { var g = Grade(); g.lut = name; grades.append(("lut:\(name)", g)) }
            let made = await Task.detached(priority: .utility) { ColorThumbs.render(frame, grades) }.value
            guard !Task.isCancelled else { return }
            thumbs.renders += 1
            if thumbs.cache.count > 12 { thumbs.cache = [:] }
            thumbs.cache[key] = made
            thumbs.images = made
        }
    }

    // MARK: Help from the engine

    /// Fixes light and color for the picture on show.
    func autoColor() async {
        guard canColor, !color.busy else { return }
        let target = colorTarget, g = grade(target), source = color.source
        guard let frame = await colorFrame(target) else { return color.note = "There is no picture here to fix." }
        color.busy = true
        defer { color.busy = false }
        let new = await Task.detached { source.auto(frame, g) }.value
        change("Fix Light and Color") { place(new, in: &$0, target) }
        color.note = ""
    }

    /// Camera 2 gets the look camera 1 has at the playhead.
    func matchSecondCamera() async {
        guard canColor, hasSecondCamera, !color.busy, let media else { return }
        let t = head.recorded, source = color.source, g1 = timeline.grade ?? Grade(), g2 = timeline.grade2 ?? Grade()
        guard let one = await media.cameraFrame(timeline, at: t, camera: 1), let two = await media.cameraFrame(timeline, at: t, camera: 2) else {
            return color.note = "Both cameras need a picture at the playhead."
        }
        color.busy = true
        defer { color.busy = false }
        let new = await Task.detached { () -> Grade in
            let reference = Self.graded(one, g1) ?? one
            return source.match(two, g2, reference)
        }.value
        change("Match Camera 2") { $0.grade2 = new.isNone ? nil : new }
        color.note = ""
    }

    /// A palette made from a photo's colors.
    func matchPhoto(_ photo: CGImage) async {
        guard canColor, !color.busy else { return }
        let target = colorTarget, source = color.source
        guard let frame = await colorFrame(target) else { return color.note = "There is no picture here to match." }
        color.busy = true
        defer { color.busy = false }
        let text = await Task.detached { source.matchCube(frame, photo) }.value
        var n = 1
        while color.luts.contains("From photo \(n)") { n += 1 }
        do {
            let name = try source.save(text, "From photo \(n)")
            color.photos[name] = Self.small(photo)
            color.luts = source.names()
            choose(lut: name)
            color.note = ""
        } catch {
            color.note = "The palette couldn't be saved: \(error.localizedDescription)"
        }
    }

    nonisolated static func small(_ image: CGImage, _ side: Double = 96) -> CGImage {
        let s = min(1, side / Double(max(image.width, image.height)))
        guard s < 1, let c = CGContext(data: nil, width: max(1, Int(Double(image.width) * s)), height: max(1, Int(Double(image.height) * s)), bitsPerComponent: 8, bytesPerRow: 0,
                                       space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return image }
        c.interpolationQuality = .medium
        c.draw(image, in: CGRect(x: 0, y: 0, width: c.width, height: c.height))
        return c.makeImage() ?? image
    }

    /// An image from a file, at a size that is enough to take its colors from.
    nonisolated static func photo(at url: URL) -> CGImage? {
        guard let s = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(s, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                          kCGImageSourceThumbnailMaxPixelSize: 1600] as CFDictionary)
    }

    func importLUT(_ url: URL) {
        guard canColor else { return }
        do {
            let name = try color.source.add(url)
            color.luts = color.source.names()
            choose(lut: name)
            color.note = ""
        } catch {
            color.note = "That file couldn't be read as a LUT."
        }
    }

    /// The current color as a palette of its own.
    func savePalette(named name: String) {
        let clean = name.replacingOccurrences(of: "/", with: " ").replacingOccurrences(of: ":", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard canColor, !clean.isEmpty else { return color.note = "Give the palette a name." }
        do {
            let saved = try color.source.save(color.source.cubeText(grade(colorTarget)), clean)
            color.luts = color.source.names()
            color.note = "Saved as \(saved)."
        } catch {
            color.note = "The palette couldn't be saved: \(error.localizedDescription)"
        }
    }

    func exportLUT(to url: URL) {
        do {
            try color.source.cubeText(grade(colorTarget)).write(to: url, atomically: true, encoding: .utf8)
            color.note = "Saved \(url.lastPathComponent)."
        } catch {
            color.note = "The LUT couldn't be saved: \(error.localizedDescription)"
        }
    }
}
