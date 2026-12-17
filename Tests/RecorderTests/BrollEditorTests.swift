import AppKit
@testable import Document
@testable import Editing
@testable import Interop
@testable import Jobs
@testable import Recorder
import SwiftUI
@testable import Transcription
import XCTest

/// Covering a sentence in the editor, what a job is asked, and pictures of the panel. Nothing here starts a job that costs money.
@MainActor
final class BrollEditorTests: XCTestCase {
    private var dir: URL!

    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("broll-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }

    private var made = 0

    /// A new take each time, so one test can open several.
    private func open(wide: Bool = false) async throws -> EditorModel {
        made += 1
        let movie = try await DrawnTakes.make(dir, made, title: "The wrong first camera", wide: wide)
        let cache = Transcript.cache(for: movie.deletingPathExtension().appendingPathExtension("WAV"))
        addTeardownBlock { try? FileManager.default.removeItem(at: cache) }
        let item = await TakeLibrary.item(movie), e = EditorModel(item)
        for _ in 0..<200 where !e.ready { try await Task.sleep(for: .milliseconds(50)) }
        for _ in 0..<60 { if case .ready = e.words { break }; try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertFalse(e.said.isEmpty)
        return e
    }

    private let road = Cover(.library("clip-1"), name: "Dirt road", length: 60)

    func testCoverIsOneUndoAndCanBeSwapped() async throws {
        let e = try await open()
        defer { e.close() }
        var told: [String] = []
        e.onSay = { told.append($0) }
        let i = try XCTUnwrap(e.said.firstIndex { $0.text == "nobody" })
        e.cover(road, word: i)
        let l = try XCTUnwrap(e.timeline.layers?.first)
        XCTAssertEqual(l.clip, "clip-1")
        XCTAssertEqual(l.start, try XCTUnwrap(e.said.first { $0.text == "That's" }).start, accuracy: 0.001)
        XCTAssertEqual(l.end, try XCTUnwrap(e.said.first { $0.text == "you." }).end, accuracy: 0.001, "the whole sentence")
        XCTAssertNil(e.selection, "the panel stays for the next one")
        XCTAssertTrue(told.last?.contains("Dirt road covers") == true)
        XCTAssertEqual(try Edit.load(for: e.take.movie).timeline?.libraryClips, ["clip-1"], "saved")

        e.selectLayer(l.id)
        e.wordPick = 0..<2
        e.swapClip()
        XCTAssertEqual(e.coverPlace, .swap(l), "not the words that were selected before")
        e.cover(Cover(.library("clip-2"), name: "Barn", length: 1.5))
        XCTAssertEqual(e.timeline.layers?.map(\.clip), ["clip-2"])
        XCTAssertTrue(told.last?.contains("only the first part") == true)
        XCTAssertEqual(e.undo(), "Swap B-roll")
        XCTAssertEqual(e.timeline.layers?.map(\.clip), ["clip-1"])
        XCTAssertEqual(e.undo(), "Add B-roll")
        XCTAssertTrue((e.timeline.layers ?? []).isEmpty)
    }

    /// Clicking another word while the library is open chooses that sentence, not the clip that was selected.
    func testAClickedWordIsTheNextPlace() async throws {
        let e = try await open()
        defer { e.close() }
        e.cover(road, word: 5)
        e.selectLayer(try XCTUnwrap(e.timeline.layers?.first).id)
        e.aim()
        XCTAssertNotNil(e.selectedLayer, "the library isn't open")
        e.swapClip()
        e.aim()
        XCTAssertNil(e.selectedLayer)
        XCTAssertEqual(e.inspector, .footage)
    }

    func testThePickedWordsComeFirst() async throws {
        let e = try await open()
        defer { e.close() }
        e.wordPick = 3..<6
        guard case let .over(r, words) = e.coverPlace else { return XCTFail("the picked words") }
        XCTAssertEqual(r, .init(start: e.said[3].start, end: e.said[5].end))
        XCTAssertEqual(words, "the first camera")
        e.cutPick()
        e.wordPick = 3..<6
        guard case .nowhere = e.coverPlace else { return XCTFail("they are cut") }
        e.cover(road)
        XCTAssertTrue((e.timeline.layers ?? []).isEmpty, "nothing was laid")
    }

    func testTheSameClipTwiceIsOneEntry() async throws {
        let e = try await open()
        defer { e.close() }
        e.cover(road, word: 5)
        e.cover(road, word: e.said.count - 2)
        XCTAssertEqual(e.usedClips.map(\.layers.count), [2])
        XCTAssertEqual(e.usedClips.map(\.name), ["Dirt road"])
    }

    /// Only a clip that left the panel can be dropped, and only on words that play.
    func testADropOnAWord() async throws {
        let e = try await open()
        defer { e.close() }
        let text = TranscriptText.Coordinator(), view = WordsView(frame: .init(x: 0, y: 0, width: 400, height: 400))
        text.view = view
        text.storage = view.textStorage
        text.update(e, e.said, 16)
        XCTAssertFalse(text.carried("Dirt road", over: 10), "nothing was picked up")
        e.laying.carried = road
        XCTAssertFalse(text.carried("other text", over: 10))
        XCTAssertTrue(text.carried("Dirt road", over: 10))
        XCTAssertFalse(text.dropped("other text", on: 10))
        XCTAssertTrue(text.dropped("Dirt road", on: 10))
        XCTAssertEqual(e.timeline.libraryClips, ["clip-1"])
        XCTAssertNil(e.laying.carried)
        XCTAssertFalse(text.dropped("Dirt road", on: 10), "once")
    }

    // MARK: What a job is asked

    func testTheClipJobSaysWhatWhereAndHowLong() {
        let s = AppModel.clipSentence(" Hands planting tomatoes ", seconds: 5, shape: "9:16", place: "over 12.3 to 17.1 seconds in the recording")
        for part in ["Hands planting tomatoes\n", "5 seconds", "9:16", "12.3 to 17.1", "already"] { XCTAssertTrue(s.contains(part), part) }
        XCTAssertEqual(MakeClip.seconds(.over(.init(start: 1, end: 5.2), ""), 3...15), 5)
        XCTAssertEqual(MakeClip.seconds(.over(.init(start: 1, end: 2), ""), 3...15), 3)
        XCTAssertEqual(MakeClip.seconds(.over(.init(start: 1, end: 60), ""), 3...15), 15)
    }

    // MARK: Pictures

    /// Pictures of the panel when BROLL_UI names a folder. Never on the screen.
    func testShots() async throws {
        guard let out = ProcessInfo.processInfo.environment["BROLL_UI"] else { throw XCTSkip("no BROLL_UI") }
        _ = NSApplication.shared
        let model = AppModel.shared, kept = model.footageRoom
        let library = LibraryModel(find: { FakeFootage.made() }, old: { [] }, patience: 5)
        library.reload()
        await library.settle()
        model.footageRoom = library
        UserDefaults.standard.set("transcript", forKey: "editTab")
        defer { UserDefaults.standard.removeObject(forKey: "editTab"); model.edit = nil; model.room = .record; model.footageRoom = kept }
        for (name, wide, size) in [("tall", false, CGSize(width: 1440, height: 900)), ("wide", true, CGSize(width: 1440, height: 900)), ("small", false, Fit.smallest), ("small-wide", true, Fit.smallest)] {
            let e = try await open(wide: wide)
            e.cover(road, word: 12)
            e.inspector = .footage
            model.edit = e
            model.room = .cutting
            try await shoot(MainView(model: model, prompter: model.prompter).environment(\.fit, Fit.of(size)), size, "\(out)/broll-\(name).png")
            if name == "tall" {
                let panel = CGSize(width: 320, height: 620)
                for (what, tab, making) in [("mine", FootagePanel.Tab.mine, false), ("making", .all, true), ("tip", .all, false)] {
                    let view = FootagePanel(model: model, edit: e, library: library, jobs: model.jobs, tab: tab, making: making, tipping: what == "tip").padding(14).buttonStyle(.pill).background(Color(hex: 0x2b4a63))
                    try await shoot(view, panel, "\(out)/broll-\(what).png")
                }
            }
            if name == "tall" {
                e.cover(Cover(.library("z"), name: "Old harvest", length: 7), word: 2)
                for (what, archive) in [("archive", true), ("archive-out", false)] {
                    let l = LibraryModel(find: { FakeFootage.archived(library: archive, archive: archive) }, old: { [] }, patience: 5)
                    l.reload()
                    await l.settle()
                    for tab in [FootagePanel.Tab.all, .mine] {
                        let view = FootagePanel(model: model, edit: e, library: l, jobs: model.jobs, tab: tab).padding(14).buttonStyle(.pill).background(Color(hex: 0x2b4a63))
                        try await shoot(view, CGSize(width: 320, height: 620), "\(out)/broll-\(what)-\(tab).png")
                    }
                }
            }
            model.edit = nil
            e.close()
        }
    }

    private func shoot(_ view: some View, _ size: CGSize, _ path: String) async throws {
        let host = NSHostingView(rootView: view.frame(width: size.width, height: size.height).foregroundStyle(.white).preferredColorScheme(.dark))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        host.layoutSubtreeIfNeeded()
        try await Task.sleep(for: .seconds(1))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
        window.close()
    }
}
