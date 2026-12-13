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
                HStack {
                    Button("Show in Finder") { showLog() }
                    Button("Export Training Data...") { exportLog() }
                        .help("Saves every run, with the scripts you trained on, as one .jsonl file, one run on each line. The log itself is not changed.")
                }
            }
            Text("Every script the app writes is kept here with what went in, the three versions, how you rated it and what you trained on. It stays on this Mac, and the writer learns from the scripts you trained on.")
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

    /// One .jsonl file in a place the person picks. Only reads the log.
    private func exportLog() {
        let panel = NSSavePanel()
        panel.nameFieldStringValue = GenerationLog.exportName(Date())
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            try Data(GenerationLog.standard.exportLines().utf8).write(to: url, options: .atomic)
            AppModel.shared.say("Training data saved")
        } catch {
            AppModel.shared.problem = error.localizedDescription
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        if !folder.isEmpty { panel.directoryURL = URL(fileURLWithPath: folder, isDirectory: true) }
        if panel.runModal() == .OK, let url = panel.url { folder = url.path }
    }
}
