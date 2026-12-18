@testable import Recorder
import SwiftUI
import XCTest

@MainActor final class CameraSurfaceTests: XCTestCase {
    func testNextTakeNameUsesNextNumber() {
        XCTAssertEqual(AppModel.nextTakeName([]), "Take 1")
        XCTAssertEqual(AppModel.nextTakeName(["Take 1", "Take 8", "A custom name"]), "Take 9")
        XCTAssertEqual(AppModel.nextTakeName(["A custom name", "Another name"]), "Take 3")
        XCTAssertEqual(AppModel.nextTakeName(["Take \(Int.max)"]), "Take 2")
    }

    func testInspectorStaysInsidePicture() {
        let area = CGSize(width: 600, height: 300), panel = CGSize(width: 350, height: 240)
        let origin = CGPoint(x: 300, y: 150)
        XCTAssertEqual(CameraSurface<Color>.inspectorPosition(origin: origin, offset: .zero, drag: CGSize(width: 400, height: -200), panel: panel, area: area), CGPoint(x: 425, y: 120))
        XCTAssertEqual(CameraSurface<Color>.inspectorPosition(origin: origin, offset: .zero, drag: CGSize(width: -400, height: 200), panel: panel, area: area), CGPoint(x: 175, y: 180))
    }

    func testCameraControlsFitSingleLine() async throws {
        let model = AppModel.shared
        for (width, home) in [(940.0, false), (420.0, false), (500.0, true)] {
            let size = CGSize(width: width, height: 36)
            let view = CameraControls(model: model, scene: model.scene, home: home)
            let measured = NSHostingController(rootView: view).sizeThatFits(in: size)
            XCTAssertLessThanOrEqual(measured.width, width)
            XCTAssertLessThanOrEqual(measured.height, 45)
            if let path = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] {
                let host = NSHostingView(rootView: view.frame(width: width).background(.black).preferredColorScheme(.dark))
                let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: width, height: 52), styleMask: [.borderless], backing: .buffered, defer: false)
                window.isReleasedWhenClosed = false
                defer { window.close() }
                window.contentView = host
                window.appearance = NSAppearance(named: .darkAqua)
                host.layoutSubtreeIfNeeded()
                try await Task.sleep(for: .milliseconds(200))
                let bitmap = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: bitmap)
                try bitmap.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path).appendingPathComponent("camera-bar-\(Int(width)).png"))
            }
        }
    }
}
