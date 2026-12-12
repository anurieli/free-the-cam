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
}
