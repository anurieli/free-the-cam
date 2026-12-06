@testable import Recorder
import AVFoundation
import XCTest

final class EditTests: XCTestCase {
    private func r(_ a: Double, _ b: Double) -> Timeline.Range { .init(start: a, end: b) }

    func testCutsLeaveWhatIsKept() {
        var t = Timeline(marks: [.cut(start: 2, end: 4, reason: .scrap, lines: nil), .cut(start: 3, end: 5, reason: .manual, lines: nil),
                                 .keeper(at: 7)])
        XCTAssertEqual(t.kept(in: 10), [r(0, 2), r(5, 10)])
        XCTAssertEqual(t.stars, [7])
        t.splits = [1, 3, 8]
        XCTAssertEqual(t.clips(in: 10), [r(0, 1), r(1, 2), r(5, 8), r(8, 10)])
        t.cuts[1].on = false
        XCTAssertEqual(t.kept(in: 10), [r(0, 2), r(4, 10)])
        _ = t.addCut(99, -1, why: "", in: 10)
        XCTAssertEqual(t.kept(in: 10), [])
    }

    func testTimesMapBothWays() {
        let kept = [r(0, 2), r(5, 10)]
        for (source, output) in [(0.0, 0.0), (1, 1), (5, 2), (7, 4), (3, 2)] {
            XCTAssertEqual(Timeline.output(source, kept), output)
        }
        XCTAssertEqual(Timeline.source(1, kept), 1)
        XCTAssertEqual(Timeline.source(2, kept), 5)
        XCTAssertEqual(Timeline.source(99, kept), 10)
        XCTAssertEqual(Timeline.source(0, []), 0)
    }

    func testQuietPlaysThePictureOn() {
        var t = Timeline()
        _ = t.addCut(2, 5, why: "", in: 10)
        t.toggleQuiet(r(6, 7), in: 10)
        let kept = t.kept(in: 10)
        XCTAssertEqual(t.audible(kept: kept, in: 10), [r(0, 2), r(2, 3), r(4, 7)])
        t.toggleQuiet(r(6, 7), in: 10)
        XCTAssertEqual(t.quiet, [])
    }

    func testEdgesStayInOrder() {
        var t = Timeline()
        let id = t.addCut(2, 5, why: "", in: 10)!
        t.moveEdge(of: id, start: true, to: 9, in: 10)
        XCTAssertEqual(t.cuts[0].start, 5 - Timeline.shortest)
        t.moveEdge(of: id, start: false, to: 99, in: 10)
        XCTAssertEqual(t.cuts[0].end, 10)
    }

    func testPauses() {
        var peaks = [Float](repeating: 0.5, count: 1000)
        for i in 200..<400 { peaks[i] = 0.005 }
        for i in 600..<640 { peaks[i] = 0.005 }
        let found = Timeline.pauses(in: peaks, rate: 100, atLeast: 0.8)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found[0].start, 2.15, accuracy: 0.001)
        XCTAssertEqual(found[0].end, 3.85, accuracy: 0.001)
        XCTAssertEqual(Timeline.pauses(in: [], rate: 100, atLeast: 1), [])
    }

    func testEditFileIsNotReplacedWhenUnreadable() throws {
        let movie = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mov")
        defer { try? FileManager.default.removeItem(at: Edit.url(for: movie)) }
        XCTAssertEqual(try Edit.load(for: movie), Edit())
        var edit = Edit()
        edit.title = "x"
        edit.timeline = Timeline(marks: [.keeper(at: 1)])
        try edit.save(for: movie)
        XCTAssertEqual(try Edit.load(for: movie), edit)
        try Data("{".utf8).write(to: Edit.url(for: movie))
        XCTAssertThrowsError(try Edit.load(for: movie))
    }

    @MainActor
    func testProjectsAndMoves() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let day = root.appendingPathComponent("2026-12-06")
        try FileManager.default.createDirectory(at: day, withIntermediateDirectories: true)
        for name in ["REC_1.mov", "REC_1.WAV", "REC_1_edit_v1.mp4", "REC_1_edit_v2.mov", "REC_10.mov"] {
            try Data(name.utf8).write(to: day.appendingPathComponent(name))
        }
        let library = TakeLibrary(root: root)
        library.current = nil
        try library.addProject("Course")
        XCTAssertThrowsError(try library.addProject("course"))
        XCTAssertThrowsError(try library.addProject("Inbox"))
        XCTAssertThrowsError(try library.addProject("2026-01-01"))
        XCTAssertEqual(library.folder?.lastPathComponent, "Course")
        library.current = nil
        var (takes, _) = await TakeLibrary.scan(root)
        XCTAssertEqual(Set(takes.map(\.name)), ["REC_1", "REC_10"])  // exports are not takes
        let one = try XCTUnwrap(takes.first { $0.name == "REC_1" })
        XCTAssertEqual(one.bytes, 18)
        try library.rename(one, to: "Intro")
        try library.move(one, to: "Course")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: day.path), ["REC_10.mov"])
        takes = await TakeLibrary.scan(root).0
        let moved = try XCTUnwrap(takes.first { $0.project == "Course" })
        XCTAssertEqual(moved.title, "Intro")
        // Refuses to land on another file, and leaves everything where it was.
        let back = root.appendingPathComponent(TakeLibrary.day(moved.date))
        try FileManager.default.createDirectory(at: back, withIntermediateDirectories: true)
        try Data("other".utf8).write(to: back.appendingPathComponent("REC_1.WAV"))
        XCTAssertThrowsError(try library.move(moved, to: nil))
        XCTAssertTrue(FileManager.default.fileExists(atPath: moved.movie.path))
        XCTAssertEqual(try String(contentsOf: back.appendingPathComponent("REC_1.WAV"), encoding: .utf8), "other")
    }

    func testCleanVoice() {
        let rate = 48000.0
        // A second of speech-like tone, a second of room noise, over and over, far too quiet.
        var x = (0..<Int(rate * 8)).map { i -> Float in
            let talking = (i / Int(rate)).isMultiple(of: 2)
            let room = Float.random(in: -0.0008...0.0008)
            return room + (talking ? 0.02 * Float(sin(2 * Double.pi * 440 * Double(i) / rate)) : 0)
        }
        func rms(_ a: ArraySlice<Float>) -> Float { sqrt(a.reduce(0) { $0 + $1 * $1 } / Float(a.count)) }
        let talk = 100_000..<140_000, room = 60_000..<90_000
        let before = rms(x[talk]) / rms(x[room])
        let count = x.count
        VoiceCleaner.process(&x, rate: rate)
        XCTAssertEqual(x.count, count)
        XCTAssertEqual(VoiceCleaner.loudness(x, rate)!, -14, accuracy: 1.5)
        XCTAssertGreaterThan(rms(x[talk]) / rms(x[room]), before * 1.3)
        XCTAssertLessThanOrEqual(x.map { abs($0) }.max()!, 0.9)
        var silence = [Float](repeating: 0, count: 48000)
        VoiceCleaner.process(&silence, rate: rate)
        XCTAssertEqual(silence.max(), 0)
    }

    /// Cuts and exports a real file. RECORDER_TAKE names a folder with one synthetic take.
    func testExport() async throws {
        guard let path = ProcessInfo.processInfo.environment["RECORDER_TAKE"] else { throw XCTSkip("no RECORDER_TAKE") }
        let files = try FileManager.default.subpathsOfDirectory(atPath: path).map { URL(fileURLWithPath: path).appendingPathComponent($0) }
        let movie = try XCTUnwrap(files.first { $0.pathExtension == "mov" && !$0.lastPathComponent.contains("_edit_") })
        let wav = try XCTUnwrap(files.first { $0.pathExtension == "WAV" })
        let cleaned = URL(fileURLWithPath: path).appendingPathComponent("clean.wav")
        try VoiceCleaner.clean(wav, to: cleaned)
        let media = try await EditMedia.open(movie: movie, wav: wav, voice: cleaned)
        XCTAssertEqual(media.voiceURL, cleaned)
        var t = Timeline()
        _ = t.addCut(1, 2.5, why: "", in: media.length)
        _ = t.addCut(3, 3.7, why: "", in: media.length)
        t.toggleQuiet(r(4, 5), in: media.length)
        let peaks = try EditMedia.peaks(of: wav)
        XCTAssertEqual(Double(peaks.count) / EditMedia.peakRate, media.length, accuracy: 0.1)
        var made: Set<URL> = []
        for kind in ExportKind.allCases {
            let session = try kind.session(media, t)
            await session.export()
            XCTAssertEqual(session.status, .completed, "\(kind) \(String(describing: session.error))")
            let url = session.outputURL!
            XCTAssertTrue(made.insert(url).inserted)
            let out = try await EditMedia.open(movie: url, wav: nil)
            XCTAssertEqual(out.length, media.length - 2.2, accuracy: 0.06, "\(kind)")
            XCTAssertEqual(out.hasPicture, kind != .voice)
            XCTAssertTrue(out.hasVoice)
        }
        // The silenced second is 4 to 5 in the recording, 1.8 to 2.8 in the video.
        let heard = try EditMedia.peaks(of: made.first { $0.pathExtension == "mp4" }!)
        XCTAssertLessThan(heard[190..<270].max()!, 0.01)
        XCTAssertGreaterThan(heard[290..<320].max()!, 0.05)
    }
}
