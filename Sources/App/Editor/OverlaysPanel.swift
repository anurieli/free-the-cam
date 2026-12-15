import AppKit
import Document
import Jobs
import SwiftUI

/// The last stage: Claude adds overlays on top of the finished cut, as the notes ask. The notes, the button that starts it, and what Claude made.
struct OverlaysPanel: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel
    @ObservedObject var jobs: JobCenter

    var body: some View {
        let notes = (edit.timeline.notes ?? []).sorted { $0.start < $1.start }
        let made = Exports.of(edit.take.movie).filter { $0.kind == "overlays" }
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                let inApp = jobs.block == nil
                Text("Claude adds captions, logos, graphics, b-roll and sound effects on top of your finished cut. Your notes say what goes where. Your cuts and timing stay as they are.")
                    .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                Button { model.makeOverlays() } label: { Label(inApp ? "Make Overlays" : "Make Overlays with Claude", systemImage: "sparkles").frame(maxWidth: .infinity) }
                    .controlSize(.large).buttonStyle(.pillMain)
                    .disabled(!edit.ready || model.exporting)
                    .howTo("Overlays")
                Text(inApp ? "Claude works on it here, in the background. Each overlay lands on the take, so you can move it, change it or take it back."
                     : "Copies a message for Claude with the finished video and your notes. Paste it into Claude. What it makes shows below.")
                    .font(.caption).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                if jobs.block == .off {
                    AISettingsButton(page: .overlays) { Text("Or let Claude do it here, in the background") }.buttonStyle(.kitLink).font(.caption).howTo("Let Claude work in the background")
                }
                TakeJobs(model: model, jobs: jobs, take: edit.take)
                KitLine()
                HStack {
                    Text(notes.isEmpty ? "No notes yet" : notes.count == 1 ? "1 note" : "\(notes.count) notes").font(.headline)
                    Spacer()
                    Button("Whole Video...") { edit.openGeneral() }.help(HelpCatalog.tip("Notes for the whole video"))
                }
                if notes.isEmpty {
                    Text("Press W on the picture where something should go, and say what: a logo, a photo, a headline.")
                        .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                }
                ForEach(notes) { note in
                    Button { edit.seek(note.start) } label: {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(clockText(note.start)).font(.system(size: 12).monospacedDigit()).foregroundStyle(.quiet)
                            Text(note.text.isEmpty ? "No words" : note.text).font(.system(size: 13)).lineLimit(2).multilineTextAlignment(.leading)
                            Spacer(minLength: 0)
                        }.contentShape(Rectangle())
                    }.buttonStyle(.plain).help("Goes there.")
                }
                if !made.isEmpty {
                    KitLine()
                    Text("Made by Claude").font(.headline)
                    ForEach(made, id: \.url) { export in
                        HStack {
                            Button(export.label) { if let video = export.videos.first { NSWorkspace.shared.open(video) } else { NSWorkspace.shared.activateFileViewerSelecting([export.url]) } }
                                .help("Plays it.")
                            Spacer()
                            if let caption = export.caption {
                                Button("Copy Caption") {
                                    guard let text = Exports.captionText(caption) else { return model.say("The caption is empty") }
                                    AppModel.copy(text)
                                    model.say("Copied")
                                }
                            }
                        }
                    }
                }
                KitLine()
                AISettingsButton(page: .overlays) { Text("How Claude makes them...") }
            }
        }
    }
}
