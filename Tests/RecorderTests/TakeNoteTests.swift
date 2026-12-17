import AVFoundation
import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Recorder
@testable import Render

/// Notes written on the live picture while a take is recorded. No camera is opened, no window is shown and nothing is played.
@MainActor
final class TakeNoteTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private func movie(_ name: String, seconds: Int) async throws -> URL {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        let url = dir.appendingPathComponent("Test.ftc/media/\(name).mov")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let w = ScreenWriter(url: url)
        for i in 0..<seconds * 30 {
            w.append(out!, at: CMTime(seconds: Double(i) / 30, preferredTimescale: 600))
            try await Task.sleep(for: .milliseconds(4))
        }
        let problem: String? = await withCheckedContinuation { c in w.finish(at: Double(seconds)) { c.resume(returning: $0) } }
        XCTAssertNil(problem)
        return url
    }

    private func take(_ movie: URL, _ length: Double, marks: [Mark] = []) -> Take {
        Take(startedAt: Date(), duration: length, video: .init(file: movie.lastPathComponent, width: 320, height: 180, fps: 30, codec: "hevc", droppedFrames: 0),
             audio: .init(file: "a.WAV", device: "Mic", sampleRate: 48000), camera: "Cam", segments: [.init(start: 0, end: length, firstLine: nil, lastLine: nil)],
             mutes: [], marks: marks, lineTimes: [])
    }

    private func said(_ text: String, at t: Double) -> Note { Note(text, start: t, x: 0.1, y: 0.1) }

    func testPlaceAndWords() throws {
        let draft = TakeNoteDraft(.new(at: 12.5, x: 0.99, y: 0.01, beside: []))
        XCTAssertNil(draft.kept(on: nil), "no words, no note")
        draft.text = " \n "
        XCTAssertNil(draft.kept(on: nil))
        draft.text = "  photo of my dog\n"
        let v = CGRect(x: 0, y: 50, width: 1280, height: 720), n = try XCTUnwrap(draft.kept(on: v))
        XCTAssertEqual(n.text, "photo of my dog")
        XCTAssertEqual(n.start, 12.5, "when it was double-clicked")
        XCTAssertNil(n.end, "like one made in the editor")
        XCTAssertNil(n.tag)
        XCTAssertEqual([n.x, n.y, n.width, n.height], [0.7, 0, 0.3, 0.12])
        // Many words: taller, and still inside.
        let low = TakeNoteDraft(.new(at: 0, x: 0.5, y: 1, beside: []))
        low.text = String(repeating: "many words here ", count: 30)
        let tall = try XCTUnwrap(low.kept(on: v))
        XCTAssertGreaterThan(tall.height, 0.12)
        XCTAssertLessThanOrEqual(tall.y + tall.height, 1 + 1e-9)
        XCTAssertTrue(v.insetBy(dx: -0.01, dy: -0.01).contains(low.rect(in: v)))
        // A second one at the same place and time isn't on top of the first.
        XCTAssertNotEqual(Note.new(at: 13, x: 0.99, y: 0.01, beside: [n]).x, n.x)
    }

    func testWhereADoubleClickCounts() {
        let v = CGRect(x: 100, y: 0, width: 800, height: 400), screen = CGRect(x: 700, y: 200, width: 150, height: 150)
        XCTAssertEqual(TakeNoteDraft.place(CGPoint(x: 300, y: 100), in: v, floating: screen), CGPoint(x: 0.25, y: 0.25))
        XCTAssertNil(TakeNoteDraft.place(CGPoint(x: 50, y: 100), in: v, floating: nil), "the black beside the picture")
        XCTAssertNil(TakeNoteDraft.place(CGPoint(x: 750, y: 250), in: v, floating: screen), "that one is dragged")
        XCTAssertNil(TakeNoteDraft.place(.zero, in: .zero, floating: nil))
    }

    func testKeysDontReachTheTake() {
        for (code, key) in [(7, "x"), (34, "i"), (31, "o"), (11, "b"), (40, "k"), (15, "r"), (49, " "), (46, "m"), (14, "e"), (36, "\r"), (51, "\u{7f}")] as [(UInt16, String)] {
            XCTAssertEqual(TakeNoteDraft.key([], code, key, inBox: true), .box, key)
            XCTAssertEqual(TakeNoteDraft.key([], code, key, inBox: false), .nothing, "\(key), typed before the box was ready")
        }
        XCTAssertEqual(TakeNoteDraft.key([], 53, "\u{1b}", inBox: false), .drop)
        XCTAssertEqual(TakeNoteDraft.key([], 53, "\u{1b}", inBox: true), .box)
        XCTAssertEqual(TakeNoteDraft.key(.command, 47, ".", inBox: true), .take)
        XCTAssertEqual(TakeNoteDraft.key(.command, 15, "r", inBox: true), .take)
        XCTAssertEqual(TakeNoteDraft.key(.command, 6, "z", inBox: true), .box)
    }

    func testSavedInTheTake() throws {
        let url = dir.appendingPathComponent("Test.ftc/media/REC_1.mov")
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data([0]).write(to: url)
        try Package.create(dir.appendingPathComponent("Test.ftc"))
        let take = take(url, 10, marks: [.cut(start: 1, end: 2, reason: .scrap, lines: nil)])
        try Edit.keep([], in: url, of: take)
        XCTAssertNil(try Edit.load(for: url).timeline, "nothing to save changes nothing")
        let notes = [said("one", at: 3), said("right at the end", at: 10), said("late", at: 40)]
        try Edit.keep(notes, in: url, of: take)
        try Edit.keep(notes, in: url, of: take)  // again, after a crash in the middle
        let t = try XCTUnwrap(try Edit.load(for: url).timeline)
        XCTAssertEqual(t.notes?.map(\.text), ["one", "right at the end", "late"])
        XCTAssertEqual(t.notes?.map(\.start), [3, 9.5, 9.5], "never past the end, where it would not show")
        XCTAssertEqual(t.cuts.count, 1, "the marks are still cuts")
        XCTAssertEqual(said("short", at: 0.4).inside(0.2).start, 0)
        var ends = said("ends", at: 4)
        ends.end = 20
        XCTAssertEqual(ends.inside(10).end, 10)
        // End now: at that moment, and never a note of no length.
        XCTAssertEqual(said("a", at: 4).ended(at: 7.5)?.end, 7.5)
        XCTAssertNil(said("a", at: 4).ended(at: 4))
        XCTAssertNil(said("a", at: 4).ended(at: 2))
        let late = said("a", at: 9.8).ended(at: 9.95)?.inside(10)
        XCTAssertEqual([late?.start, late?.end], [9.5, 9.95])
    }

    /// Added at the end: where it was said. Inside the take: where the new part starts.
    func testRecordedIntoATake() async throws {
        let first = try await movie("REC_1", seconds: 3), more = try await movie("REC_2", seconds: 2), insert = try await movie("REC_3", seconds: 2)
        try Package.create(dir.appendingPathComponent("Test.ftc"))
        let item = await TakeLibrary.item(first)
        try await EditorModel.record(.init(take: item, start: 0, kind: .more), with: more, marks: [], notes: [said("at the end", at: 1), said("ended", at: 0.5).ended(at: 1.5)!])
        XCTAssertEqual(try XCTUnwrap(Edit.load(for: first).timeline?.notes?.first).start, 4, accuracy: 0.1)
        try await EditorModel.record(.init(take: item, start: 2, kind: .insert), with: insert, marks: [], notes: [said("inside", at: 1), said("ended inside", at: 0.5).ended(at: 1.5)!])
        let t = try XCTUnwrap(try Edit.load(for: first).timeline)
        XCTAssertEqual(t.notes?.map(\.text), ["at the end", "ended", "inside", "ended inside"])
        XCTAssertEqual(try XCTUnwrap(t.notes?[1].end), 4.5, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(t.notes?[2]).start, 2, accuracy: 0.01)
        XCTAssertNil(t.notes?[2].end)
        XCTAssertEqual(try XCTUnwrap(t.notes?[3].end), 2.1, accuracy: 0.01, "with the part")
        XCTAssertNil(try Edit.load(for: insert).timeline?.notes, "once, in the take it went into")
    }

    /// The app went away in the middle of the take.
    func testFoundAgainAfterACrash() async throws {
        for stopped in [false, true] {
            let name = stopped ? "REC_B" : "REC_A", url = try await movie(name, seconds: 2)
            var facts = LiveFacts(movie: "", startedAt: Date(), camera: "Cam", mic: "Mic", codec: "hevc", fps: 30)
            facts.stopped = stopped
            try? Package.create(dir.appendingPathComponent("Test.ftc"))
            do {
                let note = try LiveNote(facts, movie: url, in: dir)
                note.change { $0.notes = [said("keep me", at: 1)] }
            }
            let found = await CutShort.find(in: dir)
            XCTAssertEqual(found.count, stopped ? 0 : 1)
            XCTAssertEqual(try Edit.load(for: url).timeline?.notes?.map(\.text), ["keep me"])
            found.forEach { $0.note.done() }
        }
        // One from before there were notes.
        let old = #"{"movie":"a.mov","startedAt":0,"camera":"","mic":"","codec":"hevc","fps":30,"mirrored":false,"ownCard":false,"stopped":false}"#
        XCTAssertNil(try JSONDecoder().decode(LiveFacts.self, from: Data(old.utf8)).notes)
    }

    // MARK: The box

    private func press(_ window: NSWindow, _ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags = []) throws {
        let event = try XCTUnwrap(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: 0, windowNumber: window.windowNumber, context: nil,
                                                        characters: characters, charactersIgnoringModifiers: characters, isARepeat: false, keyCode: code))
        if !NoteField.newLine(event) { window.sendEvent(event) }
    }

    /// Typed with real key events, in a window that is never shown.
    func testTyping() async throws {
        let size = CGSize(width: 1280, height: 720), v = CGRect(origin: .zero, size: size)
        for key in ["enter", "esc"] {
            let draft = TakeNoteDraft(.new(at: 0, x: 0.7, y: 0.4, beside: []))
            var kept = 0, dropped = 0
            let view = ZStack {
                LinearGradient(colors: [.teal, .orange], startPoint: .top, endPoint: .bottom)
                TakeNoteChip(note: said("Photo of the beach with the whole family", at: 0), v: v) {}
                TakeNoteBox(draft: draft, kits: .shared, v: v) { kept += 1 } drop: { dropped += 1 } end: {}
            }
            let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
            host.frame = v
            let window = NSWindow(contentRect: v, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            try await Task.sleep(for: .milliseconds(600))
            let editor = try XCTUnwrap(window.firstResponder as? NSTextView, "the box has the keyboard")
            for c in "xio" { try press(window, 7, String(c)) }
            XCTAssertEqual(editor.string, "xio")
            try press(window, 36, "\r", .option)
            try press(window, 7, "x")
            try press(window, 36, "\r", .shift)
            try press(window, 7, "y")
            try await Task.sleep(for: .milliseconds(200))
            XCTAssertEqual(draft.text, "xio\nx\ny")
            XCTAssertEqual([kept, dropped], [0, 0])
            if key == "enter", let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] {
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("take-note.png"))
            }
            if key == "enter" { try press(window, 36, "\r") } else { try press(window, 53, "\u{1b}") }
            try await Task.sleep(for: .milliseconds(200))
            if key == "enter" { XCTAssertGreaterThan(kept, 0); XCTAssertEqual(dropped, 0) } else { XCTAssertEqual(dropped, 1) }
            window.contentView = nil
        }
    }

    /// Real clicks: the strip leaves the box open, End now ends, and a click anywhere else keeps the note.
    func testClicks() async throws {
        let size = CGSize(width: 1280, height: 720), v = CGRect(origin: .zero, size: size)
        let draft = TakeNoteDraft(.new(at: 0, x: 0.7, y: 0.4, beside: []))
        draft.text = "Logo"
        var kept = 0, ended = 0, chip = 0
        let view = ZStack {
            Color.gray
            TakeNoteChip(note: said("Photo", at: 0), v: v) { chip += 1 }
            TakeNoteBox(draft: draft, kits: .shared, v: v) { kept += 1 } drop: {} end: { ended += 1 }
        }
        let host = FirstMouse(rootView: view.frame(width: size.width, height: size.height))
        host.frame = v
        let window = NSWindow(contentRect: v, styleMask: [.borderless], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        window.alphaValue = 0
        window.setFrameOrigin(NSPoint(x: -20000, y: -20000))
        window.orderFrontRegardless()
        defer { window.close() }
        try await Task.sleep(for: .milliseconds(600))
        func click(_ x: CGFloat, _ y: CGFloat) async throws {
            for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                let event = try XCTUnwrap(NSEvent.mouseEvent(with: type, location: CGPoint(x: x, y: size.height - y), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
                NSApp.sendEvent(event)
                try await Task.sleep(for: .milliseconds(80))
            }
        }
        try await click(652, 366)
        XCTAssertEqual(draft.note.placement, .full)
        try await click(757, 346)
        XCTAssertEqual(draft.note.tag, .logo)
        XCTAssertEqual([kept, ended, chip], [0, 0, 0], "still open")
        try await click(922, 366)
        XCTAssertEqual([kept, ended, chip], [0, 1, 0])
        try await click(230, 85)
        XCTAssertEqual([ended, chip], [1, 1])
        XCTAssertGreaterThan(kept, 0, "clicked away")
    }

    /// The strip under a note has End here, in a big picture and in a small one.
    func testEndHereInTheEditor() async throws {
        let url = try await movie("REC_1", seconds: 4)
        try Package.create(dir.appendingPathComponent("Test.ftc"))
        let edit = EditorModel(await TakeLibrary.item(url))
        defer { edit.close() }
        try await Task.sleep(for: .seconds(2))
        edit.seek(1)
        edit.addNote(x: 0.5, y: 0.4)
        edit.finishNote("Photo of my dog")
        let id = try XCTUnwrap(edit.selectedNote?.id)
        XCTAssertFalse(edit.canEndNoteHere(id), "dimmed at its start")
        edit.seek(3)
        XCTAssertTrue(edit.canEndNoteHere(id))
        for size in [CGSize(width: 960, height: 540), CGSize(width: 400, height: 225)] {
            let host = NSHostingView(rootView: NoteLayer(edit: edit).background(Color(white: 0.3)).frame(width: size.width, height: size.height).environment(\.colorScheme, .dark))
            host.frame = CGRect(origin: .zero, size: size)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.contentView = host
            try await Task.sleep(for: .milliseconds(400))
            if let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] {
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("end-here-\(Int(size.width)).png"))
            }
            window.contentView = nil
        }
        edit.endNoteHere(id)
        XCTAssertEqual(try XCTUnwrap(edit.note(id)?.end), 3, accuracy: 0.05)
        edit.undo()
        XCTAssertNil(edit.note(id)?.end, "one step")
    }
}
