import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render
@testable import Transcription

final class FormatOrderTests: XCTestCase {
    private func order(_ sizes: [(Int, Int)]) -> [String] {
        sizes.map { FormatInfo(id: "\($0.0)x\($0.1)", width: $0.0, height: $0.1, fps: 30) }
            .sorted(by: CaptureEngine.isBetter).map(\.id)
    }

    func testOsmoPicksLandscapeOverSameSizePortrait() {
        let osmo = [(720, 1280), (1080, 1920), (1280, 720), (1920, 1080)]
        XCTAssertEqual(order(osmo).first, "1920x1080")
        XCTAssertEqual(order(osmo.reversed()).first, "1920x1080")
    }

    func testBiggestLandscapeWins() {
        XCTAssertEqual(order([(1920, 1080), (2160, 3840), (3840, 2160)]).first, "3840x2160")
    }

    func testPortraitOnlyCameraStillWorks() {
        XCTAssertEqual(order([(720, 1280), (1080, 1920)]).first, "1080x1920")
    }

    func testOsmoLeavesOut4KAbove30() {
        XCTAssertTrue(CaptureEngine.works("OsmoPocket3", width: 3840, height: 2160, fps: 30.00003))
        XCTAssertFalse(CaptureEngine.works("OsmoPocket3", width: 3840, height: 2160, fps: 60))
        XCTAssertTrue(CaptureEngine.works("OsmoPocket3", width: 1920, height: 1080, fps: 60))
        XCTAssertTrue(CaptureEngine.works("Other camera", width: 3840, height: 2160, fps: 60))
    }
}
