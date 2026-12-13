import SwiftUI
import XCTest
@testable import Assist
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render
@testable import Transcription

final class TakeSessionTests: XCTestCase {
    private func session(script: Bool = false, line: Int = 0, muted: Bool = false) -> TakeSession {
        TakeSession(
            info: .init(
                startedAt: Date(timeIntervalSince1970: 1_796_000_000), movieFile: "REC_1.mov", wavFile: "REC_1.WAV",
                width: 3840, height: 2160, fps: 30, codec: "hevc", droppedFrames: 0,
                camera: "OsmoPocket3", mic: "DJI Mic 2", sampleRate: 48000),
            script: script ? .init(path: "/tmp/s.md", title: "S", lines: (0..<20).map { "line \($0)" }) : nil,
            line: line, muted: muted)
    }

    /// Levels every 50 ms. Quiet inside `quiet`, speech elsewhere.
    private func feed(_ s: TakeSession, to end: Double, quiet: [ClosedRange<Double>]) {
        for i in 0..<Int(end * 20) {
            let t = Double(i) / 20
            s.addLevel(quiet.contains { $0.contains(t) } ? -60 : -20, at: t)
        }
    }

    private func cutStart(_ s: TakeSession) -> Double? {
        if case let .cut(start, _, _, _)? = s.marks.last { return start }
        return nil
    }

    func testSegmentsAcrossPause() {
        let s = session()
        s.pause(at: 10); s.pause(at: 10)
        s.resume(at: 10); s.resume(at: 10)
        let t = s.take(at: 25)
        XCTAssertEqual(t.segments.map(\.start), [0, 10])
        XCTAssertEqual(t.segments.map(\.end), [10, 25])
        XCTAssertNil(t.segments[0].firstLine)
        s.pause(at: 25)
        XCTAssertEqual(s.take(at: 25).segments.count, 2)
    }

    func testMutes() {
        let s = session(muted: true)
        s.setMuted(false, at: 3)
        s.setMuted(true, at: 5); s.setMuted(false, at: 5)
        s.setMuted(true, at: 8)
        XCTAssertEqual(s.take(at: 9).mutes, [.init(start: 0, end: 3), .init(start: 8, end: 9)])
    }

    func testScrapStartsAtEndOfGap() {
        let s = session()
        feed(s, to: 30, quiet: [10...11, 20...20.8])
        XCTAssertTrue(s.scrap(at: 30))
        XCTAssertEqual(cutStart(s)!, 20.8, accuracy: 0.06)
    }

    func testScrapIgnoresOngoingGapAndKeyClick() {
        let s = session()
        feed(s, to: 30, quiet: [10...11, 28...29.9])  // the last sample is the click of the key
        s.scrap(at: 30)
        XCTAssertEqual(cutStart(s)!, 11, accuracy: 0.06)
        let s2 = session()
        feed(s2, to: 30, quiet: [10...11, 28...30])
        s2.scrap(at: 30)
        XCTAssertEqual(cutStart(s2)!, 11, accuracy: 0.06)
    }

    func testScrapIgnoresShortGap() {
        let s = session()
        feed(s, to: 30, quiet: [10...11, 20...20.3])
        s.scrap(at: 30)
        XCTAssertEqual(cutStart(s)!, 11, accuracy: 0.06)
    }

    func testScrapFallsBackTenSeconds() {
        let s = session()
        feed(s, to: 60, quiet: [10...11])  // too long ago
        s.scrap(at: 60)
        XCTAssertEqual(cutStart(s)!, 50, accuracy: 0.001)
        let early = session()
        feed(early, to: 4, quiet: [])
        early.scrap(at: 4)
        XCTAssertEqual(cutStart(early), 0)
        XCTAssertFalse(session().scrap(at: 0))
    }

    func testManualCut() {
        let s = session()
        XCTAssertFalse(s.markOut(at: 3))
        XCTAssertTrue(s.marks.isEmpty)
        s.markIn(at: 4)
        XCTAssertTrue(s.markOut(at: 6))
        s.markIn(at: 8)
        XCTAssertEqual(s.take(at: 10).marks, [
            .cut(start: 4, end: 6, reason: .manual, lines: nil), .cut(start: 8, end: 10, reason: .manual, lines: nil),
        ])
    }

    func testScrapRule() {
        let s = session()
        feed(s, to: 100, quiet: [10...11, 95...95.3])
        s.scrap(at: 100, rule: .init(window: 30, fallback: 4, gap: 0.5))
        XCTAssertEqual(cutStart(s)!, 96, accuracy: 0.001)
        s.scrap(at: 100, rule: .init(window: 30, fallback: 4, gap: 0.2))
        XCTAssertEqual(cutStart(s)!, 95.3, accuracy: 0.06)
        s.scrap(at: 100, rule: .init(window: 120, fallback: 4, gap: 0.5))
        XCTAssertEqual(cutStart(s)!, 11, accuracy: 0.06)
    }

    func testMovingMarks() {
        let s = session()
        s.markIn(at: 4); s.markOut(at: 6)
        s.keeper(at: 8)
        let cut = MarkRef.mark(0)
        s.move(cut, .start, to: 3.75, now: 10)
        s.move(cut, .end, to: 99, now: 10)
        XCTAssertEqual(s.span(of: cut, now: 10), 3.75...10)
        s.move(cut, .start, to: 99, now: 10)  // never past its own end
        XCTAssertEqual(s.span(of: cut, now: 10)!.lowerBound, 9.9, accuracy: 0.001)
        s.move(cut, .start, to: 8, now: 10)
        s.move(cut, .whole, to: -5, now: 10)  // keeps its length
        XCTAssertEqual(s.span(of: cut, now: 10), 0...2)
        s.move(.mark(1), .end, to: 9, now: 10)
        XCTAssertEqual(s.marks[1], .keeper(at: 9))
        s.markIn(at: 9)
        s.move(.open, .end, to: 1, now: 10)
        XCTAssertEqual(s.cutIn, 9)
        s.move(.open, .start, to: 8.75, now: 10)
        XCTAssertEqual(s.cutIn, 8.75)
        s.move(.mark(7), .start, to: 1, now: 10)  // gone: ignored
    }

    func testHittingMarks() {
        let s = session()
        s.markIn(at: 10); s.markOut(at: 20)
        s.markIn(at: 12); s.markOut(at: 18)
        func hit(_ t: Double, _ selected: MarkRef? = nil) -> String {
            s.hit(at: t, tolerance: 0.5, selected: selected, now: 30).map { "\($0.ref) \($0.part)" } ?? "none"
        }
        XCTAssertEqual(hit(9.6), "mark(0) start")
        XCTAssertEqual(hit(20.4), "mark(0) end")
        XCTAssertEqual(hit(15), "mark(1) whole")  // the newest
        XCTAssertEqual(hit(15, .mark(0)), "mark(0) whole")
        XCTAssertEqual(hit(25), "none")
    }

    func testUndo() {
        let s = session()
        s.keeper(at: 1)
        s.markIn(at: 2)
        s.keeper(at: 3)
        XCTAssertTrue(s.undo()); XCTAssertEqual(s.marks, [.keeper(at: 1)]); XCTAssertNotNil(s.cutIn)
        XCTAssertTrue(s.undo()); XCTAssertNil(s.cutIn)
        XCTAssertTrue(s.undo()); XCTAssertTrue(s.marks.isEmpty)
        XCTAssertFalse(s.undo())
    }

    func testRetakeCutsFromFirstTimeSaid() {
        let s = session(script: true)
        s.moved(to: 1, at: 5); s.moved(to: 2, at: 9)
        XCTAssertTrue(s.retake(from: 2, to: 1, at: 12)); s.moved(to: 1, at: 12)
        XCTAssertTrue(s.retake(from: 1, to: 0, at: 20)); s.moved(to: 0, at: 20)
        s.moved(to: 1, at: 22); s.moved(to: 2, at: 24)
        XCTAssertTrue(s.retake(from: 2, to: 1, at: 30))
        XCTAssertEqual(s.marks, [
            .cut(start: 5, end: 12, reason: .retake, lines: [1, 2]),
            .cut(start: 0, end: 20, reason: .retake, lines: [0, 1]),
            .cut(start: 5, end: 30, reason: .retake, lines: [1, 2]),
        ])
    }

    func testRetakeOfUnsaidLineDoesNothing() {
        let s = session(script: true)
        s.moved(to: 10, at: 5)
        XCTAssertFalse(s.retake(from: 10, to: 7, at: 9))
        XCTAssertTrue(s.marks.isEmpty)
    }

    func testLinesAcrossPause() {
        let s = session(script: true, line: 3)
        s.moved(to: 4, at: 5)
        s.pause(at: 8)
        s.moved(to: 5, at: 8); s.moved(to: 6, at: 8)
        s.resume(at: 8)
        s.moved(to: 7, at: 11)
        let t = s.take(at: 12)
        XCTAssertEqual(t.lineTimes, [.init(line: 3, at: 0), .init(line: 4, at: 5), .init(line: 6, at: 8), .init(line: 7, at: 11)])
        XCTAssertEqual(t.segments.map(\.firstLine), [3, 6])
        XCTAssertEqual(t.segments.map(\.lastLine), [4, 7])
    }

    func testFinalTakeStaysInsideTheFile() {
        let s = session()
        s.keeper(at: 10.2)
        s.markIn(at: 9); s.markOut(at: 10.2)
        s.markIn(at: 10.1); s.markOut(at: 10.2)
        XCTAssertEqual(s.take(at: 10).marks, [.keeper(at: 10), .cut(start: 9, end: 10, reason: .manual, lines: nil)])
    }

    func testJSONShape() throws {
        let s = session()
        s.keeper(at: 2)
        s.scrap(at: 5)
        let take = s.take(at: 12.34567)
        let data = try take.jsonData()
        let o = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        XCTAssertEqual(Set(o.keys), ["schema", "id", "started_at", "duration_s", "video", "audio", "camera", "script",
                                     "segments", "mutes", "marks", "line_times"])
        XCTAssertEqual(o["schema"] as? String, "recorder.take/1")
        XCTAssertTrue(o["id"] is NSNull)
        XCTAssertTrue(o["script"] is NSNull)
        XCTAssertEqual(o["duration_s"] as? Double, 12.346)
        XCTAssertEqual(Set((o["video"] as! [String: Any]).keys), ["file", "width", "height", "fps", "codec", "dropped_frames"])
        XCTAssertEqual(Set((o["audio"] as! [String: Any]).keys), ["file", "device", "sample_rate"])
        let seg = try XCTUnwrap((o["segments"] as? [[String: Any]])?.first)
        XCTAssertTrue(seg["first_line"] is NSNull && seg["last_line"] is NSNull)
        let marks = try XCTUnwrap(o["marks"] as? [[String: Any]])
        XCTAssertEqual(Set(marks[0].keys), ["type", "at"])
        XCTAssertEqual(Set(marks[1].keys), ["type", "start", "end", "reason"])
        let stamp = try XCTUnwrap(o["started_at"] as? String)
        XCTAssertNotNil(stamp.range(of: #"^\d{4}-\d\d-\d\dT\d\d:\d\d:\d\d([+-]\d\d:\d\d|Z)$"#, options: .regularExpression))
        XCTAssertEqual(try JSONDecoder().decode(Take.self, from: data), take)
    }

    func testSplitIsSavedAndReadByTheEditor() throws {
        let s = session()
        XCTAssertTrue(s.split(at: 5))
        XCTAssertFalse(s.split(at: 5.05))
        let take = s.take(at: 10)
        XCTAssertEqual(take.splits, [5])
        let back = try JSONDecoder().decode(Take.self, from: take.jsonData())
        XCTAssertEqual(back.splits, [5])
        XCTAssertEqual(Timeline(marks: back.marks, splits: back.splits).splits, [5])
    }

    func testOldTakeWithoutSplitsReads() throws {
        let s = session()
        var json = try JSONSerialization.jsonObject(with: s.take(at: 10).jsonData()) as! [String: Any]
        json["splits"] = nil
        let back = try JSONDecoder().decode(Take.self, from: JSONSerialization.data(withJSONObject: json))
        XCTAssertEqual(back.splits, [])
    }

    func testUndoSplitAndRemove() {
        let s = session()
        feed(s, to: 10, quiet: [3...4])
        s.scrap(at: 8)
        let a = s.saved
        XCTAssertTrue(s.split(at: 4))
        let b = s.saved
        XCTAssertTrue(s.remove(.mark(0)))
        XCTAssertTrue(s.marks.isEmpty)
        XCTAssertEqual(s.removed.count, 1, "a cut taken away is kept, switched off")
        s.saved = b
        XCTAssertEqual(s.marks.count, 1)
        XCTAssertTrue(s.removed.isEmpty)
        s.saved = a
        XCTAssertEqual(s.splits, [])
    }

    func testRemovedIsKeptAndTheEditorShowsItOff() throws {
        let s = session()
        feed(s, to: 10, quiet: [3...4])
        s.scrap(at: 8)
        XCTAssertTrue(s.split(at: 6))
        XCTAssertTrue(s.remove(.mark(0)))
        XCTAssertTrue(s.removeSplit(near: 6.1))
        XCTAssertFalse(s.removeSplit(near: 6.1), "nothing left there")
        XCTAssertEqual(s.splits, [])
        let back = try JSONDecoder().decode(Take.self, from: s.take(at: 10).jsonData())
        XCTAssertEqual(back.removed.count, 1)
        XCTAssertEqual(back.removedSplits, [6])
        let timeline = Timeline(marks: back.marks, splits: back.splits, removed: back.removed)
        XCTAssertEqual(timeline.cuts.count, 1)
        XCTAssertEqual(timeline.cuts.first?.on, false)
        XCTAssertEqual(timeline.splits, [])
    }
}

final class TakeFilesTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    private func take() -> Take {
        TakeSession(
            info: .init(startedAt: Date(), movieFile: "a.mov", wavFile: "a.WAV", width: 1, height: 1, fps: 30, codec: "hevc",
                        droppedFrames: 0, camera: "c", mic: "m", sampleRate: 48000), script: nil).take(at: 1)
    }

    func testWriterNeverOverwritesAnotherTake() throws {
        let url = dir.appendingPathComponent("REC_1.take.json")
        try Data("other".utf8).write(to: url)
        let w = TakeFileWriter(url: url)
        let got = try w.save(take())
        XCTAssertEqual(got.lastPathComponent, "REC_1-2.take.json")
        XCTAssertEqual(try w.save(take()), got)
        XCTAssertEqual(try String(contentsOf: url, encoding: .utf8), "other")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 2)
    }

    private func fakeTool(_ body: String) throws -> URL {
        let url = dir.appendingPathComponent("footage")
        try "#!/bin/sh\n\(body)\n".write(to: url, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: url.path)
        return url
    }

    @MainActor func testHandoffRunsOneAtATimeAndKeepsErrors() throws {
        // Lots of output (a pipe would fill up), and fails for "bad".
        let tool = try fakeTool("""
            mkdir '\(dir.path)/busy' || exit 9
            yes noise | head -c 300000
            sleep 0.2
            rmdir '\(dir.path)/busy'
            case "$2" in *bad*) echo "drive is full" >&2; exit 3;; esac
            echo "$@" >> '\(dir.path)/calls'
            """)
        let h = FootageHandoff(tool: tool, logFolder: dir.appendingPathComponent("logs"))
        var last: [String: FootageHandoff.Status] = [:]
        let done = expectation(description: "done")
        done.expectedFulfillmentCount = 3
        h.onStatus = { id, s in
            last[id] = s
            switch s { case .saved, .failed: done.fulfill(); default: break }
        }
        let f = { (n: String) in URL(fileURLWithPath: "/x/\(n)") }
        h.enqueue(.init(id: "a", movie: f("a.mov"), wav: f("a.WAV"), take: f("a.take.json")))
        h.enqueue(.init(id: "bad", movie: f("bad.mov"), wav: nil, take: nil))
        h.enqueue(.init(id: "c", movie: f("c.mov"), wav: f("c.WAV"), take: nil))
        wait(for: [done], timeout: 10)
        XCTAssertEqual(last["a"], .saved)
        XCTAssertEqual(last["c"], .saved)
        guard case let .failed(text)? = last["bad"] else { return XCTFail() }
        XCTAssertTrue(text.hasSuffix("drive is full"), text)
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("calls"), encoding: .utf8),
                       "ingest /x/a.mov --wav /x/a.WAV --take /x/a.take.json\ningest /x/c.mov --wav /x/c.WAV\n")
    }

    @MainActor func testCancelledJobs() throws {
        let tool = try fakeTool("case \"$2\" in *a.mov) sleep 2;; esac; echo \"$2\" >> '\(dir.path)/calls'")
        let h = FootageHandoff(tool: tool, logFolder: dir.appendingPathComponent("logs"))
        var all: [String: [FootageHandoff.Status]] = [:]
        let done = expectation(description: "done")
        h.onStatus = { id, s in all[id, default: []].append(s); if id == "c", s == .saved { done.fulfill() } }
        for n in ["a", "b", "c"] { h.enqueue(.init(id: n, movie: URL(fileURLWithPath: "/x/\(n).mov"), wav: nil, take: nil)) }
        RunLoop.main.run(until: Date().addingTimeInterval(0.3))
        h.cancel("a")
        h.cancel("b")
        wait(for: [done], timeout: 10)
        XCTAssertEqual(all["a"], [.waiting, .running])
        XCTAssertEqual(all["b"], [.waiting])
        XCTAssertEqual(try String(contentsOf: dir.appendingPathComponent("calls"), encoding: .utf8), "/x/c.mov\n")
    }

    /// Only this take's files go, and they come back.
    func testTrashAndBack() throws {
        let package = dir.appendingPathComponent("P.ftc")
        let name = "REC_T\(UUID().uuidString)"
        try Package.create(package)
        let movie = package.appendingPathComponent("media/\(name).mov")
        let mine = [movie, package.appendingPathComponent("media/\(name).WAV"), package.appendingPathComponent("takes/\(name).json")]
        let other = package.appendingPathComponent("media/\(name)2.mov")
        for f in mine + [other] {
            try FileManager.default.createDirectory(at: f.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("x".utf8).write(to: f)
        }
        var moved: [TakeLibrary.Moved] = []
        let cache = dir.appendingPathComponent("cache")
        try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
        for n in [name, name + "2"] { try Data("x".utf8).write(to: cache.appendingPathComponent(n + "-1-words2.json")) }
        XCTAssertEqual(TakeLibrary.size(mine), 3)
        try TakeLibrary.trash(movie, &moved, cache: cache)
        XCTAssertEqual(moved.count, 4)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: cache.path), [name + "2-1-words2.json"])
        XCTAssertTrue(mine.allSatisfy { !FileManager.default.fileExists(atPath: $0.path) })
        XCTAssertTrue(FileManager.default.fileExists(atPath: other.path))
        try TakeLibrary.putBack(moved)
        XCTAssertTrue(mine.allSatisfy { FileManager.default.fileExists(atPath: $0.path) })
    }

    /// A stand-in for Footage.
    @MainActor func testDeleteEverywhere() async throws {
        let tool = dir.appendingPathComponent("footage"), log = dir.appendingPathComponent("calls")
        func answer(_ json: String) throws {
            try "#!/bin/sh\necho \"$@\" >> '\(log.path)'\ncat <<'END'\n\(json)\nEND\n".write(to: tool, atomically: true, encoding: .utf8)
            try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: tool.path)
        }
        let movie = URL(fileURLWithPath: "/x/a.mov")
        try answer(#"{"copies":[{"name":"a.mov","size":5,"drive":"Vault","plugged":false,"path":"/v/a.mov"},{"name":"a.mov","size":5,"drive":null,"plugged":true,"path":"/i"}]}"#)
        let copies = await Everywhere.copies(of: [movie], tool: tool)
        XCTAssertEqual(copies.map(\.drive), ["Vault", nil])
        let gone = await Everywhere.copies(of: [movie], tool: nil)
        XCTAssertEqual(gone, [])
        try answer(#"{"receipt":"/r.json","copies":[]}"#)
        let receipt = try await Everywhere.trash([movie], tool: tool)
        XCTAssertEqual(receipt, "/r.json")
        try await Everywhere.putBack("/r.json", tool: tool)
        XCTAssertEqual(try String(contentsOf: log, encoding: .utf8), "copies /x/a.mov\ntrash --confirmed /x/a.mov\nuntrash /r.json\n")
        // An older Footage, and one that says no.
        try answer("usage: footage")
        let none = await Everywhere.copies(of: [movie], tool: tool)
        XCTAssertEqual(none, [])
        for bad in ["usage: footage", #"{"error":"Vault is not plugged in."}"#] {
            try answer(bad)
            do { _ = try await Everywhere.trash([movie], tool: tool); XCTFail() } catch { XCTAssertTrue(error is Trouble) }
        }
        if let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] {
            _ = NSApplication.shared
            let take = TakeItem(name: "a", movie: movie, wav: nil, project: nil, title: "Morning talk", date: Date(), length: 1, bytes: 12_000_000_000, width: 1, height: 1, marks: [], cuts: 0, stars: 0)
            for (n, c) in [copies, [copies[1]]].enumerated() {
                let host = NSHostingView(rootView: EverywhereSheet(model: .shared, what: .init(takes: [take], question: TakeLibrary.trashQuestion([take]), details: "", copies: c, bytes: 12_000_000_000)).background(Color.windowBack).environment(\.colorScheme, .dark))
                host.frame = NSRect(origin: .zero, size: host.fittingSize)
                let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                try await Task.sleep(for: .milliseconds(500))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("everywhere\(n).png"))
            }
        }
    }

    func testPartsGoWithTheirTake() {
        func take(_ name: String, partOf: String? = nil, needs: Set<String>? = []) -> TakeItem {
            var t = TakeItem(name: name, movie: URL(fileURLWithPath: "/x/\(name).mov"), wav: nil, project: nil, title: name, date: Date(), length: 1, bytes: 1, width: 1, height: 1, marks: [], cuts: 0, stars: 0)
            (t.partOf, t.needs) = (partOf, needs)
            return t
        }
        let a = take("a", needs: ["p.mov"]), p = take("p", partOf: "a"), q = take("q", partOf: "a"), other = take("o", needs: ["q.mov"])
        XCTAssertEqual(TakeLibrary.parts(of: a, in: [a, p, q, other]).map(\.name), ["p"])
        XCTAssertEqual(TakeLibrary.parts(of: a, in: [a, p, take("u", needs: nil)]).map(\.name), [])
        XCTAssertEqual(TakeLibrary.parts(of: p, in: [a, p]).map(\.name), [])
    }

    func testSelectingTakes() {
        let all = ["a", "b", "c", "d"]
        var (picked, from) = TakeLibrary.pick("b", in: all, picked: [], from: nil, range: false)
        XCTAssertEqual(picked, ["b"])
        (picked, from) = TakeLibrary.pick("d", in: all, picked: picked, from: from, range: true)
        XCTAssertEqual(picked, ["b", "c", "d"])
        (picked, from) = TakeLibrary.pick("a", in: all, picked: picked, from: from, range: true)
        XCTAssertEqual(picked, ["a", "b", "c", "d"])
        (picked, from) = TakeLibrary.pick("c", in: all, picked: picked, from: from, range: false)
        XCTAssertEqual(picked, ["a", "b", "d"])
        XCTAssertEqual(TakeLibrary.pick("c", in: all, picked: [], from: "gone", range: true).0, ["c"])
    }

    func testAsksBeforeDeleting() {
        func take(_ name: String) -> TakeItem {
            TakeItem(name: name, movie: URL(fileURLWithPath: "/x/\(name).mov"), wav: nil, project: nil, title: name, date: Date(), length: 1, bytes: 1, width: 1, height: 1, marks: [], cuts: 0, stars: 0)
        }
        XCTAssertEqual(TakeLibrary.trashQuestion([take("One")]), "Are you sure you want to delete \u{201C}One\u{201D}?")
        XCTAssertEqual(TakeLibrary.trashDetails([take("One")], size: "2 GB"), "It goes to the Trash, and you can put it back. Emptying the Trash frees 2 GB.")
        let many = (1...8).map { take("T\($0)") }
        XCTAssertEqual(TakeLibrary.trashQuestion(many), "Are you sure you want to delete 8 takes?")
        XCTAssertTrue(TakeLibrary.trashDetails(many, size: "2 GB").hasPrefix("T1\nT2\nT3\nT4\nT5\nT6\nand 2 more\n\nThey go"))
    }

    func testFindsFootageCopies() throws {
        let file = dir.appendingPathComponent("inbox/abc/REC_1.mov")
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data("x".utf8).write(to: file)
        XCTAssertEqual(FootageHandoff.copies(of: "REC_1", in: dir.appendingPathComponent("inbox")).map(\.lastPathComponent), ["REC_1.mov"])
        XCTAssertEqual(FootageHandoff.names(in: dir.appendingPathComponent("inbox")), ["REC_1"])
        XCTAssertEqual(FootageHandoff.copies(of: "REC_2", in: dir.appendingPathComponent("inbox")), [])
    }

    @MainActor func testWithoutFootageTheTakeStaysLocal() {
        let h = FootageHandoff(tool: nil, logFolder: dir)
        var status: FootageHandoff.Status?
        h.onStatus = { status = $1 }
        h.enqueue(.init(id: "a", movie: dir, wav: nil, take: nil))
        XCTAssertEqual(status, .local)
    }

    @MainActor func testQueuedJobsRunAfterQuit() throws {
        let tool = try fakeTool("sleep 0.5; echo \"$2\" >> '\(dir.path)/calls'")
        let h = FootageHandoff(tool: tool, logFolder: dir.appendingPathComponent("lo'gs"))
        for n in ["one", "it's two", "three"] {
            h.enqueue(.init(id: n, movie: URL(fileURLWithPath: "/\(n)"), wav: nil, take: nil))
        }
        h.detachPending()
        let end = Date().addingTimeInterval(8)
        var text = ""
        while Date() < end, text.split(separator: "\n").count < 3 {
            RunLoop.main.run(until: Date().addingTimeInterval(0.1))
            text = (try? String(contentsOf: dir.appendingPathComponent("calls"), encoding: .utf8)) ?? ""
        }
        XCTAssertEqual(text, "/one\n/it's two\n/three\n")
    }
}
