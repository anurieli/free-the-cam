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

    private var osmo: [FormatInfo] {
        var all: [FormatInfo] = []
        func add(_ w: Int, _ h: Int, _ fps: [Double], _ kind: String) {
            all += fps.map { FormatInfo(id: "\(w)x\(h)@\(Int($0))/\(kind)", width: w, height: h, fps: $0, kind: kind) }
        }
        for kind in ["2vuy", "420v"] {
            for (w, h) in [(1280, 720), (720, 1280), (1920, 1080), (1080, 1920)] { add(w, h, [30, 25], kind) }
        }
        add(3840, 2160, [30, 25, 24], "420v")
        add(3840, 2160, [60, 50, 48, 30, 25, 24], "2vuy")
        return all.sorted { CaptureEngine.before($0, $1, camera: "OsmoPocket3") }
    }

    func testOsmoAuto() {
        XCTAssertEqual(osmo.first?.id, "3840x2160@30/420v")
        XCTAssertTrue(osmo.contains { $0.id == "3840x2160@60/2vuy" }, "can still be picked by hand")
    }

    func testGoingSmaller() {
        let all = osmo
        let a = CaptureEngine.smaller(than: all[0], in: all)!
        XCTAssertEqual(a.id, "1920x1080@30/420v")
        let b = CaptureEngine.smaller(than: a, in: all)!
        XCTAssertEqual(b.id, "1280x720@30/420v")
        XCTAssertNil(CaptureEngine.smaller(than: b, in: all))
    }

    func testPickingKeepsTheRest() {
        XCTAssertEqual(FormatInfo.closest(osmo, size: "1920x1080", rate: 25, kind: "2vuy")?.id, "1920x1080@25/2vuy")
        XCTAssertEqual(FormatInfo.closest(osmo, size: "1920x1080", rate: 60, kind: "2vuy")?.id, "1920x1080@30/2vuy")
        XCTAssertEqual(FormatInfo.closest(osmo, size: "3840x2160", rate: 60, kind: "420v")?.id, "3840x2160@60/2vuy")
    }

    func testUSBCameraID() {
        let a = USBLink.parse("0x21000002ca30023")
        XCTAssertEqual(a?.place, 0x2100000)
        XCTAssertEqual(a?.vendor, 0x2ca3)
        XCTAssertEqual(a?.product, 0x23)
        XCTAssertNil(USBLink.parse("47B4B64B-7067-4B9C-AD2B-AE273A71F4B5"))
    }
}
