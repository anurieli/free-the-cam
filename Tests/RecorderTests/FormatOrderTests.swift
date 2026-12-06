@testable import Recorder
import XCTest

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
}
