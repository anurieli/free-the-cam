import XCTest
@testable import Document
@testable import Render

/// A take with pauses, and a camera that kept running.
final class PiecesTests: XCTestCase {
    /// A real take and a real camera's file, only read: RECORDER_PIECES=take.wav,camera.mp4,pause,pause...
    func testRealPieces() async throws {
        guard let all = ProcessInfo.processInfo.environment["RECORDER_PIECES"]?.split(separator: ",").map(String.init), all.count > 1 else { throw XCTSkip("no RECORDER_PIECES") }
        let start = Date()
        let a = try await LineUp.loudness(of: URL(fileURLWithPath: all[0])), b = try await LineUp.loudness(of: URL(fileURLWithPath: all[1]))
        print("PIECES heard \(a.count) \(b.count) in", Date().timeIntervalSince(start))
        print("PIECES whole", LineUp.offset(a, b) as Any)
        for p in LineUp.pieces(a, b, pauses: all.dropFirst(2).compactMap(Double.init)) { print("PIECES", p.start, p.end, p.offset as Any, p.sure) }
        print("PIECES done in", Date().timeIntervalSince(start))
    }
}
