import XCTest
@testable import Document
@testable import Render

/// The sound presets folder. Never touches the real Application Support folder or the real Trash.
final class SoundsTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")
    private var wasFolder = Sounds.folder
    private var wasTrash = Sounds.trash
    private var bin: URL { dir.appendingPathComponent("Trash") }

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        wasFolder = Sounds.folder; wasTrash = Sounds.trash
        Sounds.folder = dir.appendingPathComponent("Sounds")
        let bin = self.bin
        Sounds.trash = { file in
            try FileManager.default.createDirectory(at: bin, withIntermediateDirectories: true)
            try FileManager.default.moveItem(at: file, to: bin.appendingPathComponent(file.lastPathComponent))
        }
    }

    override func tearDown() {
        Sounds.folder = wasFolder; Sounds.trash = wasTrash
        try? FileManager.default.removeItem(at: dir)
    }

    private func write(_ text: String, _ name: String) throws {
        try FileManager.default.createDirectory(at: Sounds.folder, withIntermediateDirectories: true)
        try Data(text.utf8).write(to: Sounds.folder.appendingPathComponent(name))
    }

    func testSaveNeverOverwritesAndCleansNames() throws {
        XCTAssertEqual(try Sounds.save(Sound.builtIn[0], named: "Nate Herk"), "Nate Herk")
        XCTAssertEqual(try Sounds.save(Sound.builtIn[0], named: "Nate Herk"), "Nate Herk")
        XCTAssertEqual(try Sounds.save(Sound.builtIn[1], named: "Nate Herk"), "Nate Herk 2")
        XCTAssertEqual(try Sounds.save(Sound.builtIn[1], named: "../a/b"), "-a-b")
        XCTAssertEqual(try Sounds.save(Sound.builtIn[1], named: "Warm"), "Warm 2")
        XCTAssertEqual(try Sounds.save(Sound.builtIn[1], named: "none"), "none 2")
        XCTAssertEqual(try Sounds.save(Sound.builtIn[2], named: "///"), "---")
        XCTAssertEqual(try Sounds.save(Sound.builtIn[2], named: "..."), "Sound")
        XCTAssertEqual(try Sounds.save(Sound.builtIn[0], named: String(repeating: "x", count: 200)).count, 80)
        XCTAssertEqual(Sounds.load("Nate Herk")?.name, "Nate Herk")
        let files = try FileManager.default.contentsOfDirectory(atPath: Sounds.folder.path)
        XCTAssertTrue(files.allSatisfy { $0.hasSuffix(".json") && !$0.contains("/") })
    }

    func testRenameDeleteAndRestore() throws {
        _ = try Sounds.save(Sound.builtIn[0], named: "Mine")
        XCTAssertEqual(try Sounds.rename("Mine", to: "Podcast"), "Podcast")
        XCTAssertEqual(Sounds.names, ["Podcast"])
        XCTAssertEqual(try Sounds.rename("Podcast", to: "Podcast"), "Podcast")
        XCTAssertEqual(Sounds.names, ["Podcast"])
        _ = try Sounds.save(Sound.builtIn[1], named: "Other")
        XCTAssertEqual(try Sounds.rename("Other", to: "Podcast"), "Podcast 2")
        XCTAssertThrowsError(try Sounds.rename("Gone", to: "X"))
        let bytes = try Sounds.delete("Podcast")
        XCTAssertFalse(Sounds.names.contains("Podcast"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: bin.appendingPathComponent("Podcast.json").path))
        XCTAssertEqual(try Sounds.restore(bytes, named: "Podcast"), "Podcast")
        XCTAssertEqual(Sounds.load("Podcast")?.target, Sound.builtIn[0].target)
        XCTAssertThrowsError(try Sounds.delete("Gone"))
        XCTAssertThrowsError(try Sounds.restore(Data("nope".utf8), named: "X"))
    }

    func testBrokenFilesAreSkipped() throws {
        try write("{nope", "Bad.json")
        try write(#"{"target":[1],"future":true}"#, "Odd.json")
        try write(String(repeating: " ", count: 70_000) + "{}", "Big.json")
        try write("{}", "Note.txt")
        XCTAssertNil(Sounds.load("Bad"))
        XCTAssertNil(Sounds.load("Big"))
        XCTAssertNil(Sounds.load("../Bad"))
        XCTAssertEqual(Sounds.load("Odd")?.hasTone, false)
        XCTAssertEqual(Sounds.names, ["Odd"])
    }

    func testHandEditedValuesAreHeldInRange() throws {
        try write(#"{"strength":1e300,"evenness":-5,"loudness":-400,"adjust":{"air":99,"rumble":-1e300},"target":[1e300,-1e300]}"#, "Wild.json")
        try write(#"{"strength":1e999,"loudness":1e999}"#, "Huge.json")
        let wild = try XCTUnwrap(Sounds.load("Wild"))
        XCTAssertEqual(wild.strength, 1); XCTAssertEqual(wild.evenness, 0); XCTAssertEqual(wild.loudness, -30)
        XCTAssertEqual(wild.adjust.air, 12); XCTAssertEqual(wild.adjust.rumble, -12)
        XCTAssertEqual(wild.target, [200, -200])
        XCTAssertFalse(wild.fingerprint.isEmpty)
        if let huge = Sounds.load("Huge") {
            XCTAssertEqual(huge.strength, 1); XCTAssertEqual(huge.loudness, -14); XCTAssertFalse(huge.fingerprint.isEmpty)
        }
        var odd = Sound(); odd.strength = .nan; odd.target = [.infinity, 1e300]; odd.loudness = -.infinity
        XCTAssertFalse(odd.fingerprint.isEmpty)
        let bare = try JSONDecoder().decode(Sound.self, from: Data(#"{"strength":2}"#.utf8))
        XCTAssertEqual(bare.strength, 1); XCTAssertEqual(bare.loudness, -14)
    }

    func testFromRecordingNeedsTalking() throws {
        let talk = try SoundFixture.wav(SoundFixture.speechLike(), in: dir)
        let made = try Sounds.fromRecording(talk)
        XCTAssertTrue(made.hasTone); XCTAssertEqual(made.loudness, -14); XCTAssertEqual(made.strength, 1)
        XCTAssertEqual(made.name, "in"); XCTAssertTrue((0...1).contains(made.evenness))
        let short = try SoundFixture.wav(Array(SoundFixture.speechLike().prefix(48000 * 20)), in: dir)
        XCTAssertThrowsError(try Sounds.fromRecording(short)) {
            XCTAssertEqual(($0 as? RecorderError)?.message, "That file has less than 30 seconds of clear talking, so there's nothing to match.")
        }
        XCTAssertThrowsError(try Sounds.fromRecording(dir.appendingPathComponent("nothing.wav"))) {
            XCTAssertEqual(($0 as? RecorderError)?.message, "That file has no sound Free the Cam can read.")
        }
    }
}
