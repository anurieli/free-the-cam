import AppKit
import Ideas
import SwiftUI

/// The folders Ideas, Skills and Styles read. Only their paths are kept, and there are none until the person picks them.
struct ContentSettings: View {
    var defaults: UserDefaults?

    var body: some View {
        Form {
            VStack(alignment: .leading, spacing: 10) {
                Text("Your studio").font(.headline)
                StudioRow(defaults: defaults)
                note("One folder for all of this. OpenCam makes what is missing, and sets the folders below.")
                Text("Ideas").font(.headline).padding(.top, 14)
                ForEach(Idea.Stage.allCases, id: \.self) { FolderRow(label: $0.folderLabel, key: ContentFolders.key($0), entry: "Ideas folders", defaults: defaults) }
                note("Each idea is a Markdown file, or a folder with an index.md in it. Moving an idea to another stage moves its file. One folder is enough to start.")
                Text("What Claude knows").font(.headline).padding(.top, 14)
                FolderRow(label: "Skills", key: ContentFolders.skills, entry: "Skills folder", defaults: defaults)
                FolderRow(label: "Styles", key: ContentFolders.styles, entry: "Styles folder", defaults: defaults)
                note("These are only read. Nothing in them is changed, and nothing is copied.")
                LabeledContent("How to") {
                    Button("Ideas") { AppModel.shared.openHowTo("Ideas") }.buttonStyle(.link).help("Opens the How to card in the main window.")
                }
                .padding(.top, 14)
            }
        }
        .padding(24)
        .frame(width: 640)
    }

    private func note(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
}

private struct StudioRow: View {
    @AppStorage private var folder: String

    init(defaults: UserDefaults?) { _folder = AppStorage(wrappedValue: "", Studio.key, store: defaults) }

    var body: some View {
        LabeledContent("Folder") {
            HStack {
                Text(folder.isEmpty ? "None" : folder).lineLimit(1).truncationMode(.middle).help(folder).frame(maxWidth: .infinity, alignment: .leading)
                if !folder.isEmpty { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: folder, isDirectory: true)]) }.help("Opens the folder's place in Finder.") }
                Button(folder.isEmpty ? "Set up..." : "Change...") { AppModel.shared.openStudio() }.howTo("The studio folder")
            }
        }
    }
}

private struct FolderRow: View {
    let label: String, entry: String
    @AppStorage private var folder: String

    init(label: String, key: String, entry: String, defaults: UserDefaults?) {
        self.label = label
        self.entry = entry
        _folder = AppStorage(wrappedValue: "", key, store: defaults)
    }

    var body: some View {
        LabeledContent(label) {
            HStack {
                Text(folder.isEmpty ? "None" : folder).lineLimit(1).truncationMode(.middle).help(folder).frame(maxWidth: .infinity, alignment: .leading)
                Button("Choose...") { choose() }.howTo(entry)
                Button("Clear") { folder = "" }.disabled(folder.isEmpty).help("Stops reading this folder. Nothing in it is changed.")
            }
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

extension Idea.Stage {
    var folderLabel: String {
        switch self {
        case .idea: return "New ideas"
        case .inProgress: return "In progress"
        case .published: return "Published"
        }
    }
}
