import Foundation

/// Where the cleaned voices, sound tones and heard words are kept, so each is made only once.
/// For the person that is `~/Library/Caches/Recorder`. Tests never write there: in a test run it is a temporary
/// folder of the run's own, removed when the run ends. Work still finishing after the last test lands there too.
package enum Caches {
    package static let folder: URL = {
        guard NSClassFromString("XCTestCase") != nil else {
            return FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Recorder")
        }
        atexit { try? FileManager.default.removeItem(at: Caches.folder) }
        return FileManager.default.temporaryDirectory.appendingPathComponent("RecorderTests-Caches-\(ProcessInfo.processInfo.processIdentifier)")
    }()
}
