import Assist
import Foundation

/// The picture of the room every take is set in (`KIE.sheet`): the desk with the laptop and the mug, the poster, the plant and the bookcase, gray where the frame and its own walls go.
/// It is a file in the app, `Resources/Room` in the repo, so every room is made with the very same ones.
enum RoomThings {
    /// In the app, or beside the sources when run from the repo (`swift run`, the tests). A release never looks there: the path would put the name of the Mac it was built on in the app.
    static let folders: [URL] = {
        var folders = [Bundle.main.resourceURL?.appendingPathComponent("Room")].compactMap { $0 }
        #if DEBUG
        folders.append(URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().appendingPathComponent("Resources/Room"))
        #endif
        return folders
    }()

    /// The sheet, as a JPEG. nil: it isn't there.
    static func sheet() -> Data? { file(KIE.sheet) }

    /// The picture of his microphone on its stand (`KIE.mic`), as a JPEG. nil: it isn't there.
    static func mic() -> Data? { file(KIE.mic) }

    private static func file(_ name: String) -> Data? {
        for folder in folders {
            if let data = try? Data(contentsOf: folder.appendingPathComponent(name + ".jpg")) { return data }
        }
        return nil
    }
}
