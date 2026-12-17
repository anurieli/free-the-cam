import AppKit
import AVFoundation
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render
import SwiftUI
@testable import Transcription
import XCTest

/// Footage dropped where the take is split goes in between. Anywhere else it lies on top.
@MainActor
final class InsertFootageTests: XCTestCase {
    private var dir: URL!
    private var out: String? { ProcessInfo.processInfo.environment["BROLL_UI"] }

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("insert-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        EditorModel.footageStays = false
    }

    override func tearDown() async throws {
        EditorModel.footageStays = false
        LayerLibrary.assets = NoLayerAssets()
        try? FileManager.default.removeItem(at: dir)
    }

    private func open(wide: Bool = true) async throws -> EditorModel {
        let movie = try await DrawnTakes.make(dir, 1, title: "Insert", wide: wide)
        let cache = Transcript.cache(for: movie.deletingPathExtension().appendingPathExtension("WAV"))
        addTeardownBlock { try? FileManager.default.removeItem(at: cache) }
        return try await ready(await TakeLibrary.item(movie))
    }

    private func ready(_ item: TakeItem) async throws -> EditorModel {
        let e = EditorModel(item)
        for _ in 0..<200 where !e.ready { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(e.ready)
        return e
    }

    private func png(_ name: String, _ w: Int = 400, _ h: Int = 200, _ color: NSColor = .red) throws -> URL {
        let rep = try XCTUnwrap(NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: w, pixelsHigh: h, bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        color.setFill()
        NSRect(x: 0, y: 0, width: w, height: h).fill()
        NSGraphicsContext.restoreGraphicsState()
        let url = dir.appendingPathComponent(name)
        try XCTUnwrap(rep.representation(using: .png, properties: [:])).write(to: url)
        return url
    }

    private func split(_ e: EditorModel, at t: Double) {
        e.seek(t)
        e.split()
    }

    /// The middle of the finished picture, 0 to 255.
    private func middle(_ media: EditMedia, _ t: Timeline, at second: Double, shot: String? = nil) async throws -> [Int] {
        let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: false), maker = AVAssetImageGenerator(asset: built.asset)
        maker.videoComposition = built.video
        (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
        let image = try await maker.image(at: EditMedia.time(second)).image, rep = NSBitmapImageRep(cgImage: image)
        if let out, let shot { try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/insert-\(shot).png")) }
        let c = try XCTUnwrap(rep.colorAt(x: image.width / 2, y: image.height / 2)?.usingColorSpace(.sRGB))
        return [c.redComponent, c.greenComponent, c.blueComponent].map { Int($0 * 255) }
    }

    // MARK: Where

    func testOnlyNearASplit() async throws {
        let e = try await open()
        defer { e.close() }
        split(e, at: 10)
        let parts = e.sections
        XCTAssertEqual(parts.count, 2)
        XCTAssertEqual(e.gap(at: 10.1, reach: 0.5)?.before, parts[1].section)
        XCTAssertEqual(e.gap(at: 9.7, reach: 0.5)?.view ?? 0, 10, accuracy: 0.01)
        XCTAssertNil(e.gap(at: 5, reach: 0.5), "the middle of a part")
        XCTAssertNil(e.gap(at: 11, reach: 0.5))
        XCTAssertEqual(e.gap(at: 0.2, reach: 0.5)?.before, parts[0].section, "before the first one")
        let end = try XCTUnwrap(e.gap(at: e.axis.total - 0.1, reach: 0.5))
        XCTAssertNil(end.before, "after the last one")
        XCTAssertNil(e.gap(at: 5, reach: 100), "zoomed all the way out there is still room to lie on top")
    }

    // MARK: A video

    func testAVideoGoesInBetween() async throws {
        let e = try await open()
        defer { e.close() }
        var told: [String] = []
        e.onSay = { told.append($0) }
        split(e, at: 10)
        let before = e.timeline, total = e.axis.total, second = e.sections[1].section
        let clip = try await DrawnTakes.make(dir.appendingPathComponent("clips"), 2, title: "Clip", wide: false, seconds: 4)
        await e.drop([clip], at: .between(second))
        XCTAssertTrue((e.timeline.layers ?? []).isEmpty, "nothing lies on top")
        XCTAssertEqual(e.axis.total, total + 4, accuracy: 0.1, "what follows plays later")
        let all = e.sections
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all[1].view, 10, accuracy: 0.01)
        XCTAssertEqual(all[2].view, 14, accuracy: 0.1)
        XCTAssertEqual(all[2].section, second)
        XCTAssertEqual(e.assets.count, 1, "kept with the project")
        XCTAssertTrue(told.last?.contains("went in") == true, told.last ?? "")
        XCTAssertEqual(e.pieces.reduce(0) { $0 + $1.length }, total + 4, accuracy: 0.1)
        XCTAssertTrue(e.selectedSection == all[1].section, "it is picked")
        // Its words are nobody's, and its silence is not a pause.
        XCTAssertEqual(e.said.count, DrawnTakes.words.split(separator: " ").count)
        let after = e.timeline
        XCTAssertEqual(e.undo(), "Insert Clip")
        XCTAssertEqual(e.timeline, before, "one undo")
        XCTAssertEqual(e.assets.count, 1)
        XCTAssertNotNil(e.redo())
        XCTAssertEqual(e.timeline, after)
        // Opened again, it is still there.
        let again = try await ready(await TakeLibrary.item(e.take.movie))
        XCTAssertNil(again.problem)
        XCTAssertEqual(again.axis.total, total + 4, accuracy: 0.1)
        again.close()
    }

    func testSeveralGoInOneAfterTheOther() async throws {
        let e = try await open()
        defer { e.close() }
        split(e, at: 10)
        let total = e.axis.total
        await e.drop([try png("A.png"), try png("B.png", 100, 300, .blue)], at: .between(e.sections[1].section))
        XCTAssertEqual(e.sections.count, 4)
        XCTAssertEqual(e.axis.total, total + 20, accuracy: 0.01, "ten seconds each")
        XCTAssertEqual(e.timeline.cuts.filter(\.isInsert).map(\.why), ["A", "B"])
        XCTAssertEqual(e.undo(), "Insert 2 Clips")
        XCTAssertEqual(e.axis.total, total, accuracy: 0.001)
        // At the end, and at the start.
        await e.drop([try png("A.png")], at: .between(nil))
        XCTAssertEqual(e.sections.last?.end ?? 0, total + 10, accuracy: 0.01)
        XCTAssertNotNil(e.timeline.cuts.last { $0.isInsert })
        await e.drop([try png("B.png", 100, 300, .blue)], at: .between(e.sections.first?.section))
        if case .part? = e.sections.first?.section {} else { XCTFail("first of all") }
    }

    // MARK: The picture and the sound

    func testItPlaysAsItIsAndIsExported() async throws {
        let e = try await open()
        defer { e.close() }
        split(e, at: 10)
        await e.drop([try png("Red.png", 300, 600)], at: .between(e.sections[1].section))
        // The take is mirrored and has a color. The footage has neither.
        e.change("Look") { t in
            t.flipped = true
            var g = Grade()
            g.saturation = -1
            t.grade = g
        }
        let media = try XCTUnwrap(e.media), red = try await middle(media, e.timeline, at: 15, shot: "still")
        XCTAssertGreaterThan(red[0], 200, "\(red)")
        XCTAssertLessThan(red[1], 80, "\(red)")
        let take = try await middle(media, e.timeline, at: 5, shot: "take")
        XCTAssertNotEqual(take, red)
        // It can be dragged out longer than it came in.
        let part = e.sections[1].section
        e.trim(part, start: false, by: 5)
        e.endDrag("Trim")
        XCTAssertEqual(e.sections[1].length, 15, accuracy: 0.01)
        // Exported, with the right length.
        await withCheckedContinuation { done in e.openOriginals { done.resume() } }
        XCTAssertTrue(e.hasOriginals)
        let real = try XCTUnwrap(e.takeOriginals())
        XCTAssertFalse(e.hasOriginals)
        let session = try ExportKind.mp4.session(real, e.timeline), file = dir.appendingPathComponent("out.mp4")
        session.outputURL = file
        await session.export()
        XCTAssertEqual(session.status, .completed, "\(String(describing: session.error))")
        let length = try await AVURLAsset(url: file).load(.duration).seconds
        XCTAssertEqual(length, e.axis.total, accuracy: 0.15)
        // For another program: the files it needs, under their own names.
        let raw = try XCTUnwrap(e.raw(real))
        XCTAssertEqual(raw.missing, [])
        XCTAssertEqual(raw.parts.count, 3)
        XCTAssertTrue(raw.videos.contains { $0.file == raw.parts[1].video })
        XCTAssertNoThrow(try raw.write(in: dir.appendingPathComponent("raw")))
    }

    func testAVideosOwnSoundPlays() async throws {
        let e = try await open()
        defer { e.close() }
        // The drawn takes keep their sound beside them, so this one is exported first to have it inside.
        let made = try await DrawnTakes.make(dir.appendingPathComponent("clips"), 2, title: "Clip", wide: true, seconds: 4), item = await TakeLibrary.item(made)
        let (m, t) = try await EditorModel.opened(item), session = try ExportKind.mp4.session(m, t), clip = dir.appendingPathComponent("With sound.mp4")
        session.outputURL = clip
        await session.export()
        XCTAssertEqual(session.status, .completed)
        split(e, at: 10)
        await e.drop([clip], at: .between(e.sections[1].section))
        let cut = try XCTUnwrap(e.timeline.cuts.first(where: \.isInsert)), media = try XCTUnwrap(e.media)
        XCTAssertTrue(media.fills[cut.fill!.file]?.hasVoice == true)
        for _ in 0..<50 where e.peaks(of: cut.fill!) == nil { try await Task.sleep(for: .milliseconds(20)) }
        XCTAssertGreaterThan(e.peaks(of: cut.fill!)?.max() ?? 0, 0.05, "its wave shows")
        let built = try media.build(e.timeline, pieces: media.pieces(e.timeline), picture: true, voice: true)
        let voice = try XCTUnwrap(built.asset.tracks(withMediaType: .audio).first)
        XCTAssertTrue(voice.segments.contains { !$0.isEmpty && $0.sourceURL?.lastPathComponent == media.fills[cut.fill!.file]?.movie.lastPathComponent })
        XCTAssertNil(media.fills[cut.fill!.file]?.wav)
    }

    // MARK: The library

    private struct Shelf: LayerAssets {
        let file: URL, small: Bool, gone: Bool
        func clip(_ id: String, original: Bool) async -> LayerSource { gone ? .missing("Plug in the drive called Cards.") : .file(file, small: small) }
    }

    func testAClipFromTheLibrary() async throws {
        let e = try await open()
        defer { e.close() }
        var told: [String] = []
        e.onSay = { told.append($0) }
        split(e, at: 10)
        let total = e.axis.total, target = e.sections[1].section, clip = try await DrawnTakes.make(dir.appendingPathComponent("clips"), 2, title: "Clip", wide: true, seconds: 6)
        LayerLibrary.assets = Shelf(file: clip, small: false, gone: true)
        await e.lay(Cover(.library("card/1"), name: "Road", length: 6), at: .between(target))
        XCTAssertEqual(e.axis.total, total, accuracy: 0.001, "nothing changes when it isn't here")
        XCTAssertTrue(told.last?.contains("Plug in the drive") == true, told.last ?? "")
        LayerLibrary.assets = Shelf(file: clip, small: true, gone: false)
        await e.lay(Cover(.library("card/1"), name: "Road", from: 2, length: 6), at: .between(target))
        XCTAssertEqual(e.axis.total, total + 4, accuracy: 0.1, "from the moment that was found")
        XCTAssertTrue(e.assets.isEmpty, "nothing is copied")
        XCTAssertEqual(e.timeline.libraryClips, ["card/1"])
        // A light copy is only for looking.
        await withCheckedContinuation { done in e.openOriginals { done.resume() } }
        let media = try XCTUnwrap(e.takeOriginals())
        XCTAssertThrowsError(try ExportKind.mp4.session(media, e.timeline)) { XCTAssertTrue($0.localizedDescription.contains("Road"), $0.localizedDescription) }
        LayerLibrary.assets = Shelf(file: clip, small: false, gone: false)
        await withCheckedContinuation { done in e.openOriginals { done.resume() } }
        XCTAssertNoThrow(try ExportKind.mp4.session(try XCTUnwrap(e.takeOriginals()), e.timeline))
    }

    // MARK: What is drawn while dragging

    func testTheMarks() async throws {
        _ = NSApplication.shared
        let e = try await open()
        defer { e.close() }
        split(e, at: 10)
        let per = e.span / 1000, row = DropOnTime(edit: e, perPoint: per, rows: 22...150), on = 10 / per
        XCTAssertEqual(row.spot(.init(x: on + 8, y: 60)), .between(e.sections[1].section))
        XCTAssertEqual(row.spot(.init(x: on - 8, y: 120)), .between(e.sections[1].section))
        if case let .time(t) = row.spot(.init(x: on + 30, y: 60)) { XCTAssertEqual(t, 10 + 30 * per, accuracy: 0.01) } else { XCTFail("on top") }
        if case .time = row.spot(.init(x: on, y: 180)) {} else { XCTFail("under the two rows it lies on top") }
        if case .time = DropOnTime(edit: e, perPoint: per).spot(.init(x: on, y: 5)) {} else { XCTFail("a layer's row") }
    }

    /// A made-up drag over the real editor, in a window that is never on the screen: over the split, over the middle, then let go on the split.
    func testADragOverTheSplit() async throws {
        _ = NSApplication.shared
        let e = try await open(), model = AppModel.shared, size = CGSize(width: 1440, height: 900)
        split(e, at: 10)
        e.toggleFootage()
        model.edit = e
        model.room = .cutting
        defer { model.edit = nil; model.room = .record; e.close() }
        let host = NSHostingView(rootView: EditorView(model: model, edit: e).padding(Kit.edge).frame(width: size.width, height: size.height).background(.black).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        defer { window.close() }
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .seconds(1))
        func shoot(_ name: String) throws {
            guard let out else { return }
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: "\(out)/insert-\(name).png"))
        }
        // Dragged out of the panel: how long it is is known.
        e.addAssets([try png("Poster.png", 300, 300, .orange)])
        for _ in 0..<60 where e.assets.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        let asset = try XCTUnwrap(e.assets.first)
        e.laying.carriedAsset = asset
        let board = NSPasteboard(name: .init("insert-\(UUID().uuidString)"))
        defer { board.releaseGlobally() }
        board.clearContents()
        board.setString(asset.item.name, forType: .string)
        func takers(_ v: NSView, _ p: NSPoint) -> [NSView] { (v.registeredDraggedTypes.contains(.init("public.data")) && v.convert(v.bounds, to: nil).contains(p) ? [v] : []) + v.subviews.flatMap { takers($0, p) } }
        // The timeline's rows start after their names, and end before the red plus.
        let y = 720.0
        var row: NSView?, x = 0.0
        for probe in stride(from: 300.0, to: 1300, by: 100) { if let v = takers(host, NSPoint(x: probe, y: size.height - y)).last { row = v; x = probe; break } }
        let target = try XCTUnwrap(row, "nothing takes a drop at \(x), \(y)"), box = target.convert(target.bounds, to: nil)
        let at = box.minX + box.width * 10 / e.axis.total
        func drag(_ x: Double) -> MadeUpDrag { MadeUpDrag(board, NSPoint(x: x, y: size.height - y), window) }
        _ = target.draggingEntered(drag(at - 150))
        XCTAssertEqual(target.draggingUpdated(drag(at - 150)), .copy)
        try await Task.sleep(for: .milliseconds(300))
        try shoot("on-top")
        XCTAssertEqual(target.draggingUpdated(drag(at + 6)), .copy)
        try await Task.sleep(for: .milliseconds(300))
        try shoot("between")
        let total = e.axis.total, last = drag(at + 6)
        XCTAssertTrue(target.prepareForDragOperation(last))
        XCTAssertTrue(target.performDragOperation(last))
        target.concludeDragOperation(last)
        for _ in 0..<60 where e.axis.total == total { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(e.axis.total, total + 10, accuracy: 0.05)
        XCTAssertTrue((e.timeline.layers ?? []).isEmpty)
        XCTAssertEqual(e.inspector, .footage, "the panel stays for the next one")
        try await Task.sleep(for: .seconds(1))
        try shoot("after")
    }
}

extension InsertFootageTests {
    /// A GIF that moves plays through, once. It isn't its first picture for ten seconds.
    func testAGifMoves() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("insert-\(UUID().uuidString).gif")
        defer { try? FileManager.default.removeItem(at: url) }
        let to = try XCTUnwrap(CGImageDestinationCreateWithURL(url as CFURL, "com.compuserve.gif" as CFString, 4, nil))
        for i in 0..<4 {
            let c = try XCTUnwrap(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
            c.setFillColor(i < 2 ? NSColor.red.cgColor : NSColor.blue.cgColor)
            c.fill(CGRect(x: 0, y: 0, width: 200, height: 200))
            CGImageDestinationAddImage(to, try XCTUnwrap(c.makeImage()), [kCGImagePropertyGIFDictionary: [kCGImagePropertyGIFUnclampedDelayTime: 0.5]] as CFDictionary)
        }
        XCTAssertTrue(CGImageDestinationFinalize(to))
        let e = try await open()
        defer { e.close() }
        split(e, at: 10)
        let total = e.axis.total
        await e.drop([url], at: .between(e.sections[1].section))
        XCTAssertEqual(e.axis.total, total + 2, accuracy: 0.05)
        let media = try XCTUnwrap(e.media), first = try await middle(media, e.timeline, at: 10.3), last = try await middle(media, e.timeline, at: 11.7)
        XCTAssertGreaterThan(first[0], 180, "\(first)")
        XCTAssertGreaterThan(last[2], 180, "\(last)")
    }
}
