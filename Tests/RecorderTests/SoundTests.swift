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
}
