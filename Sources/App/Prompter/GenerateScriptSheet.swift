import Assist
import Capture
import SwiftUI

/// Holds the Generate Script sheet. A new script opens once the sheet has gone, so the window is free to switch.
struct GenerateScriptSheets: View {
    @ObservedObject var model: AppModel
    @State private var made: URL?

    var body: some View {
        Color.clear.sheet(isPresented: $model.showGenerate, onDismiss: open) {
            GenerateScriptSheet(model: model) { made = $0 }
        }
    }

    private func open() {
        guard let url = made else { return }
        made = nil
        model.openRecent(url)
    }
}

/// What the script is about, its type, style and length. Writes a new file; the open script is never touched.
struct GenerateScriptSheet: View {
    let model: AppModel
    @ObservedObject private var maker: ScriptMaker
    /// Called with the new file, just before the sheet closes.
    private let done: (URL) -> Void
    @State private var dropping = false

    init(model: AppModel, done: @escaping (URL) -> Void) {
        self.model = model
        self.done = done
        _maker = ObservedObject(wrappedValue: model.scriptMaker)
    }

    private var busy: Bool { maker.working != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Generate Script").font(.system(size: 17, weight: .bold))
                Spacer()
                Button {
                    model.showGenerate = false
                    model.explain("Generate Script")
                } label: { Image(systemName: "questionmark.circle") }
                    .buttonStyle(.borderless)
                    .disabled(busy)
                    .howTo("Generate Script")
                    .accessibilityLabel("How to generate a script")
            }
            about
            Picker("Type", selection: $maker.type) {
                ForEach(maker.types) { Text($0.name).tag($0.name) }
            }
            Picker("Style", selection: $maker.style) {
                Text("None").tag(ScriptMaker.StylePick.none)
                ForEach(maker.styles) { Text($0.name).tag(ScriptMaker.StylePick.saved($0.name)) }
                Divider()
                Text("From a link or video...").tag(ScriptMaker.StylePick.copy)
            }
            .howTo("Copy a style")
            if maker.style == .copy { copy }
            VStack(alignment: .leading, spacing: 4) {
                Picker("Length", selection: Binding(get: { maker.length.seconds }, set: { maker.length = ScriptLength(seconds: $0) })) {
                    ForEach(ScriptLength.allCases.filter(\.short)) { Text($0.label).tag($0.seconds) }
                    Divider()
                    ForEach(ScriptLength.allCases.filter { !$0.short }) { Text($0.label).tag($0.seconds) }
                }
                Text(maker.length.short ? "Short form" : "Long form, in parts you can cut into reels")
                    .font(.callout).foregroundStyle(.secondary)
            }
            if maker.libraryMissing {
                HStack(alignment: .firstTextBaseline) {
                    Text("Your content library folder can't be found. Using the built-in types.")
                        .foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    AISettingsButton { Text("Settings") }.howTo("Content library folder")
                }
            }
            if let problem = maker.problem {
                Text(problem).foregroundStyle(.red).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                if let working = maker.working {
                    ProgressView().controlSize(.small)
                    Text(working).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Cancel") {
                    if busy { maker.cancel() } else { model.showGenerate = false }
                }
                .keyboardShortcut(.cancelAction)
                Button("Generate") { generate() }
                    .keyboardShortcut(.defaultAction)
                    .disabled(busy)
            }
        }
        .padding(18)
        .frame(width: 460)
        .onDisappear { maker.cancel() }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("About")
            ZStack(alignment: .topLeading) {
                TextEditor(text: $maker.about).font(.system(size: 13)).scrollContentBackground(.hidden).padding(4)
                    .accessibilityLabel("About")
                if maker.about.isEmpty {
                    Text("Paste a link, notes or an essay.")
                        .font(.system(size: 13)).foregroundStyle(.tertiary).padding(9).allowsHitTesting(false)
                }
            }
            .frame(height: 110)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    /// A reel's link, or its video dropped in.
    private var copy: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Reel link", text: $maker.copyLink).textFieldStyle(.roundedBorder)
            Text(maker.copyVideo?.lastPathComponent ?? "or drop a video here")
                .font(.system(size: 12)).foregroundStyle(maker.copyVideo == nil ? .secondary : .primary)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, minHeight: 46)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(dropping ? Color.accentColor : .white.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [4])))
                .contentShape(Rectangle())
                .onDrop(of: [.fileURL], isTargeted: $dropping) { providers in drop(providers) }
                .accessibilityLabel(maker.copyVideo.map { "Reel video: \($0.lastPathComponent)" } ?? "Drop a reel's video here")
        }
    }

    private func drop(_ providers: [NSItemProvider]) -> Bool {
        guard let p = providers.first, p.canLoadObject(ofClass: URL.self) else { return false }
        _ = p.loadObject(ofClass: URL.self) { url, _ in
            guard let url, Importer.isVideo(url) else { return }
            Task { @MainActor in
                maker.copyVideo = url
                // A link would be used first.
                maker.copyLink = ""
            }
        }
        return true
    }

    private func generate() {
        guard !busy else { return }
        Task {
            guard let url = await maker.generate() else { return }
            done(url)
            model.showGenerate = false
        }
    }
}
