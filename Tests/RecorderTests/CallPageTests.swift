import WebKit
import XCTest
@testable import Call
@testable import Recorder

/// The call's page in the web view OpenCam runs it in, without a call: no window, no camera, no mic and no sound.
final class CallPageTests: XCTestCase {
    @MainActor
    func testThePageStartsAndMayUseTheCamera() async throws {
        let page = try XCTUnwrap(CallPage(), "The call page isn't in Resources/Call")
        defer { page.close() }
        let ready = expectation(description: "The page says it is ready")
        ready.assertForOverFulfill = false
        page.onMessage = { if case .ready = $0 { ready.fulfill() } }
        await fulfillment(of: [ready], timeout: 30)

        // WebKit offers the camera and mic only to a page it trusts, as it does localhost.
        let web = try XCTUnwrap(page.view.subviews.first as? WKWebView)
        let trusted = try await web.callAsyncJavaScript("return window.isSecureContext && !!navigator.mediaDevices?.getUserMedia", arguments: [:], in: nil, contentWorld: .page)
        XCTAssertEqual(trusted as? Bool, true)
        // WebKit asks OpenCam before the camera and mic, so this has to be the name it calls.
        XCTAssertTrue(page.responds(to: NSSelectorFromString("webView:requestMediaCapturePermissionForOrigin:initiatedByFrame:type:decisionHandler:")))
        let offset = await page.clockOffset()
        XCTAssertNotNil(offset)
    }
}
