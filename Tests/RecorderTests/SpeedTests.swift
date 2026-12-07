import SwiftUI
import XCTest
@testable import Recorder

/// How hard the Mac works while a take plays. Prints numbers when RECORDER_TAKE and RECORDER_SPEED are set.
final class SpeedTests: XCTestCase {
    private func cpu() -> Double {
        var u = rusage()
        getrusage(RUSAGE_SELF, &u)
        return Double(u.ru_utime.tv_sec + u.ru_stime.tv_sec) + Double(u.ru_utime.tv_usec + u.ru_stime.tv_usec) / 1e6
    }

    /// Only the thread that draws the window and answers clicks.
    @MainActor
    private func window() -> Double { Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)) / 1e9 }

    @MainActor
    func testWorkWhilePlaying() async throws {
        let env = ProcessInfo.processInfo.environment
        guard env["RECORDER_SPEED"] != nil, let path = env["RECORDER_TAKE"] else { throw XCTSkip("no RECORDER_SPEED") }
        _ = NSApplication.shared
        let model = AppModel.shared
        let takes = await TakeLibrary.scan(URL(fileURLWithPath: path)).0
        let edit = EditorModel(try XCTUnwrap(takes.first))
        defer { edit.close(); model.edit = nil }
        model.edit = edit
        let size = NSSize(width: 1512, height: 900)
        let shown = NSWindow(contentRect: NSRect(origin: CGPoint(x: -3000, y: 0), size: size), styleMask: [.titled], backing: .buffered, defer: false)
        shown.contentView = NSHostingView(rootView: GeometryReader { geo in
            MainView(model: model, prompter: model.prompter).environment(\.fit, Fit.of(geo.size)).frame(width: geo.size.width, height: geo.size.height)
        })
        shown.orderBack(nil)
        defer { shown.orderOut(nil) }
        try await Task.sleep(for: .seconds(5))

        func measure(_ name: String, meter: Bool, play: Bool) async throws {
            if play { edit.seek(0); edit.togglePlay() }
            let timer = Timer(timeInterval: 0.05, repeats: true) { _ in
                MainActor.assumeIsolated { if meter { model.engine(didUpdateAudioLevel: .random(in: -40 ... -10), rmsDB: .random(in: -50 ... -20)) } }
            }
            RunLoop.main.add(timer, forMode: .common)
            let from = cpu(), main = window(), start = Date()
            try await Task.sleep(for: .seconds(5))
            let took = Date().timeIntervalSince(start)
            print("SPEED \(name): \(Int((cpu() - from) / took * 100))%, window \(Int((window() - main) / took * 100))%")
            timer.invalidate()
            if play { edit.pause() }
        }
        try await measure("still, no meter", meter: false, play: false)
        try await measure("still", meter: true, play: false)
        try await measure("playing, no meter", meter: false, play: true)
        try await measure("playing", meter: true, play: true)
        model.edit = nil
        try await measure("recorder", meter: true, play: false)
    }
}
