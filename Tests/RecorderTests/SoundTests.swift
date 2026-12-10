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
}
