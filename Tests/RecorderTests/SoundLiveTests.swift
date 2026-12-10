import AVFoundation
@testable import Document
@testable import Recorder
@testable import Render
@testable import Transcription
import XCTest

/// Faster sliders: the preview put on top while a slider moves, the stretches made exactly ahead of the playhead,
/// and the whole voice that is stopped for a newer change. Nothing here makes a sound: everything is in memory or in files.
final class SoundLiveTests: XCTestCase {
    private var dir: URL!
    private let rate = 48000.0

    override class func setUp() {
        super.setUp()
        let own = FileManager.default.temporaryDirectory.appendingPathComponent("RecorderTests-Caches-\(ProcessInfo.processInfo.processIdentifier)")
        EditorModel.caches = own
        Transcript.folder = own
    }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir {
            SoundFixture.clearCaches(for: dir)
            try? FileManager.default.removeItem(at: dir)
        }
    }

    // MARK: Helpers

    /// The largest difference between two signals, in dB of full scale.
    private func difference(_ a: ArraySlice<Float>, _ b: ArraySlice<Float>) -> Double {
        XCTAssertEqual(a.count, b.count)
        var most: Float = 0
        for (x, y) in zip(a, b) { most = max(most, abs(x - y)) }
        return 20 * log10(Double(max(most, 1e-12)))
    }

    private func rms(_ x: ArraySlice<Float>) -> Double {
        sqrt(x.reduce(0.0) { $0 + Double($1) * Double($1) } / Double(max(1, x.count)))
    }

    private func sine(_ hz: Double, seconds: Double, level: Float = 0.25) -> [Float] {
        (0..<Int(rate * seconds)).map { level * Float(sin(2 * .pi * hz * Double($0) / rate)) }
    }

    /// The whole voice with `sound`, as the editor makes it.
    private func whole(_ x: [Float], _ sound: Sound, tone: [Double]?) -> [Float] {
        var y = x
        VoiceSound.process(&y, rate: rate, sound: sound, tone: tone)
        return y
    }

    private var hissy: [Float] { SoundFixture.speechLike(hiss: true) }

    /// Sounds that cover each path: Clean's compressor (evenness 0), the sound's compressor, the correction, and the "s" guard.
    private func sounds() -> [Sound] {
        var flat = Sound()
        flat.evenness = 0
        var some = Sound.builtIn[0]
        some.evenness = 0.33
        var bright = Sound()
        bright.evenness = 1
        bright.adjust.presence = 6
        bright.adjust.air = 8
        return [flat, some, bright]
    }

    // MARK: The preview filter

    /// The preview's tone change lands within 1 dB of what is asked for at every band from 125 Hz to 10 kHz,
    /// on the solved response and on a sine run through the filter itself.
    func testPreviewFilterMatchesAtBandCenters() {
        let want = Sound.bands.indices.map { 6 * sin(Double($0) * 0.9) }
        let delta = LiveVoice.Delta(bands: LiveVoice.solve(want), gain: 0)
        for (i, hz) in Sound.bands.enumerated() where hz >= 125 && hz <= 10000 {
            XCTAssertEqual(LiveVoice.response(delta, at: hz), want[i], accuracy: 1, "solved response at \(hz) Hz")
            let filter = LiveVoice.Filter(rate: rate, channels: 1)
            filter.set(delta)
            var x = sine(hz, seconds: 1)
            let before = rms(x[24000...])
            x.withUnsafeMutableBufferPointer { b in filter.run({ _ in b.baseAddress }, frames: b.count) }
            let got = 20 * log10(rms(x[24000...]) / before)
            XCTAssertEqual(got, want[i], accuracy: 1, "filtered sine at \(hz) Hz")
        }
    }

    /// Nothing asked: the voice comes out exactly as it went in, filter and tap both.
    func testZeroDeltaIsBitExact() {
        let x = Array(hissy.prefix(48000))
        let filter = LiveVoice.Filter(rate: rate, channels: 1)
        filter.set(nil)
        var y = x
        y.withUnsafeMutableBufferPointer { b in filter.run({ _ in b.baseAddress }, frames: b.count) }
        XCTAssertEqual(y, x)
        filter.set(.none)
        y.withUnsafeMutableBufferPointer { b in filter.run({ _ in b.baseAddress }, frames: b.count) }
        XCTAssertEqual(y, x)
        let live = LiveVoice()
        live.publish(on: true, segments: [.init(out: 0, count: x.count, wav: 0, source: 0)], stretches: [], stretchDelta: nil, fileDelta: nil)
        XCTAssertEqual(live.play([x], start: 0).out[0], x)
        live.publish(on: false, segments: [], stretches: [], stretchDelta: nil, fileDelta: .init(bands: LiveVoice.solve(Array(repeating: 3, count: 26)), gain: 2))
        XCTAssertEqual(live.play([x], start: 0).out[0], x, "off: nothing on top")
    }

    /// A change while it plays moves over a few milliseconds (half a dB each), so it never clicks.
    func testChangeMidStreamStaysWithinTheRamp() {
        let filter = LiveVoice.Filter(rate: rate, channels: 1)
        var x = sine(1000, seconds: 0.2)
        let input = x
        let change = 4800  // 100 ms in, in the middle of a buffer
        x.withUnsafeMutableBufferPointer { b in
            filter.run({ _ in b.baseAddress }, frames: change)
            filter.set(.init(bands: LiveVoice.solve(Array(repeating: 0, count: 26)), gain: 6))
            filter.run({ _ in b.baseAddress! + change }, frames: b.count - change)
        }
        XCTAssertEqual(Array(x[..<change]), Array(input[..<change]), "before the change nothing moves")
        // Gain in each millisecond after the change: it climbs at most about half a dB a millisecond, and reaches 6 dB.
        var last = 0.0
        for ms in 0..<30 {
            let a = change + ms * 48, b = a + 48
            let gain = 20 * log10(rms(x[a..<b]) / rms(input[a..<b]))
            XCTAssertLessThanOrEqual(gain - last, 0.8, "ms \(ms)")
            last = gain
        }
        XCTAssertEqual(last, 6, accuracy: 0.1)
        // No jump between samples bigger than the sine's own steepest step at the louder level.
        let steepest = 0.25 * Float(2 * Double.pi * 1000 / rate) * 2 * 1.05
        for i in 1..<x.count { XCTAssertLessThan(abs(x[i] - x[i - 1]), steepest) }
    }

    /// The preview adds nothing when the sound asked for is the one the voice was made with.
    func testNoDeltaForTheSameSound() {
        for s in sounds() { XCTAssertNil(LiveVoice.delta(asked: s, made: s, tone: VoiceTone.tone(hissy, rate: rate))) }
        var louder = Sound()
        louder.loudness = -12
        let d = LiveVoice.delta(asked: louder, made: Sound(), tone: nil)
        XCTAssertEqual(d?.gain ?? 0, 2, accuracy: 0.01)
    }

    // MARK: Stretches

    /// A stretch is the whole voice there: for each compressor and the "s" guard, from the start, mid-word, and at the end,
    /// and two stretches side by side join with no jump.
    func testStretchEqualsTheWholeVoice() throws {
        let x = hissy, tone = VoiceTone.tone(x, rate: rate)
        let take = VoiceSound.Take(x, rate: rate)
        var guarded = false
        for sound in sounds() {
            let all = whole(x, sound, tone: tone)
            if try take.numbers(sound, tone: tone, stop: .init()).guards { guarded = true }
            // 3.95 s is in a word, in the middle of an "s"; the last starts 10 s before the end.
            for start in [0, Int(3.95 * rate), Int(20.37 * rate), x.count - Int(10 * rate)] {
                let r = start..<min(x.count, start + Int(10 * rate))
                let s = try take.stretch(r, sound: sound, tone: tone, stop: .init())
                let d = difference(s[...], all[r])
                print("STRETCH evenness \(sound.evenness) from \(start): \(d) dB")
                XCTAssertLessThan(d, -60, "evenness \(sound.evenness), from \(start)")
                XCTAssertEqual(20 * log10(rms(s[...]) / rms(all[r])), 0, accuracy: 0.5)
            }
            let a = Int(31.3 * rate), b = a + Int(4 * rate), c = b + Int(4 * rate)
            let joined = try take.stretch(a..<b, sound: sound, tone: tone, stop: .init()) + take.stretch(b..<c, sound: sound, tone: tone, stop: .init())
            XCTAssertLessThan(difference(joined[...], all[a..<c]), -60, "join")
        }
        XCTAssertTrue(guarded, "one sound runs the guard on \"s\" sounds")
    }

    /// A stretch that spans a cut plays each side from its own place in the recording, through the tap as the player
    /// gives it buffers: what comes out is the whole voice across the cut.
    func testStretchAcrossACutPlaysTheWholeVoice() throws {
        let x = hissy, tone = VoiceTone.tone(x, rate: rate), sound = sounds()[1]
        let all = whole(x, sound, tone: tone)
        let take = VoiceSound.Take(x, rate: rate)
        // The composition: 0 to 5 s of the recording, then a cut to 12 s, 5 s more.
        let segments = [LiveVoice.Segment(out: 0, count: 240_000, wav: 0, source: 0), .init(out: 240_000, count: 240_000, wav: 0, source: 576_000)]
        let parts = LiveVoice.sources(segments, out: Int(3.5 * rate), count: Int(10 * rate))
        XCTAssertEqual(parts.count, 2)
        let stretches = try parts.map { LiveVoice.Stretch(wav: $0.wav, start: $0.range.lowerBound, samples: try take.stretch($0.range, sound: sound, tone: tone, stop: .init())) }
        let live = LiveVoice()
        live.publish(on: true, segments: segments, stretches: stretches, stretchDelta: nil, fileDelta: nil)
        // The voice file that plays: the recording as it was, cut.
        let playing = Array(x[0..<240_000]) + Array(x[576_000..<816_000])
        let expected = Array(all[0..<240_000]) + Array(all[576_000..<816_000])
        var out: [Float] = [], state: AnyObject?
        var at = Int(3.5 * rate)
        while at < 480_000 {
            let n = min(2260, 480_000 - at)
            let got = live.play([Array(playing[at..<(at + n)])], start: at, state: state)
            out += got.out[0]
            state = got.state
            at += n
        }
        let from = Int(3.5 * rate), fade = 480
        XCTAssertEqual(live.covered(from: from, limit: 480_000), 480_000)
        // After the first 10 ms, where it fades in from the voice file: exact, across the cut and up to the end.
        XCTAssertLessThan(difference(out[fade...], expected[(from + fade)...]), -60)
    }

    /// A short part put in is made with the main take's tone, as the whole voice of that part is.
    func testStretchOfAShortInsertUsesTheMainTone() throws {
        let main = hissy, mainTone = VoiceTone.tone(main, rate: rate)
        let part = Array(SoundFixture.speechLike().suffix(Int(6 * rate))).map { $0 * 0.7 }
        let sound = sounds()[2]
        let all = whole(part, sound, tone: mainTone)
        let take = VoiceSound.Take(part, rate: rate)
        let s = try take.stretch(Int(1.3 * rate)..<part.count, sound: sound, tone: mainTone, stop: .init())
        XCTAssertLessThan(difference(s[...], all[Int(1.3 * rate)...]), -60)
        // The editor gives a part the main take's tone.
        let m = try SoundFixture.wav(main, in: dir, name: "main.wav"), p = try SoundFixture.wav(part, in: dir, name: "part.wav")
        let mainBytes = Int64(try XCTUnwrap(m.resourceValues(forKeys: [.fileSizeKey]).fileSize))
        XCTAssertEqual(EditorModel.soundTone(for: p, main: m), EditorModel.tone(of: m, bytes: mainBytes))
    }

    /// The next 10 seconds of a 10 minute take: measured with the sound once, then each stretch on its own.
    /// Run with `swift test -c release` for the figures in the report; a debug build is far slower and only prints them.
    func testTenSecondsOfATenMinuteTakeIsQuick() throws {
        #if DEBUG
        try XCTSkipUnless(ProcessInfo.processInfo.environment["SOUND_TIMING"] != nil, "timed in a release build: swift test -c release")
        #endif
        let ten = Array((0..<10).map { _ in hissy }.joined())
        let tone = VoiceTone.tone(Array(ten.prefix(Int(60 * rate))), rate: rate)
        var clock = Date()
        let take = VoiceSound.Take(ten, rate: rate)
        let read = Date().timeIntervalSince(clock)
        var sound = Sound.builtIn[0]
        sound.adjust.air = 3
        clock = Date()
        try take.prepare(sound, tone: tone, stop: .init())
        let measure = Date().timeIntervalSince(clock)
        let r = Int(301.7 * rate)..<Int(311.7 * rate)
        clock = Date()
        _ = try take.stretch(r, sound: sound, tone: tone, stop: .init())
        let stretch = Date().timeIntervalSince(clock)
        print("TIMING 10 min take: read and lift \(read) s, measure a new sound \(measure) s, 10 s stretch \(stretch) s")
        #if !DEBUG
        XCTAssertLessThan(stretch, 0.3)
        #endif
    }

    /// A stopped render leaves nothing: no voice, no half-written file.
    func testAStoppedRenderLeavesNothing() throws {
        let wav = try SoundFixture.wav(hissy, in: dir)
        let target = dir.appendingPathComponent("out.wav"), stop = VoiceSound.Stop()
        stop.stop()
        XCTAssertThrowsError(try VoiceSound.render(wav, to: target, sound: Sound(), tone: nil, stop: stop)) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path), ["in.wav"])
    }

    // MARK: In the editor

    /// A newer change stops the voice being made at once: no file for the first sound, nothing half-made, the newest in place,
    /// and a file an export holds survives.
    @MainActor func testANewerChangeStopsTheVoiceBeingMade() async throws {
        let edit = try await SoundFixture.editor(in: dir)
        defer { edit.close() }
        let stem = SoundFixture.stem(dir)
        func made() throws -> [String] { try FileManager.default.contentsOfDirectory(atPath: EditorModel.caches.path).filter { $0.hasPrefix(stem) } }
        edit.choose(sound: Sound.builtIn[0])
        try await edit.voiceReady()
        await edit.pruning?.value
        let held = edit.media!.voiceFiles[0], release = EditorModel.hold([held])
        defer { release() }
        var first = Sound.builtIn[1], second = Sound.builtIn[1]
        first.adjust.air = 2
        second.adjust.air = 4
        edit.choose(sound: first)
        XCTAssertEqual(edit.makingVoice?.sound, first)
        edit.choose(sound: second)
        XCTAssertEqual(edit.makingVoice?.sound, second, "the newest starts at once")
        XCTAssertFalse(edit.ready)
        try await edit.voiceReady()
        await edit.pruning?.value
        let wav = try XCTUnwrap(edit.take.wav), bytes = Int64(try XCTUnwrap(wav.resourceValues(forKeys: [.fileSizeKey]).fileSize))
        let firstFile = EditorModel.voiceURL(for: wav, bytes: bytes, .init(clean: true, sound: first), main: wav)
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstFile.path), "never made for the first")
        XCTAssertTrue(EditorModel.same([edit.media!.voiceFiles[0]], [EditorModel.voiceURL(for: wav, bytes: bytes, .init(clean: true, sound: second), main: wav)]))
        XCTAssertTrue(FileManager.default.fileExists(atPath: held.path), "the held file survives")
        let temps = try FileManager.default.contentsOfDirectory(atPath: EditorModel.caches.path).filter { UUID(uuidString: ($0 as NSString).deletingPathExtension) != nil }
        XCTAssertEqual(temps, [], "nothing half-written")
        XCTAssertFalse(try made().isEmpty)
    }

    /// Not ready to export until the whole voice is made; then the voice it exports is the full render, bit for bit.
    @MainActor func testExportWaitsForTheWholeVoice() async throws {
        let edit = try await SoundFixture.editor(in: dir)
        defer { edit.close() }
        var sound = Sound.builtIn[2]
        sound.adjust.presence = 3
        edit.choose(sound: sound)
        XCTAssertFalse(edit.ready)
        XCTAssertTrue(edit.soundUpdating)
        try await edit.voiceReady()
        XCTAssertTrue(edit.ready)
        XCTAssertFalse(edit.soundUpdating)
        let wav = try XCTUnwrap(edit.take.wav)
        let fresh = dir.appendingPathComponent("fresh.wav")
        try VoiceSound.render(wav, to: fresh, sound: sound, tone: EditorModel.soundTone(for: wav, main: wav))
        XCTAssertEqual(try Data(contentsOf: edit.media!.voiceFiles[0]), try Data(contentsOf: fresh))
    }

    /// The preview puts nothing on top when the sound is the one playing, while peeking, with Voice off, or before
    /// the playing voice has any sound; a slider moved puts the difference on top.
    @MainActor func testWhenThePreviewIsOn() async throws {
        let edit = try await SoundFixture.editor(in: dir)
        defer { edit.close() }
        edit.choose(sound: Sound.builtIn[0])
        XCTAssertTrue(edit.liveVoice.published.on)
        XCTAssertNil(edit.liveVoice.published.fileDelta, "the playing voice has no sound yet")
        try await edit.voiceReady()
        XCTAssertEqual(edit.itemVoice?.sound, Sound.builtIn[0])
        XCTAssertNil(edit.liveVoice.published.fileDelta, "the same sound")
        edit.dragSound { $0.adjust.air = 6 }
        XCTAssertNotNil(edit.liveVoice.published.fileDelta, "a slider moved")
        XCTAssertFalse(edit.cleaning, "the whole voice is made when the slider is let go, not during the drag")
        edit.peekSound(true)
        XCTAssertFalse(edit.liveVoice.published.on, "peeking")
        edit.peekSound(false)
        edit.endSound("Air")
        await edit.stretchesReady()
        try await edit.voiceReady()
        XCTAssertNil(edit.liveVoice.published.fileDelta)
        edit.change("Voice Off") { $0.voiceOn = false }
        XCTAssertFalse(edit.liveVoice.published.on, "Voice off")
    }

    /// The stretches for the next 10 seconds are made at a change, of the sound asked for, and go once the whole voice plays.
    @MainActor func testStretchesAreMadeAndDropped() async throws {
        let edit = try await SoundFixture.editor(in: dir)
        defer { edit.close() }
        edit.choose(sound: Sound.builtIn[0])
        try await edit.voiceReady()
        var changed = Sound.builtIn[0]
        changed.adjust.body = 4
        edit.choose(sound: changed)
        await edit.stretchesReady()
        if edit.cleaning {  // made before the whole voice: they cover the 6 s take from the playhead
            XCTAssertEqual(edit.stretchSound, changed)
            XCTAssertFalse(edit.liveVoice.published.stretches.isEmpty)
            XCTAssertEqual(edit.liveVoice.covered(from: 0, limit: 6 * 48000), 6 * 48000)
        }
        try await edit.voiceReady()
        XCTAssertEqual(edit.itemVoice?.sound, changed)
        XCTAssertTrue(edit.liveVoice.published.stretches.isEmpty, "the whole voice plays")
        XCTAssertNil(edit.stretchSound)
    }

    /// The tap in the real playback chain, read offline (no sound): a stretch published plays in place of the voice file.
    @MainActor func testTheTapPlaysTheStretches() async throws {
        let edit = try await SoundFixture.editor(in: dir)
        defer { edit.close() }
        let media = try XCTUnwrap(edit.media)
        let live = LiveVoice()
        let pieces = media.pieces(edit.timeline)
        let built = try media.build(edit.timeline, pieces: pieces, picture: false, voice: true, live: live)
        XCTAssertEqual(built.wavs.count, 1)
        let total = built.voiceMap.reduce(0) { $0 + $1.count }
        XCTAssertEqual(Double(total) / rate, media.length, accuracy: 0.01)
        let flat = LiveVoice.Stretch(wav: 0, start: 0, samples: Array(repeating: 0.1, count: total))
        live.publish(on: true, segments: built.voiceMap, stretches: [flat], stretchDelta: nil, fileDelta: nil)
        let reader = try AVAssetReader(asset: built.asset)
        let output = AVAssetReaderAudioMixOutput(audioTracks: built.asset.tracks(withMediaType: .audio), audioSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true, AVLinearPCMIsNonInterleaved: false,
            AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1])
        output.audioMix = built.mix
        reader.add(output)
        XCTAssertTrue(reader.startReading())
        var samples: [Float] = []
        while let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
            var length = 0
            var pointer: UnsafeMutablePointer<CChar>?
            CMBlockBufferGetDataPointer(block, atOffset: 0, lengthAtOffsetOut: nil, totalLengthOut: &length, dataPointerOut: &pointer)
            pointer?.withMemoryRebound(to: Float.self, capacity: length / 4) { samples += UnsafeBufferPointer(start: $0, count: length / 4) }
        }
        XCTAssertGreaterThan(samples.count, Int(5 * rate))
        // Past the fade in, the stretch plays: 0.1 at the take's volume.
        let middle = samples[Int(1 * rate)..<Int(5 * rate)]
        XCTAssertEqual(Double(middle.min() ?? 0), 0.1 * edit.timeline.volume, accuracy: 0.001)
        XCTAssertEqual(Double(middle.max() ?? 0), 0.1 * edit.timeline.volume, accuracy: 0.001)
    }
}
