import AppKit
import Document
import Editing
import SwiftUI

/// One open editor. `file` is nil for a new script.
@MainActor
final class ScriptEditor: ObservableObject, Identifiable {
    let file: ScriptFile?
    @Published var title: String
    @Published var text: String
    @Published var problem: String?
    /// Saving back was refused, so offer a new file.
    @Published var saveAsNew = false

    init(file: ScriptFile?) {
        self.file = file
        title = file?.url.deletingPathExtension().lastPathComponent ?? ""
        text = file?.text ?? ""
    }

    var changed: Bool { text != (file?.text ?? "") }
}

struct ScriptEditorView: View {
    @ObservedObject var editor: ScriptEditor
    let model: AppModel
    @State private var confirming = false
    @FocusState private var inTitle: Bool

    private var isEmpty: Bool { editor.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(editor.file == nil ? "New Script" : "Edit Script").font(.title2.bold())
            TextField("Title", text: $editor.title)
                .textFieldStyle(.roundedBorder).font(.title3)
                .focused($inTitle)
                .disabled(editor.file != nil && !editor.saveAsNew)
            TextEditor(text: $editor.text)
                .font(.system(size: 18))
                .scrollContentBackground(.hidden)
                .padding(8)
                .background(Color.control, in: RoundedRectangle(cornerRadius: 8))
                .overlay(alignment: .topLeading) {
                    if editor.text.isEmpty {
                        Text("Type or paste your script").font(.system(size: 18)).foregroundStyle(.secondary)
                            .padding(.leading, 14).padding(.top, 8).allowsHitTesting(false)
                    }
                }
            if let problem = editor.problem { Text(problem).foregroundStyle(.red) }
            HStack {
                Text(editor.file?.url.path ?? "Saves in \(model.scripts.folder.path)")
                    .font(.callout).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                Spacer()
                Button("Cancel") { if editor.changed { confirming = true } else { model.editor = nil } }
                    .keyboardShortcut(.cancelAction)
                Button(editor.saveAsNew ? "Save as New" : "Save") { model.saveScript(editor) }
                    .keyboardShortcut("s")
                    .buttonStyle(.borderedProminent)
                    .disabled(isEmpty)
                    .help("Saves the script and shows it. Cmd+S")
            }
        }
        .padding(20)
        .frame(width: 760, height: 600)
        .onAppear { inTitle = editor.file == nil }
        .interactiveDismissDisabled()
        .confirmationDialog("Discard your changes?", isPresented: $confirming) {
            Button("Discard", role: .destructive) { model.editor = nil }
            Button("Keep Editing", role: .cancel) {}
        }
    }
}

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
        recent = Array(([url] + recent.filter { $0.path != url.path }).prefix(8))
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
