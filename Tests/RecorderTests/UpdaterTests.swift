@testable import Capture
@testable import Recorder
import XCTest

final class UpdaterTests: XCTestCase {
    func testSwitching() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        func make(_ url: URL, _ version: String, id: String = "x.y", sign: Bool = true) throws {
            try? fm.removeItem(at: url)
            try fm.createDirectory(at: url.appendingPathComponent("Contents/MacOS"), withIntermediateDirectories: true)
            try fm.copyItem(atPath: "/usr/bin/true", toPath: url.appendingPathComponent("Contents/MacOS/a").path)
            try (["CFBundleIdentifier": id, "CFBundleShortVersionString": version, "CFBundleExecutable": "a", "CFBundlePackageType": "APPL"] as NSDictionary).write(to: url.appendingPathComponent("Contents/Info.plist"))
            guard sign else { return }
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/codesign")
            p.arguments = ["--force", "-s", "-", url.path]
            p.standardError = FileHandle.nullDevice
            try p.run()
            p.waitUntilExit()
            XCTAssertEqual(p.terminationStatus, 0)
        }
        let app = dir.appendingPathComponent("Apps/OpenCam.app"), folder = dir.appendingPathComponent("Update"), new = Updater.staged(folder)
        try make(app, "1.9")
        XCTAssertNil(Updater.update(in: folder, for: app), "Nothing there")
        for (version, id) in [("1.9", "x.y"), ("1.8", "x.y"), ("1.10", "other")] {
            try make(new, version, id: id)
            XCTAssertNil(Updater.update(in: folder, for: app), version + id)
        }
        // Half a copy.
        try make(new, "1.10")
        XCTAssertEqual(Updater.update(in: folder, for: app), "1.10")
        try Data("x".utf8).write(to: new.appendingPathComponent("Contents/MacOS/a"))
        XCTAssertNil(Updater.update(in: folder, for: app))
        try make(new, "1.10")
        XCTAssertTrue(Updater.install(from: folder, over: app))
        XCTAssertFalse(fm.fileExists(atPath: new.path))
        XCTAssertNil(Updater.update(in: folder, for: app))
        XCTAssertEqual(NSDictionary(contentsOf: app.appendingPathComponent("Contents/Info.plist"))?["CFBundleShortVersionString"] as? String, "1.10")
        XCTAssertTrue(Updater.isWhole(app))
        XCTAssertFalse(Updater.install(from: folder, over: app), "Nothing to switch to")
        XCTAssertTrue(Updater.isWhole(app), "It's put back")
    }

    func testNewName() throws {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: dir) }
        let old = dir.appendingPathComponent("Free the Cam.app"), new = dir.appendingPathComponent("OpenCam.app")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        XCTAssertEqual(Updater.renamed(old)?.lastPathComponent, "OpenCam.app")
        XCTAssertTrue(fm.fileExists(atPath: new.path) && !fm.fileExists(atPath: old.path))
        XCTAssertNil(Updater.renamed(new), "It has its name")
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        XCTAssertNil(Updater.renamed(old), "Never over another copy")
        XCTAssertTrue(fm.fileExists(atPath: old.path))
    }

    /// Only a picture for reference is given up on.
    func testReference() {
        XCTAssertTrue(CaptureEngine.givesUp(ownCard: true, isOn: true, waiting: true, silent: 4))
        XCTAssertFalse(CaptureEngine.givesUp(ownCard: true, isOn: true, waiting: true, silent: 1))
        XCTAssertFalse(CaptureEngine.givesUp(ownCard: false, isOn: true, waiting: true, silent: 60))
        XCTAssertFalse(CaptureEngine.givesUp(ownCard: true, isOn: false, waiting: true, silent: 60))
        XCTAssertFalse(CaptureEngine.givesUp(ownCard: true, isOn: true, waiting: false, silent: 60), "In the middle of a take, the sound goes on")
    }
}
