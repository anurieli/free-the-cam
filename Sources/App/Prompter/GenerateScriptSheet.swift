import Assist
import Capture
import SwiftUI

/// Holds the Generate Script sheet. Generate closes it at once; the script is written in the background and opens when it is done.
struct GenerateScriptSheets: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Color.clear.sheet(isPresented: $model.showGenerate) { GenerateScriptSheet(model: model).kitSheet() }
    }
}

/// What the script is about, its type, style and length. Writes a new file; the open script is never touched.
struct GenerateScriptSheet: View {
    let model: AppModel
    @ObservedObject private var maker: ScriptMaker
    @State private var dropping = false

    init(model: AppModel) {
        self.model = model
        _maker = ObservedObject(wrappedValue: model.scriptMaker)
    }

    /// Generate Script does not open while anything is being written, so this is a guard.
    private var busy: Bool { maker.working != nil }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Generate Script").font(.system(size: 17, weight: .bold))
                Spacer()
                AISettingsButton.gear(.scripts).buttonStyle(.borderless)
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
            if !maker.audiences.isEmpty {
                Picker("Audience", selection: $maker.audience) {
                    Text("None").tag("")
                    ForEach(maker.audiences) { Text($0.name).tag($0.name) }
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Picker("Length", selection: Binding(get: { maker.length.seconds }, set: { maker.length = ScriptLength(seconds: $0) })) {
                    ForEach(ScriptLength.allCases.filter(\.short)) { Text($0.label).tag($0.seconds) }
                    Divider()
                    ForEach(ScriptLength.allCases.filter { !$0.short }) { Text($0.label).tag($0.seconds) }
                }
                Text(maker.length.short ? "Short form" : "Long form, in parts you can cut into reels")
                    .font(.callout).foregroundStyle(.quiet)
            }
            if maker.libraryMissing {
                HStack(alignment: .firstTextBaseline) {
                    Text("Your content library folder can't be found. Using the built-in types.")
                        .foregroundStyle(Kit.amber).fixedSize(horizontal: false, vertical: true)
                    Spacer()
                    AISettingsButton(page: .scripts) { Text("Settings") }.howTo("Content library folder")
                }
            }
            if let problem = maker.problem {
                Text(problem).foregroundStyle(Kit.warn).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Spacer()
                Button("Cancel") { model.showGenerate = false }
                    .keyboardShortcut(.cancelAction)
                Button("Generate") { generate() }
                    .buttonStyle(.pillMain).keyboardShortcut(.defaultAction)
                    .disabled(busy)
            }
        }
        .padding(18)
        .frame(width: 460)
        .onDisappear { maker.sheetClosed() }
    }

    private var about: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("About")
            ZStack(alignment: .topLeading) {
                TextEditor(text: $maker.about).font(.system(size: 13)).scrollContentBackground(.hidden).padding(4)
                    .accessibilityLabel("About")
                if maker.about.isEmpty {
                    Text("Paste a link, notes or an essay.")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).padding(9).allowsHitTesting(false)
                }
            }
            .frame(height: 110)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    /// A reel's link, its video dropped in, or its words pasted. Pasted words are used first, then the link, then the video.
    private var copy: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField("Reel link", text: $maker.copyLink).textFieldStyle(.kitBox)
            Text(maker.copyVideo?.lastPathComponent ?? "or drop a video here")
                .font(.system(size: 12)).foregroundStyle(maker.copyVideo == nil ? Kit.quiet : .white)
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: .infinity, minHeight: 46)
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(dropping ? Color.white : .white.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [4])))
                .contentShape(Rectangle())
                .dropDestination(for: URL.self) { urls, _ in drop(urls) } isTargeted: { dropping = $0 }
                .accessibilityLabel(maker.copyVideo.map { "Reel video: \($0.lastPathComponent)" } ?? "Drop a reel's video here")
            ZStack(alignment: .topLeading) {
                TextEditor(text: $maker.copyWords).font(.system(size: 13)).scrollContentBackground(.hidden).padding(4)
                    .accessibilityLabel("The reel's words")
                if maker.copyWords.isEmpty {
                    Text("or paste the reel's words")
                        .font(.system(size: 13)).foregroundStyle(.white.opacity(0.7)).padding(9).allowsHitTesting(false)
                }
            }
            .frame(height: 60)
            .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    private static let notVideo = "That isn't a video."

    /// Only a video file is taken; anything else is refused and the sheet says why.
    private func drop(_ urls: [URL]) -> Bool {
        guard let url = urls.first, url.isFileURL, Importer.isVideo(url) else {
            maker.problem = Self.notVideo
            return false
        }
        if maker.problem == Self.notVideo { maker.problem = nil }
        maker.copyVideo = url
        // A link would be used before it.
        maker.copyLink = ""
        return true
    }

    private func generate() {
        guard !busy else { return }
        guard model.state == .idle else {
            maker.problem = "Stop the take first"
            return
        }
        if let why = maker.cantStart() {
            maker.problem = why
            return
        }
        maker.startedFromSheet()
        model.showGenerate = false
        model.startGenerating()
    }
}
