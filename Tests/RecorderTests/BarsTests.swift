import XCTest
@testable import Capture

final class BarsTests: XCTestCase {
    /// A frame that is black (16, as cameras send it) outside `picture`, and a busy picture inside.
    private func frame(_ w: Int, _ h: Int, picture: CGRect, dark: Bool = false) -> (Int, Int) -> UInt8 {
        { x, y in
            guard picture.contains(CGPoint(x: x, y: y)) else { return 16 }
            return dark ? 18 : UInt8(60 + (x * 7 + y * 3) % 150)
        }
    }

    /// What the Osmo sent on 12 Dec 2026: held sideways, asked for 1080x1920, a 1080x607 picture in the middle.
    func testOsmoSidewaysInATallFrameHasBands() {
        let share = Bars.inside(width: 1080, height: 1920, luma: frame(1080, 1920, picture: CGRect(x: 0, y: 656, width: 1080, height: 607)))
        XCTAssertNotNil(share)
        XCTAssertEqual(share ?? 0, 0.31, accuracy: 0.05)
    }

    func testTallPictureInAWideFrameHasBands() {
        XCTAssertNotNil(Bars.inside(width: 1920, height: 1080, luma: frame(1920, 1080, picture: CGRect(x: 656, y: 0, width: 607, height: 1080))))
    }

    func testFullPictureHasNone() {
        XCTAssertNil(Bars.inside(width: 1080, height: 1920, luma: frame(1080, 1920, picture: CGRect(x: 0, y: 0, width: 1080, height: 1920))))
        XCTAssertNil(Bars.inside(width: 1920, height: 1080, luma: frame(1920, 1080, picture: CGRect(x: 0, y: 0, width: 1920, height: 1080))))
    }

    func testAllBlackIsNotBands() {
        XCTAssertNil(Bars.inside(width: 1080, height: 1920, luma: { _, _ in 16 }))
    }

    func testDarkRoomIsNotBands() {
        XCTAssertNil(Bars.inside(width: 1080, height: 1920, luma: frame(1080, 1920, picture: CGRect(x: 0, y: 656, width: 1080, height: 607), dark: true)))
    }

    /// Thin bands keep the picture the same way up: turning would not hold more of it.
    func testThinBandsAreLeftAlone() {
        XCTAssertNil(Bars.inside(width: 1080, height: 1920, luma: frame(1080, 1920, picture: CGRect(x: 0, y: 240, width: 1080, height: 1440))))
    }

    /// A band at one end only is part of the picture, such as a dark ceiling.
    func testOneEndOnlyIsNotBands() {
        XCTAssertNil(Bars.inside(width: 1080, height: 1920, luma: frame(1080, 1920, picture: CGRect(x: 0, y: 0, width: 1080, height: 1300))))
    }

    func testTurnedKeepsRateAndKind() {
        let all = [
            FormatInfo(id: "1920x1080@30/420v", width: 1920, height: 1080, fps: 30),
            FormatInfo(id: "1920x1080@25/420v", width: 1920, height: 1080, fps: 25),
            FormatInfo(id: "1920x1080@25/2vuy", width: 1920, height: 1080, fps: 25, kind: "2vuy"),
            FormatInfo(id: "1080x1920@25/420v", width: 1080, height: 1920, fps: 25),
        ]
        XCTAssertEqual(CaptureEngine.turned(all[3], in: all)?.id, "1920x1080@25/420v")
        XCTAssertNil(CaptureEngine.turned(FormatInfo(id: "1280x720@30/420v", width: 1280, height: 720, fps: 30), in: all))
    }

    func testTurnedTextHasNoDashes() {
        let text = CaptureEngine.turnedText(from: FormatInfo(id: "a", width: 1080, height: 1920, fps: 25), to: FormatInfo(id: "b", width: 1920, height: 1080, fps: 25))
        XCTAssertFalse(text.contains("\u{2014}"))
        XCTAssertTrue(text.contains("1920x1080"))
    }
}
