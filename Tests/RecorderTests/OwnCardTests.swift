import AVFoundation
import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Interop
@testable import Recorder
@testable import Render

/// Takes whose real picture is on the camera's own card. No camera or mic is opened.
final class OwnCardTests: XCTestCase {
    func testMissing() {
        var e = Edit()
        XCTAssertEqual(e.missing("a.mov"), [])
        e.waiting = [.init(file: "a.mov", length: 60), .init(file: "b.mov", length: 10)]
        XCTAssertEqual(e.missing("a.mov").map(\.file), ["a.mov"], "b isn't in it any more")
        e.more = [.init(file: "b.mov", length: 10)]
        XCTAssertEqual(e.missing("a.mov").map(\.file), ["a.mov", "b.mov"])
        // The camera split its file in two.
        var t = Timeline()
        t.pictures = ["a.mov": [.init(file: "x.mov", offset: 5, length: 35)]]
        e.step("Replace Picture")
        e.timeline = t
        XCTAssertEqual(e.missing("a.mov").count, 2)
        t.pictures?["a.mov"]?.append(.init(file: "y.mov", offset: -30.1, length: 100))
        t.pictures?["b.mov"] = [.init(file: "y.mov", offset: 20, length: 100)]
        e.step("Replace Picture")
        e.timeline = t
        XCTAssertEqual(e.missing("a.mov"), [])
        _ = e.undo()
        XCTAssertEqual(e.missing("a.mov").count, 2)
        // Made by 1.7: no length.
        e.timeline?.pictures = ["a.mov": [.init(file: "x.mov", offset: 0)], "b.mov": [.init(file: "x.mov", offset: 0)]]
        XCTAssertEqual(e.missing("a.mov"), [])
    }

    func testSaved() throws {
        let data = try JSONEncoder().encode(Edit())
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("waiting"))
        var e = Edit()
        e.waiting = [.init(file: "a.mov", length: 3)]
        XCTAssertEqual(try JSONDecoder().decode(Edit.self, from: JSONEncoder().encode(e)), e)
        let old = try JSONDecoder().decode(Timeline.Picture.self, from: Data(#"{"file":"x.mov","offset":1,"sound":false}"#.utf8))
        XCTAssertNil(old.length)
    }

    func testOffer() {
        let start = Date(timeIntervalSince1970: 1_000_000), dir = URL(fileURLWithPath: "/nowhere")
        func take(_ name: String, at: Double, _ length: Double, waiting: [Edit.More]? = nil, part: String? = nil, imported: Bool = false, had: Set<String> = []) -> TakeItem {
            let movie = dir.appendingPathComponent(name + ".mov")
            return TakeItem(name: name, movie: movie, wav: nil, project: nil, title: name, date: start + at, length: length, bytes: 0, width: 0, height: 0, marks: [], cuts: 0, stars: 0,
                            partOf: part, waiting: waiting ?? [], cameraFiles: had, imported: imported)
        }
        func clip(_ name: String, at: Double, _ length: Double) -> FootageClip {
            .init(id: name, name: name + ".MP4", filmed: start + at, imported: nil, length: length, camera: "", file: dir.appendingPathComponent(name + ".MP4"), drive: nil, picture: nil)
        }
        let a = take("a", at: 0, 60, waiting: [.init(file: "a.mov", length: 60)]), b = take("b", at: 300, 60, waiting: [.init(file: "b.mov", length: 60)])
        let long = clip("DJI_1", at: -20, 900), near = clip("DJI_0", at: -200, 100), far = clip("DJI_9", at: 5000, 60)
        // One clip, two takes.
        XCTAssertEqual(AppModel.offer([a, b], [near, far, long], [])?.clip.id, "DJI_1")
        let done = take("a", at: 0, 60, had: ["DJI_1.MP4"])
        XCTAssertEqual(AppModel.offer([done, b], [near, far, long], [])?.take.name, "b")
        // Never the same clip again, from Footage or imported.
        let half = take("a", at: 0, 60, waiting: [.init(file: "a.mov", length: 60)], had: ["DJI_1"])
        XCTAssertEqual(AppModel.offer([half], [long, near], [])?.clip.id, "DJI_0")
        XCTAssertNil(AppModel.offer([half], [long], []))
        XCTAssertNil(AppModel.offer([a], [far], []))
        XCTAssertNil(AppModel.offer([a], [long], [a.id + "\nDJI_1"]))
        XCTAssertNil(AppModel.offer([take("c", at: 0, 60)], [long], []), "isn't waiting")
        // A part recorded hours later.
        let late = take("a", at: 0, 60, waiting: [.init(file: "p.mov", length: 20)]), p = take("p", at: 4990, 20, part: "a")
        XCTAssertEqual(AppModel.offer([late, p], [long, far], [])?.clip.id, "DJI_9")
        // Dragged in.
        let dragged = AppModel.importedClips([take("DJI_1", at: -5, 100, imported: true), take("x", at: 0, 9, part: "a", imported: true), a])
        XCTAssertEqual(dragged.map(\.name), ["DJI_1"])
        XCTAssertEqual(AppModel.offer([a], dragged, [])?.clip.file?.lastPathComponent, "DJI_1.mov")
    }

    /// The black picture makes a whole video, with a pause in it.
    func testStandIn() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let files = try CaptureEngine.newFiles(root: dir, date: Date())
        let take = TakeWriter(files: files, codec: .hevc, fps: 30, channels: 1)
        let queue = DispatchQueue(label: "test"), clock = CMClockGetHostTimeClock(), begin = clock.time
        var problems: [String] = [], sent = 0
        take.onProblem = { problems.append($0) }
        var stand: StandIn? = StandIn(on: queue, time: { clock.time }) { take.appendVideo($0) }
        XCTAssertNotNil(stand)
        let sound = DispatchSource.makeTimerSource(queue: queue)
        sound.schedule(deadline: .now(), repeating: 0.02)
        sound.setEventHandler {
            while sent + 512 <= Int((clock.time - begin).seconds * 48000) {
                take.appendAudio([Float](repeating: 0.01, count: 512), channels: 1, pts: begin + CMTime(value: CMTimeValue(sent), timescale: 48000))
                sent += 512
            }
        }
        sound.resume()
        try await Task.sleep(for: .seconds(2))
        take.pause(at: clock.time)
        try await Task.sleep(for: .seconds(1))
        take.resume(at: clock.time)
        try await Task.sleep(for: .seconds(1))
        take.pause(at: clock.time)
        try await Task.sleep(for: .seconds(0.4))
        queue.sync { sound.cancel() }
        stand = nil
        await withCheckedContinuation { done in take.finish { _ in done.resume() } }
        XCTAssertEqual(problems, [])
        let media = try await EditMedia.open(movie: files.movie, wav: files.wav)
        XCTAssertTrue(media.hasPicture)
        XCTAssertEqual(media.length, 3, accuracy: 0.4)
        XCTAssertEqual(media.size, CGSize(width: 1280, height: 720))
    }

    /// Marked, listed, asked about before export, and stopped.
    @MainActor
    func testWaiting() async throws {
        let model = AppModel.shared, root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let media = Package.url("Talk", in: root).appendingPathComponent("media")
        try Package.create(Package.url("Talk", in: root))
        let movie = media.appendingPathComponent("REC_20261207_101010.mov")
        try FileManager.default.createDirectory(at: media, withIntermediateDirectories: true)
        try Data([1]).write(to: movie)
        model.wait(for: movie, 12)
        XCTAssertNil(model.problem)
        var take = await TakeLibrary.item(movie)
        XCTAssertEqual(take.waiting, [.init(file: movie.lastPathComponent, length: 12)])
        XCTAssertTrue(AppModel.isWaiting(take))
        model.stopWaiting(take)
        take = await TakeLibrary.item(movie)
        XCTAssertEqual(take.waiting, [])
        XCTAssertFalse(AppModel.isWaiting(take))
    }

    /// The mode fits in every window. No camera is opened: the app hasn't begun.
    @MainActor
    func testMode() async throws {
        _ = NSApplication.shared
        let model = AppModel.shared, was = UserDefaults.standard.object(forKey: "ownCard")
        defer { model.selectCamera("none"); UserDefaults.standard.set(was, forKey: "ownCard"); UserDefaults.standard.removeObject(forKey: "videoID") }
        model.selectCamera(AppModel.card)
        XCTAssertTrue(model.ownCard)
        XCTAssertFalse(model.engine.session.isRunning)
        model.cameraOffer = .init(take: TakeItem(name: "a", movie: URL(fileURLWithPath: "/a.mov"), wav: nil, project: nil, title: "A take with quite a long name", date: Date(), length: 9, bytes: 0, width: 0, height: 0, marks: [], cuts: 0, stars: 0),
                                  clip: .init(id: "x", name: "x", filmed: Date(), imported: nil, length: 9, camera: "", file: nil, drive: nil, picture: nil))
        defer { model.cameraOffer = nil }
        for size in [Fit.smallest, NSSize(width: 1280, height: 800)] {
            let view = MainView(model: model, prompter: model.prompter).environment(\.fit, Fit.of(size))
            let needs = NSHostingController(rootView: view).sizeThatFits(in: size)
            XCTAssertLessThanOrEqual(needs.width, size.width + 0.5)
            XCTAssertLessThanOrEqual(needs.height, size.height + 0.5)
            guard let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] else { continue }
            for (name, view, size) in [("card-\(Int(size.width))", AnyView(view.frame(width: size.width, height: size.height)), size), ("card-panel", AnyView(CameraPanel(model: model, clock: model.clock, scene: model.scene)), NSSize(width: 350, height: 200))] {
                let host = NSHostingView(rootView: view.preferredColorScheme(.dark))
                let window = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.titled], backing: .buffered, defer: false)
                window.appearance = NSAppearance(named: .darkAqua)
                window.contentView = host
                try await Task.sleep(for: .seconds(0.7))
                let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
                host.cacheDisplay(in: host.bounds, to: rep)
                try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name).png"))
            }
        }
    }
}
