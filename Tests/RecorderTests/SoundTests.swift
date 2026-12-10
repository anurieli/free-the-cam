import AVFoundation
import XCTest
@testable import Agents
@testable import Capture
@testable import Document
@testable import Interop
@testable import Recorder
@testable import Render

/// Sound: the value a take keeps for how its voice sounds. Nothing is played.
final class SoundTests: XCTestCase {
    func testSoundSavesAndOlderFilesHaveNone() throws {
        var t = Timeline(); t.sound = Sound.builtIn[0]
        let back = try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(t))
        XCTAssertEqual(back.sound, Sound.builtIn[0])
        let data = try JSONEncoder().encode(Timeline())
        var obj = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        obj.removeValue(forKey: "sound")
        let old = try JSONDecoder().decode(Timeline.self, from: JSONSerialization.data(withJSONObject: obj))
        XCTAssertNil(old.sound)
    }

    func testFingerprintIgnoresTheName() {
        var a = Sound.builtIn[0], b = a; b.name = "Mine"
        XCTAssertEqual(a.fingerprint, b.fingerprint)
        a.strength = 0.5
        XCTAssertNotEqual(a.fingerprint, b.fingerprint)
    }

    func testBuiltInSounds() {
        XCTAssertEqual(Sound.builtIn.map(\.name), ["Bright and even", "Lean", "Warm"])
        XCTAssertEqual(Sound.builtIn.map(\.evenness), [1, 0.33, 0])
        XCTAssertTrue(Sound.builtIn.allSatisfy { $0.hasTone && $0.loudness == -14 && $0.strength == 1 })
        XCTAssertEqual(Sound.builtIn[0].target[Sound.bands.firstIndex(of: 3150)!], -1.8)
    }

    func testAWrongTargetHasNoTone() throws {
        let s = try JSONDecoder().decode(Sound.self, from: Data(#"{"target":[1,2,3]}"#.utf8))
        XCTAssertFalse(s.hasTone)
        XCTAssertEqual(s.adjust, Sound.Adjust())
    }

    /// What docs/superpowers/specs/2026-12-09-sound-tab-research/fixture.py prints for the same signal.
    private let expected: [Double] = [-5.0, -0.1, -5.0, 0.8, 15.6, 42.2, -0.6, -9.7, 1.4, 47.1, -1.4, -13.8, -10.1, 43.6, -6.9, -15.5, -23.3, -21.2, 35.7, -20.6, -27.4, 27.1, -20.8, -30.0, -33.3, -35.7]

    func testToneMatchesMeasurePy() throws {
        let x = SoundFixture.signal()
        let tone = try XCTUnwrap(VoiceTone.tone(x, rate: 48000))
        XCTAssertEqual(tone.count, Sound.bands.count)
        for (got, want) in zip(tone, expected) { XCTAssertEqual(got, want, accuracy: 0.2) }
        XCTAssertEqual(try XCTUnwrap(VoiceTone.spread(x, rate: 48000)), 0.0, accuracy: 0.2)
        XCTAssertEqual(VoiceTone.speechSeconds(x, rate: 48000), 30, accuracy: 0.5)
    }

    /// Three 60 s windows with spreads worked out by hand. Each window has 150 blocks of 400 ms; every 5th is silent, so 120 are speech.
    /// Window 1 ramps down 0.1 dB a block (spread 0.8 * 119 * 0.1 = 9.52 dB, which needs the percentile to interpolate).
    /// Window 2 is 24 dB quieter than the others and steady (spread 0). Window 3 is half at 0 dB and half at -6 dB (spread 6).
    /// The middle value is 6. With one gate over the whole signal, window 2 would count as silence and the answer would be 9.52.
    private func spreadSignal() -> [Float] {
        let rate = 48000, block = 19200
        var x = [Float](repeating: 0, count: rate * 180)
        for n in 0..<x.count {
            let b = n / block, w = b / 150, k = b % 150
            var v = 0.0002 * sin(2 * .pi * 60 * Double(n) / Double(rate))
            if k % 5 != 4 {
                let j = k - k / 5
                let db: Double
                switch w {
                case 0: db = -0.1 * Double(j)
                case 1: db = -24
                default: db = j < 60 ? 0 : -6
                }
                v += 0.2 * pow(10, db / 20) * sin(2 * .pi * 1000 * Double(n) / Double(rate))
            }
            x[n] = Float(v)
        }
        return x
    }

    func testSpreadIsTheMiddleOfTheWindows() throws {
        let x = spreadSignal(), win = 48000 * 60
        let each = (0..<3).map { try? XCTUnwrap(VoiceTone.spread(Array(x[($0 * win)..<(($0 + 1) * win)]), rate: 48000)) }
        // 0.01 tells linear interpolation (9.52) from nearest rank (9.50) and from lower or higher (9.60).
        XCTAssertEqual(try XCTUnwrap(each[0]), 9.52, accuracy: 0.01)
        XCTAssertEqual(try XCTUnwrap(each[1]), 0, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(each[2]), 6, accuracy: 0.1)
        XCTAssertEqual(try XCTUnwrap(VoiceTone.spread(x, rate: 48000)), 6, accuracy: 0.1)
        // A take under 60 s is measured whole: the first 40 s of window 1 is 100 blocks, 80 of them speech, so 0.8 * 79 * 0.1 = 6.32 dB.
        XCTAssertEqual(try XCTUnwrap(VoiceTone.spread(Array(x[0..<(48000 * 40)]), rate: 48000)), 6.32, accuracy: 0.01)
    }

    func testSilenceHasNoTone() {
        XCTAssertNil(VoiceTone.tone([Float](repeating: 0, count: 48000 * 10), rate: 48000))
        XCTAssertNil(VoiceTone.tone(Array(SoundFixture.signal().prefix(48000 * 3)), rate: 48000))
    }

    func testEvennessFromSpread() {
        XCTAssertEqual(VoiceTone.evenness(spread: 4.3), 1)
        XCTAssertEqual(VoiceTone.evenness(spread: 8.0), 0.3, accuracy: 0.001)
        XCTAssertEqual(VoiceTone.evenness(spread: 9.7), 0)
    }

    func testReadGivesMonoSamplesOfAFile() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".wav")
        defer { try? FileManager.default.removeItem(at: url) }
        let x = Array(SoundFixture.signal().prefix(48000 * 2))
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count)))
        buffer.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        do { let file = try AVAudioFile(forWriting: url, settings: format.settings); try file.write(from: buffer) }
        let back = try VoiceTone.read(url)
        XCTAssertEqual(back.count, x.count, accuracy: 2)
        XCTAssertEqual(back[24000], x[24000], accuracy: 0.001)
        XCTAssertThrowsError(try VoiceTone.read(FileManager.default.temporaryDirectory.appendingPathComponent("nothing-here.wav")))
    }

    // MARK: Making the processed voice

    private var dir: URL!

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        if let dir { try? FileManager.default.removeItem(at: dir) }
    }

    func testEqIsCappedSmoothedAndLeavesTheEndsAlone() {
        var s = Sound.builtIn[0]; s.target = Sound.bands.map { $0 == 1000 ? 30 : 0 }
        let g = VoiceSound.eq(s, tone: Array(repeating: 0, count: 26))
        XCTAssertEqual(g.max()!, 6, accuracy: 0.001)
        XCTAssertEqual(g[Sound.bands.firstIndex(of: 800)!], 6, accuracy: 0.001)  // smoothed into the neighbour
        XCTAssertEqual(g[0], 0); XCTAssertEqual(g[25], 0)
        XCTAssertEqual(VoiceSound.eq(s, tone: nil), Array(repeating: 0, count: 26))
    }

    func testEqAddsStrengthAndAdjust() {
        var s = Sound.builtIn[0]; s.target = Array(repeating: 4, count: 26); s.strength = 0.5
        s.adjust.air = 3; s.adjust.rumble = -5; s.adjust.box = 20
        let g = VoiceSound.eq(s, tone: Array(repeating: 0, count: 26))
        func at(_ f: Double) -> Double { g[Sound.bands.firstIndex(of: f)!] }
        XCTAssertEqual(at(1000), 2, accuracy: 0.001)
        XCTAssertEqual(at(6300), 5, accuracy: 0.001)
        XCTAssertEqual(at(63), -5, accuracy: 0.001)
        XCTAssertEqual(at(400), 12, accuracy: 0.001)  // held to 12 after the adjust
        XCTAssertEqual(at(16000), 0)
        XCTAssertEqual(VoiceSound.eq(s, tone: nil)[Sound.bands.firstIndex(of: 6300)!], 3, accuracy: 0.001)
    }

    func testAFlatFilterChangesNothing() {
        let x = Array(SoundFixture.speechLike().prefix(48000 * 5))
        let flat = VoiceSound.convolve(x, VoiceSound.design(taps: VoiceSound.taps, rate: 48000) { _ in 1 })
        XCTAssertEqual(flat.count, x.count)
        XCTAssertLessThan(zip(flat, x).map { abs($0 - $1) }.max()!, 1e-4)
        let half = VoiceSound.convolve(x, VoiceSound.design(taps: 255, rate: 48000) { _ in 0.5 })
        XCTAssertLessThan(zip(half, x).map { abs($0 - $1 / 2) }.max()!, 1e-4)
    }

    func testReachableTargetLandsWithin1_5dB() throws {
        let shift = SoundFixture.reachableShift
        XCTAssertTrue(shift.allSatisfy { abs($0) <= 5 })
        XCTAssertTrue(zip(shift, shift.dropFirst()).allSatisfy { abs($0 - $1) <= 2 })
        let x = SoundFixture.speechLike()      // pink-ish formula signal, on and off like speech, 60 s
        let tone = try XCTUnwrap(VoiceTone.tone(x, rate: 48000))
        var s = Sound.builtIn[0]; s.target = zip(tone, shift).map(+)  // every shift within ±5 dB
        var y = x; VoiceSound.process(&y, rate: 48000, sound: s, tone: tone)
        let got = try XCTUnwrap(VoiceTone.tone(y, rate: 48000))
        for (i, f) in Sound.bands.enumerated() where f >= 125 && f <= 10000 { XCTAssertEqual(got[i], s.target[i], accuracy: 1.5, "\(f) Hz") }
    }

    func testSameLengthInSyncAndUnderTheCeiling() throws {
        var x = SoundFixture.speechLike(); x[48000 * 7] = 0.9   // a click to find again
        var y = x; VoiceSound.process(&y, rate: 48000, sound: Sound.builtIn[0], tone: VoiceTone.tone(x, rate: 48000))
        XCTAssertEqual(y.count, x.count)
        XCTAssertEqual(SoundFixture.loudestNear(y, 48000 * 7, within: 480), 48000 * 7, accuracy: 2)
        XCTAssertLessThan(SoundFixture.truePeakDB(y), -1)   // 4x oversampled
        XCTAssertEqual(try XCTUnwrap(VoiceCleaner.loudness(y, 48000)), -14, accuracy: 1)
    }

    func testRenderNeverTouchesTheOriginal() throws {
        let src = try SoundFixture.wav(SoundFixture.speechLike(), in: dir), before = try Data(contentsOf: src)
        let out = dir.appendingPathComponent("out.wav")
        try VoiceSound.render(src, to: out, sound: Sound.builtIn[0], tone: nil)
        XCTAssertEqual(try Data(contentsOf: src), before)
        XCTAssertEqual(try AVAudioFile(forReading: out).length, try AVAudioFile(forReading: src).length)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 2)  // no temp left
        // An existing file is never replaced.
        let made = try Data(contentsOf: out)
        try VoiceSound.render(src, to: out, sound: Sound.builtIn[2], tone: nil)
        XCTAssertEqual(try Data(contentsOf: out), made)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: dir.path).count, 2)
    }

    func testSSoundsAreNoHarsherThanBefore() {
        let x = SoundFixture.speechLike(hiss: true)   // 6 to 9 kHz bursts
        var y = x; VoiceSound.process(&y, rate: 48000, sound: Sound.builtIn[0], tone: VoiceTone.tone(x, rate: 48000))
        XCTAssertLessThanOrEqual(SoundFixture.sibilance(y), SoundFixture.sibilance(x) + 1)  // dB over loudness, 10 ms windows
    }

    func testSSoundsAreNoHarsherWithTheAirRaised() throws {
        let x = SoundFixture.speechLike(hiss: true)
        let tone = try XCTUnwrap(VoiceTone.tone(x, rate: 48000))
        var s = Sound.builtIn[0]; s.target = tone; s.adjust.air = 6; s.adjust.presence = 4
        var y = x; VoiceSound.process(&y, rate: 48000, sound: s, tone: tone)
        XCTAssertLessThanOrEqual(SoundFixture.sibilance(y), SoundFixture.sibilance(x) + 1)
    }

    func testNearlySilentVoiceStillWorks() {
        var y = [Float](repeating: 0.0001, count: 48000 * 3)
        VoiceSound.process(&y, rate: 48000, sound: Sound.builtIn[0], tone: VoiceTone.tone(y, rate: 48000))
        XCTAssertTrue(y.allSatisfy(\.isFinite))
        var silence = [Float](repeating: 0, count: 48000 * 3)
        VoiceSound.process(&silence, rate: 48000, sound: Sound.builtIn[0], tone: nil)
        XCTAssertEqual(silence.map { abs($0) }.max(), 0)
    }
}

/// Samples built from a formula, the same as fixture.py, so Swift and Python measure the same thing.
enum SoundFixture {
    /// 48 kHz, 40 s: tones at 150, 400, 1000, 3000 and 7000 Hz, on for 1.2 s and off for 0.4 s, over a quiet 60 Hz floor.
    static func signal() -> [Float] {
        let rate = 48000, tones: [(Double, Double)] = [(150, 0.2), (400, 0.3), (1000, 0.2), (3000, 0.08), (7000, 0.03)]
        return (0..<(rate * 40)).map { n in
            let t = Double(n) / Double(rate)
            var v = 0.001 * sin(2 * .pi * 60 * t)
            if n % Int(Double(rate) * 1.6) < Int(Double(rate) * 1.2) { for (f, a) in tones { v += a * sin(2 * .pi * f * t) } }
            return Float(v)
        }
    }

    /// 60 s of pink noise from a fixed formula, shaped like speech: phrases of 2.4 s with 0.6 s between, four syllables a second,
    /// phrases up to 4 dB apart, over a quiet room. With `hiss`, two 120 ms bursts of 6 to 9 kHz in each phrase stand in for "s" sounds,
    /// louder than the voice in that band but quieter overall, the way an "s" is.
    static func speechLike(hiss: Bool = false) -> [Float] { hiss ? hissy : plain }
    private static let plain = makeSpeech(hiss: false), hissy = makeSpeech(hiss: true)

    private static func makeSpeech(hiss: Bool) -> [Float] {
        let rate = 48000, n = rate * 60
        var seed: UInt32 = 0x9E37_79B9
        func white() -> Float {
            seed ^= seed << 13; seed ^= seed >> 17; seed ^= seed << 5
            return Float(Double(seed) / Double(UInt32.max) * 2 - 1)
        }
        // Paul Kellet's pink filter.
        var b0: Float = 0, b1: Float = 0, b2: Float = 0
        var x = [Float](repeating: 0, count: n)
        for i in 0..<n {
            let w = white()
            b0 = 0.99765 * b0 + w * 0.0990460; b1 = 0.96300 * b1 + w * 0.2965164; b2 = 0.57000 * b2 + w * 1.0526913
            let pink = (b0 + b1 + b2 + w * 0.1848) * 0.045
            let t = Double(i) / Double(rate), phrase = Int(t / 3), at = t - Double(phrase) * 3
            var voice = 0.0, s = 0.0
            if at < 2.4 {
                let syllable = 0.55 + 0.45 * pow(sin(.pi * 4 * at), 2)
                let level = pow(10, 4 * sin(Double(phrase) * 1.7) / 20)
                voice = syllable * level * min(1, at / 0.02, (2.4 - at) / 0.02)
                if hiss {
                    for start in [0.9, 1.9] where at >= start && at < start + 0.12 {
                        let e = pow(sin(.pi * (at - start) / 0.12), 2)
                        voice *= 1 - 0.7 * e
                        var sum = 0.0
                        for k in 0...30 { sum += sin(2 * .pi * (6000 + 100 * Double(k)) * t + 0.7 * Double(k * k)) }
                        s = e * level * 0.6 * 0.1 * sum / sqrt(31.0 / 2)
                    }
                }
            }
            x[i] = pink * Float(voice) + Float(s) + white() * 0.0003
        }
        return x
    }

    /// Shifts for each band, in dB: a smooth wave, each within 5 dB of 0, neighbours within 2 dB, averaging 0 from 300 Hz to 3 kHz
    /// so a measured tone can hold it. It raises 5 to 10 kHz, so the "s" guard must let a real boost through.
    static let reachableShift: [Double] = {
        let wave = (0..<26).map { i -> Double in 3.5 * sin(2 * Double.pi * Double(i) / 12 + 4) }
        let mid = Sound.bands.indices.filter { Sound.bands[$0] >= 300 && Sound.bands[$0] <= 3000 }
        let mean = mid.map { wave[$0] }.reduce(0, +) / Double(mid.count)
        return wave.map { $0 - mean }
    }()

    /// A 32-bit float WAV of `x` at 48 kHz in `dir`.
    static func wav(_ x: [Float], in dir: URL) throws -> URL {
        let url = dir.appendingPathComponent("in.wav")
        let format = try XCTUnwrap(AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: 48000, channels: 1, interleaved: false))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(x.count)))
        buffer.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { buffer.floatChannelData![0].update(from: $0.baseAddress!, count: x.count) }
        do { let file = try AVAudioFile(forWriting: url, settings: format.settings); try file.write(from: buffer) }
        return url
    }

    /// Where the loudest sample within `within` of `at` is.
    static func loudestNear(_ x: [Float], _ at: Int, within: Int) -> Int {
        (max(0, at - within)...min(x.count - 1, at + within)).max { abs(x[$0]) < abs(x[$1]) }!
    }

    /// The true peak in dBFS, from 4x oversampling with a windowed sinc. Only near loud samples, where it can matter.
    static func truePeakDB(_ x: [Float]) -> Double {
        let reach = 24
        func kernel(_ d: Double) -> [Double] {
            (-reach + 1...reach).map { k in
                let u = Double(k) - d, sinc = u == 0 ? 1 : sin(.pi * u) / (.pi * u)
                return sinc * (0.5 + 0.5 * cos(.pi * u / Double(reach)))
            }
        }
        let phases = [0.25, 0.5, 0.75].map(kernel)
        var peak = Double(x.map { abs($0) }.max() ?? 0)
        for i in reach..<(x.count - reach) where max(abs(x[i]), abs(x[i + 1])) > Float(peak) * 0.5 {
            for p in phases {
                var v = 0.0
                for (j, c) in p.enumerated() { v += c * Double(x[i - reach + 1 + j]) }
                peak = max(peak, abs(v))
            }
        }
        return 20 * log10(max(peak, 1e-12))
    }

    /// How loud the "s" sounds are: the loudest 10 ms of the 4 to 10 kHz band, in dB over the voice's loudness.
    static func sibilance(_ x: [Float]) -> Double {
        let rate = 48000.0
        func biquad(_ low: Bool, _ f: Double) -> (Float) -> Float {
            let w = 2 * Double.pi * f / rate, c = cos(w), alpha = sin(w) / (2 * 0.7071)
            let a0 = 1 + alpha, a1 = -2 * c / a0, a2 = (1 - alpha) / a0
            let b = (low ? [(1 - c) / 2, 1 - c, (1 - c) / 2] : [(1 + c) / 2, -(1 + c), (1 + c) / 2]).map { $0 / a0 }
            var z1 = 0.0, z2 = 0.0
            return { s in
                let v = Double(s), y = b[0] * v + z1
                z1 = b[1] * v - a1 * y + z2
                z2 = b[2] * v - a2 * y
                return Float(y)
            }
        }
        let stages = [biquad(false, 4000), biquad(false, 4000), biquad(true, 10000), biquad(true, 10000)]
        let band = x.map { s in stages.reduce(s) { $1($0) } }
        var loudest: Float = 0
        for start in stride(from: 0, to: band.count - 480, by: 480) {
            let sum = band[start..<(start + 480)].reduce(0) { $0 + $1 * $1 }
            loudest = max(loudest, sqrt(sum / 480))
        }
        return 20 * log10(Double(max(loudest, 1e-9))) - (VoiceCleaner.loudness(x, rate) ?? -70)
    }
}
