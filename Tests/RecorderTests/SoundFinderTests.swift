import AVFoundation
@testable import Agents
@testable import Document
@testable import Jobs
@testable import Recorder
@testable import Render
import Transcription
import XCTest

final class SoundFinderTests: XCTestCase {
    private var dir: URL!
    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("sounds-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

    /// Silent, with a tone in `at`. Only ever a file, never played.
    private func wav(_ name: String, seconds: Double, tone at: [Range<Double>], level: Float = 0.05) throws -> URL {
        let url = dir.appendingPathComponent(name), format = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!, n = Int(seconds * 48000), b = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(n))!
        b.frameLength = AVAudioFrameCount(n)
        for i in 0..<n { b.floatChannelData![0][i] = at.contains { $0.contains(Double(i) / 48000) } ? level * sin(Float(i) * 2 * .pi * 440 / 48000) : 0 }
        try AVAudioFile(forWriting: url, settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVLinearPCMBitDepthKey: 16]).write(from: b)
        return url
    }

    func testThePagesAreRead() throws {
        let page = #"<button class="small-button" onclick="play('/media/sounds/real_1.mp3', 'loader-38700', 'x')" title="Play Shia LaBeouf - JUST DO IT  sound" type="button"></button><button onclick="play('/media/sounds/a.mp3', 'l', 'y')" title="Play It&#x27;s on sound"></button><button onclick="play('//evil.com/x.mp3')" title="Play no sound">"#
        XCTAssertEqual(SoundFinder.list(page), [.init(title: "Shia LaBeouf - JUST DO IT", url: "https://www.myinstants.com/media/sounds/real_1.mp3"), .init(title: "It's on", url: "https://www.myinstants.com/media/sounds/a.mp3")])
        XCTAssertEqual(SoundFinder.search("just do it & go")?.absoluteString, "https://www.myinstants.com/en/search/?name=just%20do%20it%20%26%20go")
        let base = URL(string: "https://a.com/p/1")!
        XCTAssertEqual(SoundFinder.onPage(#"<meta property="og:audio" content="/s.mp3"/><audio src="https://b.com/t.wav"></audio><audio src="http://127.0.0.1/u.wav"></audio>"#, at: base).map(\.absoluteString), ["https://a.com/s.mp3", "https://b.com/t.wav"])
        for yes in ["https://www.youtube.com/watch?v=1", "https://youtu.be/1", "https://x.com/a/status/1"] { XCTAssertTrue(SoundFinder.isVideoSite(URL(string: yes)!)) }
        for no in ["https://notyoutube.com/1", "https://youtube.com.evil.com/1"] { XCTAssertFalse(SoundFinder.isVideoSite(URL(string: no)!)) }
    }

    func testTheWordsAreFound() {
        let words: [SoundFinder.Heard] = [.init("So", 0, 0.3), .init("do", 0.4, 0.6), .init("it.", 0.6, 0.9), .init("Just", 1.5, 1.8), .init("DO", 1.8, 2), .init("it!", 2, 2.4), .init("Don\u{2019}t", 2.45, 2.7), .init("just", 5, 5.2), .init("do", 5.2, 5.4), .init("it", 5.4, 5.8)]
        XCTAssertEqual(SoundFinder.places(of: "just do it", in: words), [1.5...2.4, 5...5.8])
        XCTAssertEqual(SoundFinder.places(of: "don't", in: words).count, 1)
        XCTAssertTrue(SoundFinder.places(of: "just did it", in: words).isEmpty)
        // Some air, and nothing of the next word.
        let r = SoundFinder.room(1.5...2.4, in: words, of: 6)
        XCTAssertEqual(r.lowerBound, 1.42, accuracy: 0.001)
        XCTAssertEqual(r.upperBound, 2.43, accuracy: 0.001)
    }

    /// Quiet or loud, it comes out the same, without the silence around it.
    func testItIsCutOutAndAsLoudAsTheNext() async throws {
        for level in [Float(0.01), 0.9] {
            let from = try wav("in\(level).wav", seconds: 4, tone: [1..<2.5], level: level), to = dir.appendingPathComponent("out\(level).wav"), made = try FetchedSound.cut(from, to: to)
            XCTAssertEqual(made.seconds, 1.58, accuracy: 0.03)
            XCTAssertEqual(made.from, 0.98, accuracy: 0.02)
            let f = try AVAudioFile(forReading: to), b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: AVAudioFrameCount(f.length))!
            try f.read(into: b)
            XCTAssertEqual(try XCTUnwrap(VoiceCleaner.loudness(Array(UnsafeBufferPointer(start: b.floatChannelData![0], count: Int(b.frameLength))), 48000)), -16, accuracy: 1)
        }
        XCTAssertThrowsError(try FetchedSound.cut(wav("none.wav", seconds: 1, tone: []), to: dir.appendingPathComponent("x.wav")))
    }

    /// The second place is what start asks for, and words that aren't there are refused with what is.
    func testOnlyTheWordsAreKept() async throws {
        let file = try wav("talk.wav", seconds: 8, tone: [1..<2, 5..<6])
        let hear: (URL) async throws -> [SoundFinder.Heard] = { url in
            let long = try await AVURLAsset(url: url).load(.duration).seconds, at = long > 7 ? [1.0, 5] : long > 3 ? [2.0] : [0]
            return at.flatMap { [.init("just", $0, $0 + 0.3), .init("do", $0 + 0.3, $0 + 0.6), .init("it", $0 + 0.6, $0 + 1)] }
        }
        func get(_ p: SoundFinder.Part) async throws -> SoundFinder.File {
            let own = dir.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: own, withIntermediateDirectories: true)
            return try await SoundWeb.ready(file, p, in: own, hear: hear)
        }
        let a = try await get(.init(says: "Just do it")), b = try await get(.init(says: "Just do it", start: 3))
        XCTAssertEqual([a.from, b.from], [0.98, 4.98].map { $0 }, accuracy: 0.03)
        XCTAssertEqual(a.seconds, 1.08, accuracy: 0.1)
        XCTAssertEqual(a.words, "just do it")
        XCTAssertEqual(a.others, [5])
        do { _ = try await get(.init(says: "never said")); XCTFail("it isn't in there") } catch { XCTAssertTrue((error as? JobTrouble)?.text.contains("just do it") == true) }
    }

    /// A sound can't be seen, so it's measured in the finished video.
    func testItIsMeasuredOnTheVideo() async throws {
        let movie = try await DrawnTakes.make(dir, 1, title: "A take", wide: true, seconds: 6)
        let assets = movie.deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("jobs/JOB_1/assets")
        try FileManager.default.createDirectory(at: assets, withIntermediateDirectories: true)
        try FileManager.default.moveItem(at: wav("s.wav", seconds: 2, tone: [0..<2], level: 0.5), to: assets.appendingPathComponent("s.wav"))
        func level(_ volume: Double) async throws -> LayerCheck.Level? {
            var l = Layer(.sound, start: 1, end: 3, by: "JOB_1")
            l.asset = .init(job: "JOB_1", file: "s.wav")
            l.volume = volume
            var (media, t) = try await EditorModel.laidOut(movie)
            t.layers = [l]
            await media.openLayers(t)
            return try await LayerCheck.level(l.id, t, media)
        }
        let loud = try await level(1), low = try await level(0.25), none = try await level(0)
        XCTAssertEqual(try XCTUnwrap(loud).sound, -9, accuracy: 1)
        XCTAssertEqual(try XCTUnwrap(loud).sound - XCTUnwrap(low).sound, 12, accuracy: 0.5)
        XCTAssertNil(none)
        XCTAssertTrue(AgentServer.heard(.init(sound: -10, against: 8)).contains("8 dB louder"))
        XCTAssertTrue(AgentServer.heard(.init(sound: -40, against: -25)).contains("hardly be heard"))
    }

    func testFilesAreKnownByWhatIsInThem() {
        func d(_ b: [UInt8]) -> Data { Data(b + [UInt8](repeating: 0, count: 16)) }
        XCTAssertEqual(SoundWeb.type(d(Array("ID3".utf8))), "mp3")
        XCTAssertEqual(SoundWeb.type(d([0xFF, 0xFB])), "mp3")
        XCTAssertEqual(SoundWeb.type(d(Array("RIFF....WAVE".utf8))), "wav")
        XCTAssertNil(SoundWeb.type(d(Array("<html>".utf8))))
    }

    /// The real sites, and the real speech to text: SOUNDS_TO=/folder swift test --filter SoundFinderTests
    func testTheRealSites() async throws {
        guard let to = ProcessInfo.processInfo.environment["SOUNDS_TO"] else { throw XCTSkip("Set SOUNDS_TO to a folder") }
        let web = SoundFinder.web(), all = try await web.find("shia labeouf just do it")
        for s in all { print("FOUND", s.seconds ?? 0, s.title, s.url) }
        XCTAssertTrue(all.contains { $0.url.contains("myinstants") } && all.contains { $0.url.contains("youtube") })
        for (i, a) in ["https://www.youtube.com/watch?v=ZXsQAXx_ao0", "https://www.myinstants.com/en/instant/shia-labeouf-just-do-it/", "https://www.myinstants.com/media/sounds/shia-just-do-it.mp3"].enumerated() {
            do {
                let f = try await web.fetch(GifFinder.place(a), .init(says: "just do it"))
                print("GOT", i, f.type, f.seconds, "from", f.from, "hears:", f.words ?? "nobody", "also at", f.others)
                try f.data.write(to: URL(fileURLWithPath: to).appendingPathComponent("\(i).\(f.type)"))
            } catch { print("GOT", i, (error as? JobTrouble)?.text ?? "\(error)") }
        }
    }
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, line: line) }
}
