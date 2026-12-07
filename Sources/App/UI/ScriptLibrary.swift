import AppKit
import Document
import Editing
import SwiftUI

/// The folder for new scripts, and the ones used lately.
@MainActor
final class ScriptLibrary: ObservableObject {
    private static let folderKey = "newScriptFolder", recentKey = "recentScripts"

    @Published var folder: URL {
        didSet { UserDefaults.standard.set(folder.path, forKey: Self.folderKey) }
    }
    @Published private(set) var recent: [URL]

    init() {
        let defaults = UserDefaults.standard
        folder = defaults.string(forKey: Self.folderKey).map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Recordings/Recorder/Scripts")
        recent = (defaults.stringArray(forKey: Self.recentKey) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    func used(_ url: URL) {
        recent = Array(([url] + recent.filter { $0.path != url.path && FileManager.default.fileExists(atPath: $0.path) }).prefix(8))
        UserDefaults.standard.set(recent.map(\.path), forKey: Self.recentKey)
    }

    func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        if panel.runModal() == .OK, let url = panel.url { folder = url }
    }
}

/// Used in the menu bar and in the top bar.
struct RecentScriptsMenu: View {
    let model: AppModel
    @ObservedObject var scripts: ScriptLibrary

    var body: some View {
        Menu("Recent Scripts") {
            ForEach(scripts.recent, id: \.path) { url in
                Button(url.deletingPathExtension().lastPathComponent) { model.openRecent(url) }
            }
        }
        .disabled(scripts.recent.isEmpty)
    }
}
