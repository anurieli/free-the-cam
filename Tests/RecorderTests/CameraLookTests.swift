import XCTest
@testable import Capture

/// What Camera settings offers for a camera. Made-up cameras only: no camera is opened, and nothing changes on the Mac.
final class CameraLookTests: XCTestCase {
    private let phone = CameraTraits(id: "p", name: "iPhone Camera", model: "iPhone16,1", centerStage: true, effects: true)
    private let webcam = CameraTraits(id: "w", name: "FaceTime HD Camera", model: "FaceTime HD Camera", effects: true)
    private let osmo = CameraTraits(id: "o", name: "Osmo Pocket 3", model: "")

    func testPhoneOffersCenterStageAndEffects() {
        let look = CameraLook.make(selected: phone, centerStageOn: true)
        XCTAssertTrue(look.centerStage)
        XCTAssertTrue(look.centerStageOn)
        XCTAssertTrue(look.effects)
    }

    func testCenterStageStateFollowsTheMac() {
        XCTAssertFalse(CameraLook.make(selected: phone, centerStageOn: false).centerStageOn)
        XCTAssertTrue(CameraLook.make(selected: phone, centerStageOn: true).centerStageOn)
    }

    func testWebcamOffersOnlyEffects() {
        let look = CameraLook.make(selected: webcam, centerStageOn: true)
        XCTAssertFalse(look.centerStage)
        XCTAssertFalse(look.centerStageOn, "A camera without Center Stage never shows it as on")
        XCTAssertTrue(look.effects)
    }

    func testCameraWithNoneOfItShowsNothing() {
        XCTAssertTrue(CameraLook.make(selected: osmo, centerStageOn: true).isEmpty)
    }

    func testNoCameraShowsNothing() {
        XCTAssertTrue(CameraLook.make(selected: nil, centerStageOn: true).isEmpty)
    }

    func testTwoLensPhoneNamesZoomAsThePhoneDoes() {
        let near = CameraTraits(id: "p", name: "iPhone Camera", model: "iPhone16,1", ultraWide: true)
        let far = CameraTraits(id: "p", name: "iPhone Camera", model: "iPhone16,1", ultraWide: true, ultraWideOn: true)
        let one = CameraLook.make(selected: near, centerStageOn: false), half = CameraLook.make(selected: far, centerStageOn: false)
        XCTAssertEqual(one.zoomButtons, [0.5, 1, 1.5, 2, 3])
        XCTAssertEqual(one.shown(1), 1)
        XCTAssertEqual(half.shown(1), 0.5, "The 0.5x lens with no zoom")
        XCTAssertEqual(half.shown(2), 1, "Zoomed into the 0.5x lens")
    }

    func testOneLensCameraHasNoHalf() {
        let look = CameraLook.make(selected: webcam, centerStageOn: false)
        XCTAssertEqual(look.zoomButtons, [1, 1.5, 2, 3])
        XCTAssertEqual(look.shown(1.5), 1.5)
    }

    func testZoomButtonPicksTheLens() {
        XCTAssertEqual(CameraLook.pick(0.5).ultraWide, true)
        XCTAssertEqual(CameraLook.pick(0.5).zoom, 1, "0.5x is the whole of the wider lens")
        XCTAssertEqual(CameraLook.pick(2).ultraWide, false)
        XCTAssertEqual(CameraLook.pick(2).zoom, 2)
    }
}
