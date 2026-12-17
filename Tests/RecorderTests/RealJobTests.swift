@testable import Agents
@testable import Document
@testable import Editing
@testable import Jobs
@testable import Recorder
@testable import Render
import AVFoundation
import XCTest

/// A whole Make Overlays job, and then a change to it, with the real Claude, on a COPY of a recordings folder. It costs money, so only when asked:
/// REAL_JOB=/a/copy REAL_CHANGE="Put it on the left" swift test --filter RealJobTests
@MainActor
final class RealJobTests: XCTestCase {
    func testAWholeJobAndAChange() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["REAL_JOB"] else { throw XCTSkip("Set REAL_JOB to a copy of a recordings folder") }
        let root = URL(fileURLWithPath: path).resolvingSymlinksInPath()
        guard !root.path.contains("/Recordings/") else { return XCTFail("Only ever on a copy") }
        let suite = "real-" + UUID().uuidString, defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        defaults.set(true, forKey: JobCenter.isOnKey)
        let movie = try XCTUnwrap(FileManager.default.contentsOfDirectory(at: root.appendingPathComponent("Inbox.ftc/media"), includingPropertiesForKeys: nil).first { $0.pathExtension == "mov" })
        let length = try await AVURLAsset(url: movie).load(.duration).seconds, notes = root.appendingPathComponent("notes")
        let jobs = JobCenter(defaults: defaults, footage: nil)
        jobs.use(root, training: .init(root: root.appendingPathComponent("Training")), notes: notes)
        defer { jobs.quit() }

        // What the open app does with what a job leaves for it.
        func run(_ id: String) async throws -> Job {
            var said = ""
            for _ in 0..<3000 {
                for (url, n) in AgentNote.waiting(in: notes) {
                    var e = try Edit.load(for: movie), t = e.timeline ?? Timeline()
                    _ = n?.put(in: &t, length: length, cut: true)
                    e.timeline = t
                    try e.save(for: movie)
                    try FileManager.default.removeItem(at: url)
                }
                let now = try XCTUnwrap(JobStore(root: root).find(id)).job
                if now.state.rawValue + (now.doing ?? "") != said { said = now.state.rawValue + (now.doing ?? ""); print("JOB", now.state.rawValue, "|", now.doing ?? "") }
                if now.state.isOver || now.state == .needsYou { return now }
                try await Task.sleep(for: .milliseconds(200))
            }
            return try XCTUnwrap(JobStore(root: root).find(id)).job
        }
        func look(_ id: String, _ name: String) async throws {
            let (media, t) = try await EditorModel.laidOut(movie), mine = (t.layers ?? []).filter { $0.by == id }
            for l in mine { print("LAYER", l.id, l.kind?.rawValue ?? "", l.start, l.end, l.box, l.asset?.file ?? "", "note", l.note?.uuidString ?? "none") }
            print("NOTES LEFT", (t.notes ?? []).map(\.text))
            XCTAssertFalse(mine.isEmpty)
            let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: false), maker = AVAssetImageGenerator(asset: built.asset)
            maker.videoComposition = built.video
            (maker.requestedTimeToleranceBefore, maker.requestedTimeToleranceAfter) = (.zero, .zero)
            for run in t.layerRuns(media.pieces(t)) where run.layer.by == id {
                for i in 0..<6 {
                    let s = run.start + 0.1 + (run.length - 0.2) * Double(i) / 5, image = try await maker.image(at: EditMedia.time(s)).image
                    try NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])!.write(to: root.appendingPathComponent("\(name)-\(i).jpg"))
                }
                print("SHOWS", run.layer.label, run.start, run.end)
                guard run.layer.kind == .sound else { continue }
                print("HEARD", AgentServer.heard(try await LayerCheck.level(run.layer.id, t, media)))
                // That stretch as an export has it, and only ever as a file.
                let all = try media.build(t, pieces: media.pieces(t), picture: true, voice: true), to = root.appendingPathComponent("\(name)-sound.m4a")
                try? FileManager.default.removeItem(at: to)
                let out = try XCTUnwrap(AVAssetExportSession(asset: all.asset, presetName: AVAssetExportPresetAppleM4A))
                (out.outputURL, out.outputFileType, out.audioMix) = (to, .m4a, all.mix)
                out.timeRange = CMTimeRange(start: EditMedia.time(max(0, run.start - 1)), end: EditMedia.time(run.end + 1))
                await out.export()
                XCTAssertEqual(out.status, .completed)
                print("IN THE EXPORT:", try await ReelWords.words(ofVideo: to))
            }
        }

        // REAL_NOTE="from,to,the words" writes one more note first.
        if let own = env["REAL_NOTE"]?.split(separator: ",", maxSplits: 2).map(String.init), own.count == 3, let a = Double(own[0]), let b = Double(own[1]) {
            var e = try Edit.load(for: movie), t = e.timeline ?? Timeline()
            t.notes = (t.notes ?? []) + [Note(own[2], start: a, end: b, x: 0.05, y: 0.05)]
            e.timeline = t
            try e.save(for: movie)
        }
        let t = try Edit.load(for: movie).timeline ?? Timeline(), brief = OverlayBrief(t, take: movie, length: length)
        let id = try jobs.start(brief.sentence, takes: [movie], more: [], skill: nil, project: nil, group: nil, limit: nil, overlays: brief.overlays)
        let made = try await run(id)
        print("MADE", made.state.rawValue, made.money.claude)
        XCTAssertEqual(made.state, .toReview)
        try await look(id, "made")
        guard let change = env["REAL_CHANGE"] else { return }
        XCTAssertTrue(jobs.change(id, change), jobs.refused?.why ?? "")
        let after = try await run(id)
        print("CHANGED", after.state.rawValue, after.money.claude, after.changes.map(\.text))
        XCTAssertEqual(after.state, .toReview)
        try await look(id, "changed")
    }
}
