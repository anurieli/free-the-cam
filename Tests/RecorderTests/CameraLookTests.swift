import XCTest
@testable import Capture

/// What Camera settings offers for a camera. Made-up cameras only: no camera is opened, and nothing changes on the Mac.
final class CameraLookTests: XCTestCase {
    private let phone = CameraTraits(id: "p", name: "iPhone Camera", model: "iPhone16,1", centerStage: true, effects: true)
    private let desk = CameraTraits(id: "d", name: "iPhone Desk View Camera", model: "iPhone16,1", isDeskView: true)
    private let webcam = CameraTraits(id: "w", name: "FaceTime HD Camera", model: "FaceTime HD Camera", effects: true)
    private let osmo = CameraTraits(id: "o", name: "Osmo Pocket 3", model: "")

    func testPhoneOffersCenterStageDeskViewAndEffects() {
        let look = CameraLook.make(selected: phone, all: [phone, desk, webcam], centerStageOn: true)
        XCTAssertTrue(look.centerStage)
        XCTAssertTrue(look.centerStageOn)
        XCTAssertEqual(look.deskView?.id, "d")
        XCTAssertNil(look.phone)
        XCTAssertTrue(look.effects)
    }

    func testDeskViewOffersTheWayBackToThePhone() {
        let look = CameraLook.make(selected: desk, all: [phone, desk, webcam], centerStageOn: true)
        XCTAssertEqual(look.phone?.id, "p")
        XCTAssertNil(look.deskView)
        XCTAssertFalse(look.centerStage, "Desk View has no Center Stage, so it never shows it as on")
        XCTAssertFalse(look.centerStageOn)
        XCTAssertFalse(look.effects)
    }

    func testPhoneWithoutDeskViewOffersNone() {
        XCTAssertNil(CameraLook.make(selected: phone, all: [phone], centerStageOn: false).deskView)
    }

    func testDeskViewOfAnotherPhoneIsNotOffered() {
        let other = CameraTraits(id: "d2", name: "iPhone Desk View Camera", model: "iPhone15,2", isDeskView: true)
        XCTAssertNil(CameraLook.make(selected: phone, all: [phone, other], centerStageOn: false).deskView)
    }

    func testCenterStageStateFollowsTheMac() {
        XCTAssertFalse(CameraLook.make(selected: phone, all: [phone], centerStageOn: false).centerStageOn)
        XCTAssertTrue(CameraLook.make(selected: phone, all: [phone], centerStageOn: true).centerStageOn)
    }

    func testWebcamOffersOnlyEffects() {
        let look = CameraLook.make(selected: webcam, all: [phone, desk, webcam], centerStageOn: true)
        XCTAssertFalse(look.centerStage)
        XCTAssertNil(look.deskView)
        XCTAssertNil(look.phone)
        XCTAssertTrue(look.effects)
    }

    func testCameraWithNoneOfItShowsNothing() {
        XCTAssertTrue(CameraLook.make(selected: osmo, all: [phone, desk, osmo], centerStageOn: true).isEmpty)
    }

    func testCamerasWithoutAModelAreNeverPaired() {
        let a = CameraTraits(id: "a", name: "A", model: ""), b = CameraTraits(id: "b", name: "B Desk", model: "", isDeskView: true)
        XCTAssertNil(CameraLook.make(selected: a, all: [a, b], centerStageOn: false).deskView)
    }

    func testNoCameraShowsNothing() {
        XCTAssertTrue(CameraLook.make(selected: nil, all: [phone], centerStageOn: true).isEmpty)
    }
}
