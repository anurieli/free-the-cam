import XCTest
@testable import Document

/// Rooms: the saved room file and the take's pointer to one.
final class RoomTests: XCTestCase {
    private func sample() -> Room {
        Room(id: UUID(), name: "Office", made: Date(timeIntervalSince1970: 1_800_000_000),
             frame: .init(x: 0.2, y: 0.17, width: 0.6, height: 0.6), desk: 0.8,
             camera: .init(width: 1920, height: 1440), size: .medium,
             words: "A bright office", model: "nano-banana-2-1")
    }

    func testRoomRoundTrips() throws {
        let room = sample()
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(room)
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertEqual(try decoder.decode(Room.self, from: data), room)
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for key in ["schema", "id", "name", "made", "frame", "desk", "camera", "size", "words", "model"] {
            XCTAssertNotNil(object[key], key)
        }
        XCTAssertEqual(object["schema"] as? String, "freethecam.room/1")
        XCTAssertEqual(object["size"] as? String, "medium")
    }

    func testTimelineWithoutRoomDecodes() throws {
        // A timeline saved before rooms: the same JSON, with no `room` key.
        let old = try JSONEncoder().encode(Timeline())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: old) as? [String: Any])
        XCTAssertNil(object["room"])
        XCTAssertNil(try JSONDecoder().decode(Timeline.self, from: old).room)
    }

    func testTimelineRoomRoundTrips() throws {
        var timeline = Timeline()
        timeline.room = .init(id: UUID(), name: "Office", at: 12.5)
        let back = try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(timeline))
        XCTAssertEqual(back.room, timeline.room)
    }

    func testRoomSizeHeights() {
        XCTAssertEqual(RoomSize.small.height, 0.5)
        XCTAssertEqual(RoomSize.medium.height, 0.6)
        XCTAssertEqual(RoomSize.large.height, 0.7)
        XCTAssertEqual(RoomSize.allCases.map(\.label), ["Small", "Medium", "Large"])
    }
}
