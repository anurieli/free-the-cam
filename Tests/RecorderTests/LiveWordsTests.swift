import AVFoundation
import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Recorder
@testable import Transcription

final class LiveWordsTests: XCTestCase {
    func testTimesSkipPauses() {
        var t = HeardTimes()
        for i in 0..<100 { t.add(0.1, at: Double(i) * 0.1 + 0.02) }
        XCTAssertEqual(t.inFile(5), 5.02, accuracy: 0.01)
        // Muted for 4 seconds: nothing was listened to, but the recording went on.
        t.add(0.1, at: 14)
        XCTAssertEqual(t.inFile(10.05), 14.05, accuracy: 0.01)
        XCTAssertEqual(t.inFile(9), 9.02, accuracy: 0.01)
    }

    private func session(_ end: Double, quiet: [ClosedRange<Double>]) -> TakeSession {
        let s = TakeSession(info: .init(startedAt: Date(), movieFile: "a.mov", wavFile: "a.wav", width: 1920, height: 1080, fps: 30,
                                        codec: "hevc", droppedFrames: 0, camera: "c", mic: "m", sampleRate: 48000), script: nil)
        add(s, 0, end, quiet)
        return s
    }

    private func add(_ s: TakeSession, _ from: Double, _ end: Double, _ quiet: [ClosedRange<Double>]) {
        for i in Int(from * 20)..<Int(end * 20) { s.addLevel(quiet.contains { $0.contains(Double(i) / 20) } ? -60 : -20, at: Double(i) / 20) }
    }

    func testScrapAgainGoesBackAnotherSentence() {
        let s = session(30, quiet: [10...11, 20...21])
        s.scrap(at: 30)
        s.scrap(at: 30.4)
        XCTAssertEqual(s.marks.count, 1)
        guard case let .cut(start, end, .scrap, _) = s.marks[0] else { return XCTFail() }
        XCTAssertEqual(start, 11, accuracy: 0.06)
        XCTAssertEqual(end, 30.4)
        // Saying it again and scrapping that is a cut of its own.
        add(s, 30, 34, [30...31])
        s.scrap(at: 34)
        XCTAssertEqual(s.marks.count, 2)
        guard case let .cut(second, _, _, _) = s.marks[1] else { return XCTFail() }
        XCTAssertEqual(second, 31, accuracy: 0.06)
    }

    func testScrapCutsWhatItSaid() {
        let s = session(30, quiet: [10...11])
        let words = ["One", "two.", "Three", "four"].enumerated().map { Word(text: $1, start: 20 + Double($0) * 2, end: 22 + Double($0) * 2) }
        let span = s.scrapSpan(at: 30, rule: .init(), words: words)
        XCTAssertEqual(span.start, 24)  // after the full stop, though there was no pause
        s.scrap(at: 30, words: words)
        XCTAssertEqual(s.marks, [.cut(start: 24, end: 30, reason: .scrap, lines: nil)])
        let none = session(30, quiet: [])
        XCTAssertEqual(none.scrapSpan(at: 30, rule: .init(), words: [Word(text: "long", start: 19.5, end: 20.5)]).start, 19.5)  // not half a word
    }

    func testSentencesTouch() {
        let s = session(30, quiet: [10...11, 20...21])
        let all = s.sentences(from: 0, to: 30, rule: .init(), words: [])
        XCTAssertEqual(all.count, 3)
        XCTAssertEqual(all.first?.lowerBound, 0)
        XCTAssertEqual(all.last?.upperBound, 30)
        for (a, b) in zip(all, all.dropFirst()) { XCTAssertEqual(a.upperBound, b.lowerBound) }
    }

    func testHearsWordsWithTheirTimes() async throws {
        // say -o speech.wav --data-format=LEF32@48000 "..."
        guard let folder = ProcessInfo.processInfo.environment["RECORDER_TAKE"], FileManager.default.fileExists(atPath: folder + "/speech.wav"), await Transcriber.ready(.apple) == .yes else { throw XCTSkip() }
        let file = try AVAudioFile(forReading: URL(fileURLWithPath: folder).appendingPathComponent("speech.wav"))
        final class Box: @unchecked Sendable { var words: [Word] = []; var updates = 0 }
        let box = Box()
        let live = LiveWords { nil }
        live.start { box.words = $0; box.updates += 1 }
        for _ in 0..<100 where !live.listening { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertTrue(live.listening)
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 4800))
        var at = 100.0, length = 0.0
        while file.framePosition < file.length, length < 25 {
            try file.read(into: buffer)
            let seconds = Double(buffer.frameLength) / file.processingFormat.sampleRate
            live.append(buffer, at: at)
            at += seconds; length += seconds
            try await Task.sleep(for: .milliseconds(30))
        }
        try await Task.sleep(for: .seconds(3))
        live.stop()
        print("HEARD", box.updates, box.words.map { "\($0.text)@\(String(format: "%.1f", $0.start))" }.joined(separator: " "))
        XCTAssertGreaterThan(box.words.count, 5)
        XCTAssertTrue(box.words.allSatisfy { $0.start >= 99.9 && $0.end < 126 })
        let whole = try await Transcriber.words(of: file.url, with: .apple)
        XCTAssertEqual(box.words.first?.start ?? 0, 100 + (whole.first?.start ?? 0), accuracy: 1.5)
    }

    @MainActor func testBarShot() async throws {
        guard let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] else { throw XCTSkip() }
        let quiet = [6.0...6.8, 13...13.7, 19...19.8, 27...27.6]
        let s = session(34, quiet: quiet)
        let text = "Most people think you need a big camera to start. | That is wrong, you need a phone and a window. | So what I do is, uh, I mean what I. | So what I do is put the phone by a window and press record. | And then I talk until I have"
        let edges = [0, 6.8, 13.7, 19.8, 27.6], ends = [6.0, 13, 19, 27, 33.5]
        var words: [Word] = []
        for (i, part) in text.components(separatedBy: " | ").enumerated() { words += Transcript.split(part, start: edges[i], end: ends[i]) }
        s.scrap(at: 13.0 + 6.6)
        _ = s.scrapSpan(at: 34, rule: .init(), words: words)
        let image = try XCTUnwrap(NSImage(systemSymbolName: "person.fill", accessibilityDescription: nil)?.cgImage(forProposedRect: nil, context: nil, hints: nil))
        for (name, width, fit, aiming) in [("bar", 1100.0, 1.0, false), ("bar-whole", 560, 0.65, false), ("bar-back", 1100, 1, false), ("bar-aim", 1100, 1, true), ("bar-small", 560, 0.65, false)] {
            let clock = ClockModel()
            clock.take = s.take(at: 34)
            clock.aiming = aiming
            var bar = RecordingBar(words: .yes)
            bar.said = words
            bar.sentences = s.sentences(from: 0, to: 34, rule: .init(), words: words)
            bar.next = s.scrapSpan(at: 34, rule: .init(), words: words).start...34
            bar.pictures = (0..<22).map { .init(image: image, t: Double($0) * 1.5) }
            if name == "bar-whole" { clock.place.showAll() }
            if name == "bar-back" { clock.place.width = 1100; clock.place.scroll(to: 2, 34); bar.picked = bar.sentences[0] }
            clock.bar = bar
            let host = NSHostingView(rootView: TimelineStrip(model: .shared, clock: clock).environment(\.fit, fit).frame(width: width).preferredColorScheme(.dark))
            let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: width, height: 140), styleMask: [.titled], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .seconds(0.4))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name).png"))
        }
    }

    func testScrapAgainAfterAWait() {
        let s = session(60, quiet: [10...11, 20...21, 30...31, 40...41, 50...51])
        s.scrap(at: 60)
        s.scrap(at: 60)                       // paused: the clock did not move
        let words = [Word(text: "end.", start: 59, end: 59.5)]
        add(s, 60, 70, [60...70])             // ten seconds of quiet, and room noise below -45 dB
        s.scrap(at: 70, words: words)
        XCTAssertEqual(s.marks.count, 1, "a wait does not start a new cut")
        guard case let .cut(start, end, .scrap, _) = s.marks[0] else { return XCTFail() }
        XCTAssertEqual(start, 31, accuracy: 0.06)
        XCTAssertEqual(end, 70)
    }

    func testScrapAfterNewWordsIsANewCut() {
        let s = session(30, quiet: [10...11, 20...21])
        s.scrap(at: 30)
        add(s, 30, 33, [])
        let words = [Word(text: "again", start: 31, end: 32)]
        s.scrap(at: 33, words: words)
        XCTAssertEqual(s.marks.count, 2)
    }

    func testAFalseStartIsANewCutBeforeItsWordsAreWritten() {
        let s = session(30, quiet: [10...11, 20...21])
        let words = [Word(text: "end.", start: 28, end: 29)]
        s.scrap(at: 30, words: words)
        add(s, 30, 32.5, [30...31])           // a quick false start, its words not written yet
        s.scrap(at: 32.5, words: words)
        XCTAssertEqual(s.marks.count, 2, "the old cut is not stretched over a good sentence")
        guard case let .cut(first, _, _, _) = s.marks[0], case let .cut(second, end, .scrap, _) = s.marks[1] else { return XCTFail() }
        XCTAssertEqual(first, 21, accuracy: 0.06)
        XCTAssertEqual(second, 31, accuracy: 0.06)
        XCTAssertEqual(end, 32.5)
    }

    func testScrapGoesBackToTheStart() {
        let quiet = stride(from: 3.0, to: 120, by: 4).map { $0...($0 + 0.8) }
        let s = session(120, quiet: quiet)
        for _ in 0..<40 { s.scrap(at: 120) }
        guard case let .cut(start, _, _, _) = s.marks.last else { return XCTFail() }
        XCTAssertEqual(start, 0)
        XCTAssertEqual(s.marks.count, 1)
    }
}
