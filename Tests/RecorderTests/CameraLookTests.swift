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

    func testLitZoomButtonSaysTheLensAgain() {
        XCTAssertEqual(CameraLook.lensStep(0.5, crop: 1, ultraWideOn: true), .sayAgain, "The phone may not be on what is lit")
        XCTAssertEqual(CameraLook.lensStep(1, crop: 1, ultraWideOn: false), .sayAgain)
        XCTAssertEqual(CameraLook.lensStep(0.5, crop: 1, ultraWideOn: false), .change)
        XCTAssertEqual(CameraLook.lensStep(1, crop: 1, ultraWideOn: true), .change)
        XCTAssertEqual(CameraLook.lensStep(2, crop: 1.5, ultraWideOn: false), .keep, "Only the crop changes, so no blink")
    }

    /// The watch is ticked twice a second. Returns the times it asked for the lens to be said again.
    private func asked(_ watch: inout LensWatch, _ live: Bool, from: Double, to: Double) -> [Double] {
        stride(from: from, to: to, by: 0.5).filter { watch.tick(live: live, now: $0) }
    }

    func testLensIsSaidAgainOnceThePictureSettles() {
        var watch = LensWatch()
        XCTAssertEqual(asked(&watch, false, from: 0, to: 3), [])
        XCTAssertEqual(asked(&watch, true, from: 3, to: 30), [5], "Once, after 2 seconds of picture")
    }

    func testLensIsSaidAgainAfterThePhonePauses() {
        var watch = LensWatch()
        _ = asked(&watch, true, from: 0, to: 20)
        XCTAssertEqual(asked(&watch, false, from: 20, to: 40), [])
        XCTAssertEqual(asked(&watch, true, from: 40, to: 60), [42])
    }

    func testABlinkAsksNothing() {
        var watch = LensWatch()
        _ = asked(&watch, true, from: 0, to: 20)
        _ = asked(&watch, false, from: 20, to: 21)
        XCTAssertEqual(asked(&watch, true, from: 21, to: 40), [])
    }

    func testLensIsSaidAgainAfterTheCameraStartsAgain() {
        var watch = LensWatch()
        _ = asked(&watch, true, from: 0, to: 20)
        watch.started()
        XCTAssertEqual(asked(&watch, true, from: 20, to: 40), [22])
    }

    /// Changing lenses can stop the picture for a moment. That must not ask again, for ever.
    func testSayingItAgainDoesNotLoop() {
        var watch = LensWatch()
        XCTAssertEqual(asked(&watch, true, from: 0, to: 3), [2])
        _ = asked(&watch, false, from: 3, to: 6)
        XCTAssertEqual(asked(&watch, true, from: 6, to: 30), [])
    }
}
