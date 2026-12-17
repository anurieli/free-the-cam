import CoreText
import Foundation

/// The open fonts captions are drawn with, in `Resources/Fonts` (the app's `Contents/Resources/Fonts`).
/// They are registered for this process only. A missing folder or font means the style falls back to a system font.
package enum CaptionFonts {
    /// Registers every .ttf once. Safe to call from anywhere, any number of times.
    package static func register() { _ = done }

    private static let done: Bool = {
        guard let folder = folders.first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return true }
        for url in files where url.pathExtension.lowercased() == "ttf" {
            CTFontManagerRegisterFontsForURL(url as CFURL, .process, nil)
        }
        return true
    }()

    /// In the app, or beside the sources when run from the repo (`swift run`, the tests). A release never looks there: the path would put the name of the Mac it was built on in the app.
    private static let folders: [URL] = {
        var folders = [Bundle.main.resourceURL?.appendingPathComponent("Fonts")].compactMap { $0 }
        #if DEBUG
        // Sources/Render/CaptionFonts.swift: up to the repo root.
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        folders.append(root.appendingPathComponent("Resources/Fonts"))
        #endif
        return folders
    }()
}
