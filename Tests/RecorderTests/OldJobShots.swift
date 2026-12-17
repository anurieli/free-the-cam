@testable import Document
@testable import Jobs
@testable import Recorder
import AppKit
import SwiftUI
import XCTest

/// Pictures of Jobs, a job's page and Home from a COPY of a recordings folder: OLD_JOB=/a/copy OLD_JOB_TO=/folder swift test --filter OldJobShots
@MainActor
final class OldJobShots: XCTestCase {
    func testShots() async throws {
        let env = ProcessInfo.processInfo.environment
        guard let path = env["OLD_JOB"], let to = env["OLD_JOB_TO"] else { throw XCTSkip("Set OLD_JOB and OLD_JOB_TO") }
        _ = NSApplication.shared
        let root = URL(fileURLWithPath: path).resolvingSymlinksInPath(), model = AppModel.shared, jobs = model.jobs, size = CGSize(width: 1440, height: 900)
        defer { UserDefaults.standard.removeObject(forKey: "recordingsFolder"); model.room = .record; jobs.close(); model.contentFeeds = [] }
        model.library.use(root)
        jobs.use(root, training: .init(root: root.appendingPathComponent("Training")), notes: root.appendingPathComponent("notes"))
        for _ in 0..<100 where jobs.all.isEmpty { try await Task.sleep(for: .milliseconds(50)) }
        model.joinContent()
        func shoot(_ name: String) async throws {
            let host = NSHostingView(rootView: MainView(model: model, prompter: model.prompter).environment(\.fit, Fit.of(size)).frame(width: size.width, height: size.height))
            let w = NSWindow(contentRect: NSRect(origin: .zero, size: size), styleMask: [.borderless], backing: .buffered, defer: false)
            w.isReleasedWhenClosed = false
            w.appearance = NSAppearance(named: .darkAqua)
            w.contentView = host
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .seconds(4))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])!.write(to: URL(fileURLWithPath: to).appendingPathComponent(name + ".png"))
            w.close()
        }
        model.room = .jobs
        try await shoot("jobs")
        for f in jobs.all { jobs.open(f.id); try await shoot("page-" + f.id) }
        jobs.close()
        model.room = .home
        try await shoot("home")
    }
}
