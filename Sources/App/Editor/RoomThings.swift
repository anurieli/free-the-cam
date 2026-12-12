import Assist
import Foundation

/// The sheet of things every room has (`KIE.sheet`): the laptop, the mug and the bookcase, side by side in one picture.
/// It is a file in the app, `Resources/Room` in the repo, so every room is made with the very same ones.
enum RoomThings {
    /// In the app, or beside the sources when run from the repo (`swift run`, the tests).
    static let folders: [URL] = [
        Bundle.main.resourceURL?.appendingPathComponent("Room"),
        URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Room"),
    ].compactMap { $0 }

    /// The sheet, as a JPEG. nil: it isn't there.
    static func sheet() -> Data? {
        for folder in folders {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(KIE.sheet + ".jpg")) { return data }
        }
        return nil
    }
}
