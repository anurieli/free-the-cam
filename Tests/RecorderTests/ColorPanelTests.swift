import AVFoundation
import AppKit
import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render

@MainActor
final class ColorPanelTests: XCTestCase {
    /// A made-up room, so the thumbnails have colors to change.
    private func scene() -> CVPixelBuffer {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 640, 360, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        let buffer = out!
        CVPixelBufferLockBaseAddress(buffer, [])
        defer { CVPixelBufferUnlockBaseAddress(buffer, []) }
        let c = CGContext(data: CVPixelBufferGetBaseAddress(buffer), width: 640, height: 360, bitsPerComponent: 8, bytesPerRow: CVPixelBufferGetBytesPerRow(buffer),
                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)!
        let sky = CGGradient(colorsSpace: nil, colors: [CGColor(red: 0.55, green: 0.65, blue: 0.75, alpha: 1), CGColor(red: 0.85, green: 0.8, blue: 0.7, alpha: 1)] as CFArray, locations: [0, 1])!
        c.drawLinearGradient(sky, start: CGPoint(x: 0, y: 360), end: CGPoint(x: 0, y: 0), options: [])
        c.setFillColor(CGColor(red: 0.35, green: 0.45, blue: 0.3, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 640, height: 90))
        c.setFillColor(CGColor(red: 0.2, green: 0.25, blue: 0.4, alpha: 1))
        c.fillEllipse(in: CGRect(x: 190, y: -140, width: 260, height: 300))
        c.setFillColor(CGColor(red: 0.85, green: 0.65, blue: 0.55, alpha: 1))
        c.fillEllipse(in: CGRect(x: 250, y: 120, width: 140, height: 180))
        c.setFillColor(CGColor(red: 0.95, green: 0.8, blue: 0.3, alpha: 1))
        c.fillEllipse(in: CGRect(x: 520, y: 240, width: 60, height: 60))
        return buffer
    }

    private func open(_ prepare: (URL) throws -> Void = { _ in }) async throws -> (EditorModel, URL) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let url = dir.appendingPathComponent("Test.ftc/media/REC_1.mov")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let frame = scene(), w = ScreenWriter(url: url)
        for i in 0..<180 {
            w.append(frame, at: CMTime(seconds: Double(i) / 30, preferredTimescale: 600))
            try await Task.sleep(for: .milliseconds(5))
        }
        let problem: String? = await withCheckedContinuation { c in w.finish(at: 6) { c.resume(returning: $0) } }
        XCTAssertNil(problem)
        try Package.create(dir.appendingPathComponent("Test.ftc"))
        try prepare(url)
        let edit = EditorModel(await TakeLibrary.item(url))
        edit.color.source = Self.fake
        XCTAssertTrue(edit.player.isMuted, "tests make no sound")
        for _ in 0..<100 where edit.media == nil { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertNotNil(edit.media)
        return (edit, dir)
    }

    /// Never the real engine's folder, and never a real answer.
    private final class Saved: @unchecked Sendable { var cubes: [String: String] = [:] }
    nonisolated private static let store = Saved()
    private static var fake: ColorSource {
        var s = ColorSource()
        s.auto = { _, g in var n = g; n.exposure = 0.2; n.contrast = 0.1; return n }
        s.match = { _, g, _ in var n = g; n.warmth = -0.3; return n }
        s.matchCube = { _, _ in "LUT_3D_SIZE 2\n# photo\n" }
        s.cubeText = { g in "LUT_3D_SIZE 2\n# \(g.look?.rawValue ?? "none") \(g.exposure)\n" }
        s.save = { text, name in store.cubes[name] = text; return name }
        s.add = { url in let name = url.deletingPathExtension().lastPathComponent; store.cubes[name] = (try? String(contentsOf: url, encoding: .utf8)) ?? ""; return name }
        s.names = { store.cubes.keys.sorted() }
        s.palette = { store.cubes[$0] == nil ? nil : [[1, 0, 0], [0, 1, 0], [0, 0, 1], [1, 1, 0], [0, 1, 1]] }
        return s
    }

    private func photo() -> CGImage {
        let c = CGContext(data: nil, width: 64, height: 40, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(red: 0.9, green: 0.6, blue: 0.2, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 64, height: 40))
        return c.makeImage()!
    }

    private func done(_ edit: EditorModel, _ dir: URL) { edit.close(); try? FileManager.default.removeItem(at: dir) }

    func testWholeTake() async throws {
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        XCTAssertTrue(edit.canColor)
        XCTAssertNil(edit.timeline.grade)
        edit.choose(look: .golden)
        XCTAssertEqual(edit.timeline.grade?.look, .golden)
        XCTAssertEqual(edit.undoName, "Palette Golden hour")
        edit.setColor("Strength") { $0.intensity = 0.5 }
        XCTAssertEqual(edit.timeline.grade?.intensity, 0.5)
        edit.choose(look: .noir)
        XCTAssertEqual(edit.timeline.grade?.look, .noir)
        XCTAssertEqual(edit.timeline.grade?.intensity, 1, "a new palette starts at full strength")
        edit.choose(look: nil)
        XCTAssertNil(edit.timeline.grade, "none and no sliders is nothing to save")
        XCTAssertNil(edit.timeline.grade2)
        XCTAssertNil(edit.timeline.gradeParts)
        XCTAssertEqual(edit.chosen(Grade()), "none")
    }

    func testPerCamera() async throws {
        let (edit, dir) = try await open { url in
            try FileManager.default.copyItem(at: url, to: url.deletingLastPathComponent().appendingPathComponent("second.mov"))
            var saved = try Edit.load(for: url), t = Timeline()
            t.angles = [url.lastPathComponent: [.init(file: "second.mov", offset: 0)]]
            saved.timeline = t
            try saved.save(for: url)
        }
        defer { done(edit, dir) }
        let host = edit.take.movie.lastPathComponent
        XCTAssertTrue(edit.hasSecondCamera)
        edit.color.camera = 2
        edit.choose(look: .tealOrange)
        XCTAssertEqual(edit.timeline.grade2?.look, .tealOrange)
        XCTAssertNil(edit.timeline.grade)
        edit.color.camera = 1
        edit.choose(look: .film)
        XCTAssertEqual(edit.timeline.grade?.look, .film)
        XCTAssertEqual(edit.timeline.grade2?.look, .tealOrange)
        XCTAssertEqual(edit.timeline.color(host, at: 1)?.look, .film)
        edit.change("Camera 2") { $0.setCamera(2, host, in: .init(start: 2, end: 4), length: 6) }
        XCTAssertEqual(edit.timeline.color(host, at: 3)?.look, .tealOrange)
        XCTAssertEqual(edit.timeline.color(host, at: 5)?.look, .film)
        // Camera 2 follows camera 1's look.
        await edit.matchSecondCamera()
        XCTAssertEqual(edit.timeline.grade2?.warmth, -0.3)
        XCTAssertEqual(edit.undoName, "Match Camera 2")
        edit.undo()
        XCTAssertEqual(edit.timeline.grade2?.look, .tealOrange)
    }

    func testPerPart() async throws {
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        let host = edit.take.movie.lastPathComponent
        edit.seek(2)
        edit.split()
        edit.choose(look: .moody)
        XCTAssertEqual(edit.timeline.grade?.look, .moody)
        edit.selection = .clip(.init(start: 0, end: 2))
        XCTAssertEqual(edit.colorRuns.map(\.range), [.init(start: 0, end: 2)])
        XCTAssertFalse(edit.hasOwnColor)
        edit.color.scope = .part
        XCTAssertEqual(edit.colorTarget, .part(edit.colorRuns))
        edit.choose(look: .pastel)
        XCTAssertEqual(edit.timeline.gradeParts?[host], [.init(range: .init(start: 0, end: 2), grade: edit.timeline.gradeParts![host]![0].grade)])
        XCTAssertEqual(edit.timeline.color(host, at: 1)?.look, .pastel)
        XCTAssertEqual(edit.timeline.color(host, at: 3)?.look, .moody, "the rest keeps the take's color")
        XCTAssertTrue(edit.hasOwnColor)
        XCTAssertEqual(edit.timeline.grade?.look, .moody, "the take's own color is not touched")
        // It follows the recording and its time: a copy of the part shows the same color.
        edit.duplicate(.clip(.init(start: 0, end: 2)))
        XCTAssertEqual(edit.timeline.gradeParts?[host]?.count, 1)
        // Back to the take's color.
        edit.selection = .clip(.init(start: 0, end: 2))
        edit.useTakeColor()
        XCTAssertNil(edit.timeline.gradeParts)
        XCTAssertEqual(edit.timeline.color(host, at: 1)?.look, .moody)
        XCTAssertEqual(edit.undoName, "Use the Take's Color")
        edit.undo()
        XCTAssertNotNil(edit.timeline.gradeParts)
    }

    func testChoosingARangeAgainReplacesWhatOverlaps() {
        var a = Grade(), b = Grade(), c = Grade()
        a.look = .golden
        b.look = .noir
        c.look = .film
        var t = Timeline()
        t.setGrade(a, "x.mov", in: .init(start: 0, end: 4))
        t.setGrade(b, "x.mov", in: .init(start: 2, end: 6))
        XCTAssertEqual(t.gradeParts?["x.mov"], [.init(range: .init(start: 0, end: 2), grade: a), .init(range: .init(start: 2, end: 6), grade: b)])
        t.setGrade(c, "x.mov", in: .init(start: 1, end: 3))
        XCTAssertEqual(t.gradeParts?["x.mov"]?.map(\.range), [.init(start: 0, end: 1), .init(start: 1, end: 3), .init(start: 3, end: 6)])
        XCTAssertEqual(t.gradeParts?["x.mov"]?.map(\.grade.look), [.golden, .film, .noir])
        t.setGrade(c, "x.mov", in: .init(start: 0, end: 6))
        XCTAssertEqual(t.gradeParts?["x.mov"]?.count, 1)
        t.setGrade(nil, "x.mov", in: .init(start: 0, end: 6))
        XCTAssertNil(t.gradeParts)
    }

    func testReset() async throws {
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        edit.choose(look: .earth)
        edit.setColor("Exposure") { $0.exposure = 0.4 }
        edit.resetColor()
        XCTAssertNil(edit.timeline.grade)
        XCTAssertEqual(edit.undoName, "Reset Color")
        edit.undo()
        XCTAssertEqual(edit.timeline.grade?.exposure, 0.4)
        XCTAssertEqual(edit.timeline.grade?.look, .earth)
    }

    func testOneUndoStepForEachDrag() async throws {
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        let first = edit.history.past.count
        for v in stride(from: 0.0, through: 0.8, by: 0.1) { edit.dragColor { $0.exposure = v } }
        XCTAssertNil(edit.timeline.grade, "nothing is saved while the slider moves")
        XCTAssertEqual(edit.history.past.count, first)
        edit.endColor("Exposure")
        XCTAssertEqual(edit.timeline.grade?.exposure ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertEqual(edit.history.past.count, first + 1)
        for v in [0.1, 0.3, -0.2] { edit.dragColor { $0.contrast = v } }
        edit.endColor("Contrast")
        XCTAssertEqual(edit.history.past.count, first + 2)
        XCTAssertEqual(edit.undo(), "Contrast")
        XCTAssertEqual(edit.timeline.grade?.contrast, 0)
        XCTAssertEqual(edit.timeline.grade?.exposure ?? 0, 0.8, accuracy: 1e-9)
        XCTAssertEqual(edit.undo(), "Exposure")
        XCTAssertNil(edit.timeline.grade)
        XCTAssertEqual(edit.redo(), "Exposure")
        // A drag that comes back to where it began is no step.
        edit.dragColor { $0.tint = 0.5 }
        edit.dragColor { $0.tint = 0 }
        let steps = edit.history.past.count
        edit.endColor("Tint")
        XCTAssertEqual(edit.history.past.count, steps)
    }

    func testSavedWithTheEditAndLoadedAgain() async throws {
        let (edit, dir) = try await open()
        let movie = edit.take.movie, host = movie.lastPathComponent
        edit.choose(look: .film)
        edit.setColor("Warmth") { $0.warmth = 0.25 }
        edit.seek(3)
        edit.split()
        edit.selection = .clip(.init(start: 3, end: 6))
        edit.color.scope = .part
        edit.choose(look: .noir)
        let saved = try Edit.load(for: movie).timeline
        XCTAssertEqual(saved?.grade?.look, .film)
        XCTAssertEqual(saved?.grade?.warmth, 0.25)
        XCTAssertEqual(saved?.gradeParts?[host]?.first?.grade.look, .noir)
        XCTAssertEqual(saved, edit.timeline)
        edit.close()
        let again = EditorModel(await TakeLibrary.item(movie))
        defer { again.close(); try? FileManager.default.removeItem(at: dir) }
        XCTAssertEqual(again.timeline.grade?.look, .film)
        XCTAssertEqual(again.timeline.gradeParts?[host]?.first?.range, .init(start: 3, end: 6))
    }

    func testBackslashSavesNothing() async throws {
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        edit.choose(look: .golden)
        let timeline = edit.timeline, history = edit.history, saved = try Edit.load(for: edit.take.movie)
        edit.peek(true, key: 42)
        XCTAssertTrue(edit.color.peeking)
        XCTAssertEqual(edit.timeline, timeline)
        edit.peek(false)
        XCTAssertFalse(edit.color.peeking)
        XCTAssertEqual(edit.timeline, timeline)
        XCTAssertEqual(edit.history.past.count, history.past.count)
        XCTAssertEqual(try Edit.load(for: edit.take.movie).timeline, saved.timeline)
        XCTAssertEqual(try Edit.load(for: edit.take.movie).history?.past.count, saved.history?.past.count)
        // Focus lost with the key down: it must not stay.
        edit.peek(true, key: 42)
        NotificationCenter.default.post(name: NSApplication.didResignActiveNotification, object: NSApp)
        XCTAssertFalse(edit.color.peeking)
        edit.peek(true, key: 42)
        NotificationCenter.default.post(name: NSWindow.didResignKeyNotification, object: nil)
        XCTAssertFalse(edit.color.peeking)
        // Nothing to see without a picture.
        edit.change("Hide") { $0.pictureOn = false }
        edit.peek(true)
        XCTAssertFalse(edit.color.peeking)
    }

    func testNothingWithoutAPicture() async throws {
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        edit.change("Hide Picture") { $0.pictureOn = false }
        XCTAssertFalse(edit.canColor)
        let steps = edit.history.past.count
        edit.choose(look: .golden)
        edit.setColor("Exposure") { $0.exposure = 1 }
        edit.dragColor { $0.exposure = 1 }
        edit.endColor("Exposure")
        await edit.autoColor()
        await edit.matchPhoto(photo())
        edit.importLUT(URL(fileURLWithPath: "/nonexistent.cube"))
        edit.resetColor()
        XCTAssertNil(edit.timeline.grade)
        XCTAssertEqual(edit.history.past.count, steps)
        edit.refreshThumbs(wait: 0)
        XCTAssertTrue(edit.color.thumbs.images.isEmpty)
    }

    func testPlaybackKeepsItsItemAndIsTold20TimesASecondAtMost() async throws {
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        let item = try XCTUnwrap(edit.player.currentItem)
        edit.togglePlay()
        let before = edit.color.applied
        let start = Date()
        for i in 0..<200 {
            edit.dragColor { $0.exposure = Double(i) / 400 }
            try await Task.sleep(for: .milliseconds(2))
        }
        let seconds = Date().timeIntervalSince(start)
        try await Task.sleep(for: .milliseconds(120))
        XCTAssertLessThanOrEqual(Double(edit.color.applied - before), seconds * 20 + 3)
        XCTAssertGreaterThan(edit.color.applied, before)
        edit.endColor("Exposure")
        XCTAssertTrue(edit.player.currentItem === item, "no new item, so playing goes on")
        edit.choose(look: .golden)
        edit.resetColor()
        edit.undo()
        edit.undo()
        XCTAssertTrue(edit.player.currentItem === item, "from none to some color and back")
        edit.pause()
    }

    func testPalettesFromTheEngine() async throws {
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        Self.store.cubes = [:]
        edit.color.luts = []
        await edit.autoColor()
        XCTAssertEqual(edit.timeline.grade?.exposure, 0.2)
        XCTAssertEqual(edit.undoName, "Fix Light and Color")
        edit.undo()
        // A photo.
        await edit.matchPhoto(photo())
        XCTAssertEqual(edit.timeline.grade?.lut, "From photo 1")
        XCTAssertNotNil(edit.color.photos["From photo 1"])
        XCTAssertEqual(edit.color.luts, ["From photo 1"])
        XCTAssertEqual(edit.undoName, "Palette From photo 1")
        XCTAssertEqual(edit.chosen(edit.grade(edit.colorTarget)), "lut:From photo 1")
        await edit.matchPhoto(photo())
        XCTAssertEqual(edit.timeline.grade?.lut, "From photo 2")
        // Saved from what is set, and not changed by it.
        edit.choose(look: .earth)
        let was = edit.timeline
        edit.savePalette(named: " My look ")
        XCTAssertEqual(edit.timeline, was)
        XCTAssertEqual(Self.store.cubes["My look"], "LUT_3D_SIZE 2\n# earth 0.0\n")
        XCTAssertTrue(edit.color.luts.contains("My look"))
        edit.savePalette(named: "  ")
        XCTAssertEqual(edit.color.note, "Give the palette a name.")
        // Picking it starts the sliders again.
        edit.setColor("Exposure") { $0.exposure = 0.5 }
        edit.choose(lut: "My look")
        XCTAssertEqual(edit.timeline.grade, { var g = Grade(); g.lut = "My look"; return g }())
        // An imported one, and an export.
        let file = dir.appendingPathComponent("Warm.cube")
        try "LUT_3D_SIZE 2\n".write(to: file, atomically: true, encoding: .utf8)
        edit.importLUT(file)
        XCTAssertEqual(edit.timeline.grade?.lut, "Warm")
        let out = dir.appendingPathComponent("out.cube")
        edit.exportLUT(to: out)
        XCTAssertTrue(try String(contentsOf: out, encoding: .utf8).hasPrefix("LUT_3D_SIZE"))
        Self.store.cubes = [:]
    }

    func testThumbnailsAreMadeOnceAndKept() async throws {
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        Self.store.cubes = ["Mine": "x"]
        edit.color.luts = ["Mine"]
        let thumbs = edit.color.thumbs
        edit.refreshThumbs(wait: 0)
        for _ in 0..<100 where thumbs.images.count < 10 { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(Set(thumbs.images.keys), Set(["none", "lut:Mine"] + Grade.Look.allCases.map(\.rawValue)))
        XCTAssertLessThanOrEqual(try XCTUnwrap(thumbs.images["none"]).width, 240)
        XCTAssertEqual(thumbs.renders, 1)
        edit.refreshThumbs(wait: 0)
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertEqual(thumbs.renders, 1, "the same frame comes from the cache")
        // While it plays they are left alone.
        edit.togglePlay()
        let n = thumbs.renders
        edit.seek(4)
        edit.refreshThumbs(wait: 0.05)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertEqual(thumbs.renders, n)
        edit.pause()
        Self.store.cubes = [:]
    }

    /// Pictures of the panel, and a check that it fits.
    func testPanelShots() async throws {
        _ = NSApplication.shared
        let (edit, dir) = try await open()
        defer { done(edit, dir) }
        Self.store.cubes = ["Sunday film": "x", "From photo 1": "x"]
        edit.color.luts = ["Sunday film", "From photo 1"]
        edit.color.photos["From photo 1"] = EditorModel.small(photo())
        edit.seek(1.5)
        edit.choose(look: .golden)
        edit.setColor("Strength") { $0.intensity = 0.7 }
        let model = AppModel.shared
        let library = TakeLibrary(root: dir)
        for (size, name) in [(NSSize(width: 1512, height: 982), "color-panel-1512"), (Fit.smallest, "color-panel-800")] {
            for advanced in [false, true] {
                UserDefaults.standard.set(advanced, forKey: "colorAdvanced")
                UserDefaults.standard.set("color", forKey: "editPanel")
                let view = VStack(spacing: 1) {
                    HStack(spacing: 1) {
                        TakesList(model: model, library: library).frame(width: 240)
                        EditorView(model: model, edit: edit)
                    }
                    EditorBar(model: model, edit: edit)
                }
                .environment(\.fit, Fit.of(size))
                let needs = NSHostingController(rootView: view).sizeThatFits(in: size)
                XCTAssertLessThanOrEqual(needs.width, size.width + 0.5, "\(size)")
                XCTAssertLessThanOrEqual(needs.height, size.height + 0.5, "\(size)")
                guard let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] else { continue }
                let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).preferredColorScheme(.dark).background(Color.windowBack))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                host.layoutSubtreeIfNeeded()
                edit.refreshThumbs(wait: 0)
                try await Task.sleep(for: .seconds(1.5))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name)\(advanced ? "-advanced" : "").png"))
            }
        }
        UserDefaults.standard.removeObject(forKey: "colorAdvanced")
        UserDefaults.standard.removeObject(forKey: "editPanel")
        Self.store.cubes = [:]
    }
}
