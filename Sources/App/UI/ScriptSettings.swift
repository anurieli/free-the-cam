import AppKit
import Assist
import SwiftUI

/// Where Generate Script reads the person's playbook, types, styles and audiences. Only the path is kept.
struct ScriptSettings: View {
    @AppStorage(ContentLibrary.key) private var folder = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            LabeledContent("Content library folder") {
                HStack {
                    Text(folder.isEmpty ? "None" : folder).lineLimit(1).truncationMode(.middle).help(folder)
                    Button("Choose...") { choose() }.howTo("Content library folder")
                    Button("Clear") { folder = "" }.disabled(folder.isEmpty).help("Generate Script uses the built-in types.")
                }
            }
            Text("Generate Script reads your playbook, types, styles and audiences from here each time. Nothing is copied.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LabeledContent("Generation log") {
                Button("Show in Finder") { showLog() }
            }
            Text("Every script the app writes is kept here with what went in, the three versions, how you rated it and what you trained on. It stays on this Mac. What the writer learns from it, and Export Training Data, are under Learning.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            LabeledContent("How to") {
                Button("Generate Script") { AppModel.shared.openHowTo("Generate Script") }
                    .buttonStyle(.link).help("Opens the How to card in the main window.")
            }
        }
    }

    /// Makes the folder first if it isn't there, so Finder always has something to show.
    private func showLog() {
        let folder = GenerationLog.standard.folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        NSWorkspace.shared.open(folder)
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if !folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}
