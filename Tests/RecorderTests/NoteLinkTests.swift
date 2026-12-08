import AppKit
import AVFoundation
import XCTest
@testable import Agents
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render

/// A note's link and placement, the shortest note, and the pictures in a finished video's folder.
final class NoteLinkTests: XCTestCase {
    private let fm = FileManager.default
    private var root = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDown() { try? fm.removeItem(at: root) }

    // MARK: Saved

    func testSavedKeysAreLeftOutWhenNone() throws {
        let plain = Note("Hello", tag: .logo, start: 1, end: 2, x: 0.1, y: 0.2)
        let json = String(decoding: try JSONEncoder().encode(plain), as: UTF8.self)
        XCTAssertFalse(json.contains("link") || json.contains("placement"), json)
        var full = plain
        full.link = "https://example.com/story"
        full.placement = .beside
        let back = try JSONDecoder().decode(Note.self, from: JSONEncoder().encode(full))
        XCTAssertEqual(back, full)
        XCTAssertEqual(back.placement, .beside)
        // An older file: no keys. A newer one with a placement this version doesn't know: none, and the rest is kept.
        let older = try JSONDecoder().decode(Note.self, from: Data(json.utf8))
        XCTAssertNil(older.link)
        XCTAssertNil(older.placement)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(full)) as? [String: Any])
        object["placement"] = "floating"
        object["link"] = ""
        let newer = try JSONDecoder().decode(Note.self, from: JSONSerialization.data(withJSONObject: object))
        XCTAssertNil(newer.placement)
        XCTAssertNil(newer.link, "An empty link is none")
        XCTAssertEqual(newer.text, "Hello")
        // The take's file keeps both.
        var t = Timeline()
        t.addNote(full)
        let movie = root.appendingPathComponent("a.mov")
        try Data().write(to: movie)
        try Edit(timeline: t).save(for: movie)
        XCTAssertEqual(try Edit.load(for: movie).timeline?.notes?.first, full)
    }

    func testWebAddress() {
        XCTAssertEqual(Note.web("https://example.com/a?b=1"), "https://example.com/a?b=1")
        XCTAssertEqual(Note.web("  example.com/story "), "https://example.com/story")
        XCTAssertEqual(Note.web("http://news.example.org"), "http://news.example.org")
        for bad in ["", "   ", "hello", "two words.com", "ftp://example.com", "javascript:alert(1)", "file:///etc/passwd", "https://", "https://nodots"] {
            XCTAssertNil(Note.web(bad), bad)
        }
    }

    // MARK: Shortest note

    func testKitMinimum() throws {
        XCTAssertEqual(NoteKit.standard.minimumNoteLength, 2)
        XCTAssertEqual(NoteKit.standard.minimumText, "2 s")
        // Settings saved before it was there.
        let old = #"{"tags":[{"id":"photo","name":"Photo","meaning":"Put a photo here.","color":"008089","symbol":"photo"}],"retired":[]}"#
        let kit = try JSONDecoder().decode(NoteKit.self, from: Data(old.utf8))
        XCTAssertEqual(kit.minimumNoteLength, 2)
        XCTAssertEqual(kit.tags.map(\.id), ["photo"])
        let bare = try JSONDecoder().decode(NoteKit.self, from: Data(#"{"tags":[]}"#.utf8))
        XCTAssertEqual(bare.minimumNoteLength, 2)
        // The default is left out, so what is saved stays as it was.
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(NoteKit.standard), as: UTF8.self).contains("minimumNoteLength"))
        var set = NoteKit.standard
        set.minimumNoteLength = 3.5
        XCTAssertEqual(try JSONDecoder().decode(NoteKit.self, from: JSONEncoder().encode(set)).minimumNoteLength, 3.5)
        XCTAssertEqual(set.minimumText, "3.5 s")
        // In the app's settings, and only the person's own suite.
        let name = "test-minimum-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        set.save(to: defaults)
        XCTAssertEqual(NoteKit.load(defaults).minimumNoteLength, 3.5)
        NoteKit.standard.save(to: defaults)
        XCTAssertNil(defaults.data(forKey: NoteKit.defaults), "Standard again leaves nothing saved")
        // Nonsense is held to what makes sense.
        for (given, want) in [("-4", 0.0), ("999", 10.0)] {
            let k = try JSONDecoder().decode(NoteKit.self, from: Data(#"{"tags":[],"minimumNoteLength":\#(given)}"#.utf8))
            XCTAssertEqual(k.minimumNoteLength, want)
        }
    }

    func testExportsExtendShortNotes() {
        var t = Timeline()
        _ = t.addCut(4, 6, why: "Cut", in: 10)
        t.addNote(Note("short", start: 1, end: 1.4, x: 0, y: 0))
        t.addNote(Note("long enough", start: 1.2, end: 3.8, x: 0, y: 0))
        t.addNote(Note("near the end", start: 9.5, end: 9.7, x: 0, y: 0))
        t.addNote(Note("open", start: 7, x: 0, y: 0))
        t.addNote(Note("in the cut", start: 4.5, end: 4.8, x: 0, y: 0))
        let saved = t.notes
        let none = t.placedNotes(in: 10), kept = t.placedNotes(in: 10, minimum: 2)
        XCTAssertEqual(none.map(\.note.text), ["short", "long enough", "open", "near the end"], "the one inside the cut is left out")
        for (got, want) in zip(none.map(\.end), [1.4, 3.8, 8, 7.7]) { XCTAssertEqual(got, want, accuracy: 1e-9, "no minimum, as before") }
        XCTAssertEqual(kept.map(\.start), none.map(\.start), "starts never move")
        XCTAssertEqual(kept[0].end, 3, accuracy: 1e-9, "1 s start plus 2 s")
        XCTAssertEqual(kept[1].end, none[1].end, "already long enough")
        XCTAssertEqual(kept[2].end, none[2].end, "until the end of the take stays that")
        // 9.5 to 9.7 in the take is 7.5 to 7.7 in the video, which is 8 seconds long: 2 s would pass the end.
        XCTAssertEqual(kept[3].end, 8, accuracy: 1e-9, "never past the video's end")
        XCTAssertEqual(t.notes, saved, "the saved notes are not changed")
        XCTAssertEqual(t.placedNotes(in: 10, minimum: 0).map(\.end), none.map(\.end))
    }

    func testBarHint() {
        let n = Note("x", start: 1, end: 1.5, x: 0, y: 0)
        XCTAssertTrue(n.isShort(2, length: 10))
        XCTAssertEqual(n.exportedEnd(2, length: 10), 3)
        XCTAssertEqual(n.exportedEnd(2, length: 2.2), 2.2, "not past the take")
        XCTAssertFalse(n.isShort(0, length: 10), "off")
        XCTAssertFalse(Note("x", start: 1, x: 0, y: 0).isShort(2, length: 10), "no end")
        XCTAssertFalse(Note("x", start: 1, end: 3, x: 0, y: 0).isShort(2, length: 10))
    }

    // MARK: What the exports say

    private func sample() -> [(note: Note, start: Double, end: Double)] {
        var a = Note("Article about the trip", tag: .screenshot, start: 1, end: 3, x: 0.1, y: 0.1, width: 0.4, height: 0.2)
        a.link = "https://example.com/trip"
        a.placement = .full
        var b = Note("Me at the lake", tag: .photo, start: 4, end: 6, x: 0.5, y: 0.5)
        b.placement = .on
        let c = Note("Leave it to you", start: 7, end: 8, x: 0.2, y: 0.7)
        return [(a, 1.0, 3.0), (b, 4.0, 6.0), (c, 7.0, 8.0)]
    }

    func testNotesJsonAndShotListSayPlacementAndLink() throws {
        let notes = sample()
        let list = RawPackage.noteList(take: "REC_1", notes, stills: [1, 3])
        XCTAssertEqual(list.notes.map(\.number), [1, 2, 3])
        XCTAssertEqual(list.notes.map(\.placement), ["Full screen", "On me", "You decide"])
        XCTAssertEqual(list.notes.map(\.link), ["https://example.com/trip", nil, nil])
        XCTAssertEqual(list.notes.map(\.still), ["stills/note-01.png", nil, "stills/note-03.png"])
        XCTAssertEqual(list.placements.map(\.id), ["full", "on", "none"])
        XCTAssertEqual(list.placements.first?.meaning, "The picture fills the whole screen for a moment.")
        let json = String(decoding: try JSONEncoder().encode(list), as: UTF8.self)
        XCTAssertFalse(json.contains("\"link\":null") || json.contains("\"still\":null"), "left out, not null")
        // Notes that chose nothing say You decide in each row, and have no list of placements.
        let plain = RawPackage.noteList(take: "REC_1", [(Note("x", start: 1, x: 0, y: 0), 1, 2)])
        XCTAssertEqual(plain.placements.count, 0)
        XCTAssertEqual(plain.notes.first?.placement, "You decide")

        let shots = RawPackage.shotList(title: "Me", notes)
        XCTAssertTrue(shots.contains("| # | From | To | Tag | Placement | Link | Note |"), shots)
        XCTAssertFalse(shots.contains("Still"), "A shot list beside a video has no pictures")
        XCTAssertTrue(shots.contains("| 1 | 0:01.0 | 0:03.0 | Screenshot | Full screen | https://example.com/trip | Article about the trip |"), shots)
        XCTAssertTrue(shots.contains("| 3 | 0:07.0 | 0:08.0 |  | You decide |  | Leave it to you |"), shots)
        XCTAssertTrue(shots.contains("- On me: The picture sits on top of me, small, like a sticker."), shots)

        let md = try XCTUnwrap(FinishedPackage.notesText(title: "Me", notes, stills: [1]))
        XCTAssertTrue(md.contains("| # | From | To | Tag | Placement | Link | Still | Note | Where on the picture |"), md)
        XCTAssertTrue(md.contains("| 1 | 0:01.0 | 0:03.0 | Screenshot | Full screen | https://example.com/trip | stills/note-01.png | Article about the trip |"), md)
        XCTAssertTrue(md.contains("| 2 | 0:04.0 | 0:06.0 | Photo | On me |  |  | Me at the lake |"), md)
        let noPlace = md.replacingOccurrences(of: "\n- ", with: "\n").lowercased()
        XCTAssertFalse(noPlace.contains(";") || md.contains("\u{2014}") || md.contains("\u{2013}"))
    }

    func testReuseIgnoresWhichStillsWereMade() {
        let notes = sample()
        let all = FinishedPackage.notesText(title: "Me", notes, stills: [1, 2, 3]), some = FinishedPackage.notesText(title: "Me", notes, stills: [2]), none = FinishedPackage.notesText(title: "Me", notes)
        XCTAssertNotEqual(all, none)
        XCTAssertTrue(Handoff.sameNotes(all, some))
        XCTAssertTrue(Handoff.sameNotes(none, all))
        XCTAssertTrue(Handoff.sameNotes(nil, nil))
        XCTAssertFalse(Handoff.sameNotes(all, nil))
        var changed = notes
        changed[1].note.link = "https://example.com/other"
        XCTAssertFalse(Handoff.sameNotes(all, FinishedPackage.notesText(title: "Me", changed, stills: [1, 2, 3])), "a link changed")
        changed = sample()
        changed[0].note.placement = .beside
        XCTAssertFalse(Handoff.sameNotes(all, FinishedPackage.notesText(title: "Me", changed, stills: [1])), "a placement changed")
        changed = sample()
        changed[2].end = 9
        XCTAssertFalse(Handoff.sameNotes(all, FinishedPackage.notesText(title: "Me", changed, stills: [1])), "the shortest note changed, so an end did")
    }

    // MARK: Stills

    private func movie(_ url: URL, seconds: Double = 2) async throws {
        var out: CVPixelBuffer?
        CVPixelBufferCreate(nil, 320, 180, kCVPixelFormatType_32BGRA, [kCVPixelBufferIOSurfacePropertiesKey: [:]] as CFDictionary, &out)
        let w = ScreenWriter(url: url)
        for i in 0..<Int(seconds * 30) {
            w.append(out!, at: CMTime(seconds: Double(i) / 30, preferredTimescale: 600))
            try await Task.sleep(for: .milliseconds(2))
        }
        let problem: String? = await withCheckedContinuation { c in w.finish(at: seconds) { c.resume(returning: $0) } }
        XCTAssertNil(problem)
    }

    private func package(_ notes: [(note: Note, start: Double, end: Double)]) -> FinishedPackage {
        FinishedPackage(name: "REC_1", title: "My video", timeline: Timeline(), pieces: Timeline().pieces(in: 2), words: nil, notes: notes)
    }

    func testStillsAreMadeFromTheFinishedVideoAndNamedInOrder() async throws {
        let video = root.appendingPathComponent("v.mp4")
        try await movie(video)
        // The third starts past the end of the video, so its frame is the last one. A fourth has a box that fills the frame.
        let notes = [(Note("A", tag: .logo, start: 0.2, end: 1, x: 0.1, y: 0.1, width: 0.3, height: 0.2), 0.2, 1.0), (Note("B", start: 1, end: 2, x: 0.5, y: 0.5, width: 0.4, height: 0.4), 1.0, 2.0),
                     (Note("C", start: 9, end: 10, x: 0, y: 0, width: 1, height: 1), 9.0, 10.0)] as [(note: Note, start: Double, end: Double)]
        let p = package(notes)
        let folder = root.appendingPathComponent("stills")
        let made = await p.makeStills(of: video, into: folder)
        XCTAssertEqual(made, [1, 2, 3])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: folder.path).sorted(), ["note-01.png", "note-02.png", "note-03.png"])
        let data = try Data(contentsOf: folder.appendingPathComponent("note-01.png"))
        XCTAssertEqual(Array(data.prefix(4)), [0x89, 0x50, 0x4E, 0x47], "A PNG")
        let image = try XCTUnwrap(NSImage(data: data)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        XCTAssertEqual([image.width, image.height], [320, 180])
        // The box is drawn: the pixel on its edge is not the picture's own color.
        func pixel(_ x: Int, _ y: Int) -> [UInt8] {
            var px = [UInt8](repeating: 0, count: 4)
            let c = CGContext(data: &px, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
            c.draw(image, in: CGRect(x: -x, y: -(image.height - 1 - y), width: image.width, height: image.height))
            return px
        }
        XCTAssertNotEqual(pixel(32, 36), pixel(200, 120), "On the box's left edge, and away from it")
        XCTAssertNotEqual(pixel(80, 18), pixel(200, 120), "On its top edge")
        XCTAssertEqual(pixel(80, 36), pixel(200, 120), "Inside the box the picture is as it was")
    }

    func testFinishNamesOnlyTheStillsThatAreThere() throws {
        let place = root.appendingPathComponent("out")
        try fm.createDirectory(at: place, withIntermediateDirectories: true)
        let notes = sample()
        let p = package(notes)
        func work(_ stills: [Int]) throws -> URL {
            let w = try FinishedPackage.makeWork(in: place)
            try Data("video".utf8).write(to: w.appendingPathComponent("REC_1_edit_v1.mp4"))
            if !stills.isEmpty { try fm.createDirectory(at: w.appendingPathComponent("stills"), withIntermediateDirectories: true) }
            for n in stills { try Data("png".utf8).write(to: w.appendingPathComponent(RawPackage.stillPath(n))) }
            return w
        }
        let some = try p.finish(work([1, 3]), in: place)
        let md = try String(contentsOf: some.appendingPathComponent("notes.md"), encoding: .utf8)
        XCTAssertTrue(md.contains("stills/note-01.png") && md.contains("stills/note-03.png") && !md.contains("stills/note-02.png"), md)
        let list = try JSONDecoder().decode(RawPackage.NoteList.self, from: Data(contentsOf: some.appendingPathComponent("notes.json")))
        XCTAssertEqual(list.notes.map(\.still), ["stills/note-01.png", nil, "stills/note-03.png"])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: some.appendingPathComponent("stills").path).sorted(), ["note-01.png", "note-03.png"])
        // None could be made: no folder, no names, and the video and notes are still there.
        let none = try p.finish(work([]), in: place)
        XCTAssertFalse(fm.fileExists(atPath: none.appendingPathComponent("stills").path))
        XCTAssertFalse(try String(contentsOf: none.appendingPathComponent("notes.md"), encoding: .utf8).contains("stills/note-"))
        XCTAssertTrue(fm.fileExists(atPath: none.appendingPathComponent("REC_1_edit_v1.mp4").path))
        // An empty stills folder that was left is taken away.
        let empty = try work([])
        try fm.createDirectory(at: empty.appendingPathComponent("stills"), withIntermediateDirectories: true)
        let third = try p.finish(empty, in: place)
        XCTAssertFalse(fm.fileExists(atPath: third.appendingPathComponent("stills").path))
        // Reuse: the first folder has what the take has now, whichever stills it got.
        let document = root.appendingPathComponent("REC_1.json")
        try Data().write(to: document)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -50)], ofItemAtPath: document.path)
        XCTAssertNotNil(Handoff.latestFinished("REC_1", in: place, after: document, notes: p.notesFile, transcript: false))
        var other = sample()
        other[1].note.link = "https://example.com/new"
        XCTAssertNil(Handoff.latestFinished("REC_1", in: place, after: document, notes: package(other).notesFile, transcript: false))
    }

    func testAStillThatFailsIsSkipped() async {
        // Not a video at all: nothing is made, and nothing throws.
        let video = root.appendingPathComponent("bad.mp4")
        try? Data("not a video".utf8).write(to: video)
        let made = await package(sample()).makeStills(of: video, into: root.appendingPathComponent("s"))
        XCTAssertEqual(made, [])
        let missing = await package(sample()).makeStills(of: root.appendingPathComponent("nope.mp4"), into: root.appendingPathComponent("s2"))
        XCTAssertEqual(missing, [])
        let none = await package([]).makeStills(of: video, into: root.appendingPathComponent("s3"))
        XCTAssertEqual(none, [])
        XCTAssertFalse(fm.fileExists(atPath: root.appendingPathComponent("s3").path))
    }

    func testCancellingStopsTheStills() async throws {
        let video = root.appendingPathComponent("v.mp4")
        try await movie(video)
        let notes = (0..<40).map { (note: Note("N\($0)", start: Double($0) / 25, end: 2, x: 0.1, y: 0.1), start: Double($0) / 25, end: 2.0) }
        let p = package(notes)
        let folder = root.appendingPathComponent("stills")
        let job = Task { await p.makeStills(of: video, into: folder) }
        job.cancel()
        let made = await job.value
        XCTAssertLessThan(made.count, 40, "Cancelled before it was done")
    }

    @MainActor
    func testJobRunsTheStepAndCancelDropsIt() async throws {
        // The export job waits for the step after the video, and a cancel while it runs ends it as cancelled.
        let video = root.appendingPathComponent("v.mov")
        try await movie(video, seconds: 1)
        let session = try XCTUnwrap(AVAssetExportSession(asset: AVURLAsset(url: video), presetName: AVAssetExportPresetPassthrough))
        session.outputURL = root.appendingPathComponent("out.mov")
        session.outputFileType = .mov
        let job = ExportJob(session, name: "REC_1")
        var ran = false
        job.afterwards = { _ in ran = true; try? await Task.sleep(for: .seconds(30)) }
        let ended = expectation(description: "ended")
        job.onEnd = { ended.fulfill() }
        try await Task.sleep(for: .seconds(1.5))
        XCTAssertTrue(job.running, "Still working while the step runs")
        job.cancel()
        await fulfillment(of: [ended], timeout: 10)
        XCTAssertTrue(ran)
        XCTAssertNil(job.done)
        XCTAssertEqual(job.problem, "Export cancelled.")
    }

    func testPromptSaysStillsAreThere() throws {
        let folder = root.appendingPathComponent("REC_1_for-claude_v1")
        try fm.createDirectory(at: folder.appendingPathComponent("stills"), withIntermediateDirectories: true)
        try Data().write(to: folder.appendingPathComponent("REC_1_edit_v1.mp4"))
        try Data("| 1 | 0:01.0 | 0:02.0 | Logo | You decide | https://example.com/a | stills/note-01.png | x | top |".utf8).write(to: folder.appendingPathComponent("notes.md"))
        let text = Handoff.finishedPrompt(title: "My video", folder: folder)
        XCTAssertTrue(text.contains("A picture of this video at the start of each note, with the note's box outlined: \(folder.path)/stills/ (note-01.png and so on"), text)
        XCTAssertTrue(text.contains("Where a note has a link, that is the article or photo to show."), text)
        XCTAssertTrue(text.contains("Add what my notes ask for."))
        // Without them, or without notes, the old words.
        try fm.removeItem(at: folder.appendingPathComponent("stills"))
        XCTAssertFalse(Handoff.finishedPrompt(title: "My video", folder: folder).contains("A picture of this video"))
        try fm.removeItem(at: folder.appendingPathComponent("notes.md"))
        XCTAssertFalse(Handoff.finishedPrompt(title: "My video", folder: folder).contains("link"))
    }

    // MARK: Agents

    private func serverAndTake() throws -> (AgentServer, String, URL) {
        let takes = root.appendingPathComponent("takes"), project = takes.appendingPathComponent("Trip.ftc")
        try fm.createDirectory(at: takes, withIntermediateDirectories: true)
        try Package.create(project)
        let movie = project.appendingPathComponent("media/REC_\(UUID().uuidString).mov")
        try Data().write(to: movie)
        try Edit().save(for: movie)
        let folder = root.appendingPathComponent("in")
        return (AgentServer(library: { AgentLibrary(root: takes) }, folder: folder, mayCut: { true }, patience: 0), AgentLibrary.id(movie), movie)
    }

    private func call(_ s: AgentServer, _ tool: String, _ given: [String: Any]) async throws -> (text: String, wrong: Bool) {
        let line = String(decoding: try JSONSerialization.data(withJSONObject: ["jsonrpc": "2.0", "id": 1, "method": "tools/call", "params": ["name": tool, "arguments": given]]), as: UTF8.self)
        let answer = await s.answer(line)
        let all = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(try XCTUnwrap(answer).utf8)) as? [String: Any])
        let result = try XCTUnwrap(all["result"] as? [String: Any])
        return (try XCTUnwrap((result["content"] as? [[String: Any]])?.first?["text"] as? String), result["isError"] as? Bool ?? false)
    }

    func testAgentToolsCarryLinkAndPlacement() async throws {
        let (server, id, movie) = try serverAndTake()
        for bad: [String: Any] in [["link": "not a link"], ["link": "ftp://example.com/a"], ["placement": "floating"]] {
            let r = try await call(server, "add_note", ["take": id, "text": "Hi", "start": 1].merging(bad) { $1 })
            XCTAssertTrue(r.wrong, "\(bad)")
        }
        XCTAssertEqual(AgentNote.waiting(in: root.appendingPathComponent("in")).count, 0)
        let ok = try await call(server, "add_note", ["take": id, "text": "Article", "start": 2, "end": 4, "link": "example.com/story", "placement": "beside"])
        XCTAssertFalse(ok.wrong, ok.text)
        let note = try XCTUnwrap(AgentNote.waiting(in: root.appendingPathComponent("in")).first?.note)
        XCTAssertEqual(note.notes?.first?.link, "https://example.com/story")
        XCTAssertEqual(note.notes?.first?.placement, .beside)
        var t = Timeline()
        XCTAssertEqual(note.put(in: &t, length: 10, cut: true), 1)
        // A link that got in some other way is cleaned too.
        let sneaky = AgentNote(take: id, from: "x", apply: true, notes: [{ var n = Note("Other", start: 5, x: 0, y: 0); n.link = "javascript:alert(1)"; return n }()])
        XCTAssertEqual(sneaky.put(in: &t, length: 10, cut: true), 1)
        XCTAssertNil(t.notes?.last?.link)
        var edit = try Edit.load(for: movie)
        edit.timeline = t
        try edit.save(for: movie)
        let read = try await call(server, "get_notes", ["take": id])
        XCTAssertTrue(read.text.contains("\"link\" : \"https:\\/\\/example.com\\/story\"") || read.text.contains("\"link\" : \"https://example.com/story\""), read.text)
        XCTAssertTrue(read.text.contains("\"placement\" : \"beside\""), read.text)
        // The tool lists say what each placement means.
        let answer = await server.answer(#"{"jsonrpc":"2.0","id":1,"method":"tools/list"}"#)
        let list = try XCTUnwrap(answer)
        XCTAssertTrue(list.contains("Beside me") && list.contains("Full screen") && list.contains("link"))
    }
}
