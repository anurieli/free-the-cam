import CoreGraphics
import XCTest
@testable import Assist
@testable import Document
@testable import Recorder
@testable import Render

/// What he says is off with a room, kept with the room's files. Never the real folders: both stores point at a temporary one.
final class RoomFeedbackTests: XCTestCase {
    private var temp: URL!
    private var real: (rooms: URL, feedback: URL)?
    private let fm = FileManager.default

    override func setUp() {
        temp = fm.temporaryDirectory.appendingPathComponent("room-feedback-" + UUID().uuidString)
        real = (Rooms.folder, RoomFeedback.folder)
        Rooms.folder = temp.appendingPathComponent("Rooms")
        RoomFeedback.folder = temp.appendingPathComponent("Room feedback")
    }

    override func tearDown() {
        if let real {
            Rooms.folder = real.rooms
            RoomFeedback.folder = real.feedback
        }
        try? fm.removeItem(at: temp)
    }

    // MARK: Helpers

    private func picture(_ w: Int, _ h: Int, red: Double) -> CGImage {
        let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(red: red, green: 0.4, blue: 0.2, alpha: 1)
        c.fill(CGRect(x: 0, y: 0, width: w, height: h))
        c.setFillColor(red: 0.1, green: 0.1, blue: red, alpha: 1)
        c.fill(CGRect(x: w / 4, y: h / 4, width: w / 2, height: h / 2))
        return c.makeImage()!
    }

    /// A saved room, with a desk and a matte when `layers`.
    private func room(_ name: String = "Office", words: String = "a library", layers: Bool = true) throws -> Rooms.Saved {
        let room = Room(name: name, frame: .init(x: 0.25, y: 0.2, width: 0.5, height: 0.6), desk: layers ? 0.7 : nil, camera: .init(width: 1920, height: 1080), size: .small, words: words, model: "a-model")
        return try Rooms.save(room, image: picture(96, 54, red: 0.9), desk: layers ? picture(96, 54, red: 0.5) : nil, matte: layers ? picture(96, 54, red: 0.1) : nil, reference: picture(64, 36, red: 0.7))
    }

    /// A moment on this Mac's own clock, so the folder's name is known.
    private func at(_ hour: Int, _ minute: Int, _ second: Int) -> Date {
        Calendar.current.date(from: DateComponents(year: 2026, month: 12, day: 12, hour: hour, minute: minute, second: second))!
    }

    /// Every file under `dir`, with its bytes.
    private func files(_ dir: URL) throws -> [String: Data] {
        var out: [String: Data] = [:]
        for name in try fm.contentsOfDirectory(atPath: dir.path) { out[name] = try Data(contentsOf: dir.appendingPathComponent(name)) }
        return out
    }

    // MARK: Saving

    func testSaveWritesTheNoteAndCopiesTheRoomsFiles() throws {
        let saved = try room()
        let before = try files(saved.folder)
        let kept = try RoomFeedback.save("  The mic stand is drawn too thick.\nThe desk is cut off.\n", about: saved, prompt: "everything KIE is told", take: "REC_1.mov", time: 12.5, app: "1.38", date: at(14, 3, 5))

        XCTAssertEqual(kept.folder.deletingLastPathComponent().standardizedFileURL, RoomFeedback.folder.standardizedFileURL)
        XCTAssertEqual(kept.folder.lastPathComponent, "2026-12-12 14.03.05 Office")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: kept.folder.appendingPathComponent("feedback.json"))) as? [String: Any])
        XCTAssertEqual(json["schema"] as? String, "freethecam.roomfeedback/1")
        XCTAssertEqual(json["note"] as? String, "The mic stand is drawn too thick.\nThe desk is cut off.", "his words, trimmed at the ends only")
        XCTAssertEqual(json["take"] as? String, "REC_1.mov")
        XCTAssertEqual(json["time"] as? Double, 12.5)
        XCTAssertEqual(json["prompt"] as? String, "everything KIE is told")
        XCTAssertEqual(json["app"] as? String, "1.38")
        let date = try XCTUnwrap(json["date"] as? String)
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        XCTAssertEqual(try XCTUnwrap(iso.date(from: date)).timeIntervalSince1970, at(14, 3, 5).timeIntervalSince1970, accuracy: 0.001, "ISO 8601")
        let about = try XCTUnwrap(json["room"] as? [String: Any])
        XCTAssertEqual(about["id"] as? String, saved.id.uuidString)
        XCTAssertEqual(about["name"] as? String, "Office")
        XCTAssertEqual(about["size"] as? String, "small")
        XCTAssertEqual(about["words"] as? String, "a library")
        XCTAssertEqual(about["model"] as? String, "a-model")
        XCTAssertEqual(about["camera"] as? [String: Int], ["width": 1920, "height": 1080])

        // The room's files, byte for byte.
        let copied = try files(kept.folder)
        XCTAssertEqual(Set(copied.keys), ["feedback.json", "room.png", "frame.jpg", "desk.png", "matte.png", "room.json"])
        XCTAssertEqual(copied["room.png"], before["room.png"])
        XCTAssertEqual(copied["frame.jpg"], before["reference.jpg"])
        XCTAssertEqual(copied["desk.png"], before["desk.png"])
        XCTAssertEqual(copied["matte.png"], before["matte.png"])
        XCTAssertEqual(copied["room.json"], before["room.json"])

        // What came back is what is in the file.
        XCTAssertEqual(kept.note.note, "The mic stand is drawn too thick.\nThe desk is cut off.")
        XCTAssertEqual(kept.note.room.id, saved.id)
        XCTAssertEqual(RoomFeedback.all().map(\.note), [kept.note])
    }

    func testTheSavedRoomIsNotTouched() throws {
        let saved = try room()
        let before = try files(saved.folder)
        let stamps = try before.keys.map { try fm.attributesOfItem(atPath: saved.folder.appendingPathComponent($0).path)[.modificationDate] as? Date }
        _ = try RoomFeedback.save("The light is off.", about: saved, prompt: "p", take: nil, time: nil, app: nil)
        _ = try RoomFeedback.save("Still off.", about: saved, prompt: "p", take: nil, time: nil, app: nil)
        XCTAssertEqual(try files(saved.folder), before, "the same files with the same bytes")
        XCTAssertEqual(try before.keys.map { try fm.attributesOfItem(atPath: saved.folder.appendingPathComponent($0).path)[.modificationDate] as? Date }, stamps, "never written again")
        XCTAssertEqual(Rooms.all().map(\.id), [saved.id])
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: Rooms.folder.path), [saved.id.uuidString], "nothing is added beside the rooms")
    }

    func testTwoSavesInTheSameSecondMakeTwoFolders() throws {
        let saved = try room()
        let first = try RoomFeedback.save("The mic is too thick.", about: saved, prompt: "p", take: nil, time: nil, app: nil, date: at(9, 0, 0))
        let second = try RoomFeedback.save("The desk is cut off.", about: saved, prompt: "p", take: nil, time: nil, app: nil, date: at(9, 0, 0))
        XCTAssertEqual(first.folder.lastPathComponent, "2026-12-12 09.00.00 Office")
        XCTAssertEqual(second.folder.lastPathComponent, "2026-12-12 09.00.00 Office 2")
        XCTAssertEqual(try JSONDecoder.feedback.decode(RoomFeedback.Note.self, from: Data(contentsOf: first.folder.appendingPathComponent("feedback.json"))).note, "The mic is too thick.", "the first is as it was")
        XCTAssertEqual(try JSONDecoder.feedback.decode(RoomFeedback.Note.self, from: Data(contentsOf: second.folder.appendingPathComponent("feedback.json"))).note, "The desk is cut off.")
        XCTAssertEqual(try fm.contentsOfDirectory(atPath: RoomFeedback.folder.path).count, 2)
    }

    func testEmptyNoteIsRefused() throws {
        let saved = try room()
        for note in ["", "   ", " \n\t \n"] {
            XCTAssertThrowsError(try RoomFeedback.save(note, about: saved, prompt: "p", take: nil, time: nil, app: nil)) { error in
                XCTAssertEqual((error as? RecorderError)?.message, RoomFeedback.empty)
            }
        }
        XCTAssertEqual((try? fm.contentsOfDirectory(atPath: RoomFeedback.folder.path)) ?? [], [], "nothing is written")
        XCTAssertEqual(RoomFeedback.all().count, 0)
    }

    func testWhatIsNotKnownIsLeftOut() throws {
        let saved = try room(layers: false)
        let kept = try RoomFeedback.save("Too dark.", about: saved, prompt: "p", take: nil, time: nil, app: nil)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: kept.folder.appendingPathComponent("feedback.json"))) as? [String: Any])
        XCTAssertNil(json["take"])
        XCTAssertNil(json["time"])
        XCTAssertNil(json["app"])
        XCTAssertEqual(Set(try fm.contentsOfDirectory(atPath: kept.folder.path)), ["feedback.json", "room.png", "frame.jpg", "room.json"], "a room with no desk or matte has none to copy")
    }

    /// A room's name is shown in the folder's name, and never read as a path.
    func testARoomsNameIsNeverAPath() throws {
        let saved = try room("../up/and: out")
        let kept = try RoomFeedback.save("Off.", about: saved, prompt: "p", take: nil, time: nil, app: nil, date: at(8, 0, 0))
        XCTAssertEqual(kept.folder.deletingLastPathComponent().standardizedFileURL, RoomFeedback.folder.standardizedFileURL)
        XCTAssertEqual(kept.folder.lastPathComponent, "2026-12-12 08.00.00 ..-up-and- out")
        XCTAssertEqual(kept.note.room.name, "../up/and: out", "the file keeps the name as it is")
    }

    /// A write that fails says so and leaves no half folder behind.
    func testAFailedWriteLeavesNothing() throws {
        let saved = try room()
        // The room's picture is gone: there is nothing to keep the words with.
        let lost = Rooms.Saved(room: saved.room, folder: temp.appendingPathComponent("nowhere"))
        XCTAssertThrowsError(try RoomFeedback.save("Off.", about: lost, prompt: "p", take: nil, time: nil, app: nil))
        XCTAssertEqual((try? fm.contentsOfDirectory(atPath: RoomFeedback.folder.path)) ?? [], [])
        // The place to write is a file, so no folder can be made.
        try Data("x".utf8).write(to: temp.appendingPathComponent("a file"))
        RoomFeedback.folder = temp.appendingPathComponent("a file/Room feedback")
        XCTAssertThrowsError(try RoomFeedback.save("Off.", about: saved, prompt: "p", take: nil, time: nil, app: nil))
        XCTAssertEqual(RoomFeedback.all().count, 0)
    }

    // MARK: Reading it later

    func testTheListIsNewestFirst() throws {
        let office = try room(), den = try room("Den", layers: false)
        let middle = try RoomFeedback.save("Second.", about: office, prompt: "p", take: nil, time: nil, app: nil, date: at(10, 0, 0))
        let oldest = try RoomFeedback.save("First.", about: den, prompt: "p", take: nil, time: nil, app: nil, date: at(7, 30, 0))
        let newest = try RoomFeedback.save("Third.", about: den, prompt: "p", take: "REC_2.mov", time: 3, app: nil, date: at(18, 45, 10))
        // A folder that is not feedback is skipped.
        try fm.createDirectory(at: RoomFeedback.folder.appendingPathComponent("2026-12-13 00.00.00 Stray"), withIntermediateDirectories: false)

        let all = RoomFeedback.all()
        XCTAssertEqual(all.map(\.note.note), ["Third.", "Second.", "First."])
        XCTAssertEqual(all.map(\.folder.lastPathComponent), [newest, middle, oldest].map(\.folder.lastPathComponent), "each with its folder")
        XCTAssertEqual(all.first?.note.take, "REC_2.mov")
        XCTAssertEqual(all.first?.note.room.name, "Den")
        XCTAssertTrue(fm.fileExists(atPath: all[0].folder.appendingPathComponent("room.png").path))
    }

    func testTheSameMomentListsTheLaterOneFirst() throws {
        let saved = try room()
        for n in 1...11 { _ = try RoomFeedback.save("Note \(n).", about: saved, prompt: "p", take: nil, time: nil, app: nil, date: at(9, 0, 0)) }
        XCTAssertEqual(RoomFeedback.all().map(\.note.note), (1...11).reversed().map { "Note \($0)." })
    }

    func testNoFolderIsAnEmptyList() {
        XCTAssertEqual(RoomFeedback.all().count, 0)
    }

    // MARK: The prompt

    /// What is kept as the prompt is what would be sent for the room: his own words when he set them, as they are sent, else the ones the app builds.
    func testThePromptIsHisOwnOrTheBuiltOne() {
        XCTAssertEqual(RoomJob.sent(words: "a library", prompt: ""), KIE.words("a library"))
        XCTAssertEqual(RoomJob.sent(words: "a library", prompt: "  \n "), KIE.words("a library"))
        XCTAssertEqual(RoomJob.sent(words: "a library", prompt: "  my own words\n"), "my own words")
        XCTAssertTrue(RoomJob.sent(words: "", prompt: "").contains(KIE.defaultRoom))
    }
}

private extension JSONDecoder {
    /// Reads `feedback.json` as the store does.
    static var feedback: JSONDecoder { RoomFeedback.decoder }
}
