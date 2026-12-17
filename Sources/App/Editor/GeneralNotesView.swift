import Document
import SwiftUI

/// Words about editing the whole video, for whoever edits it next. It opens from the Note button's menu.
struct GeneralNotesPage: View {
    let edit: EditorModel
    @ObservedObject var kits: NoteKitStore
    @ObservedObject var general: GeneralNotes
    @AppStorage("generalTemplateOpen") private var peeking = false
    @State private var height: CGFloat = 220
    @State private var heightAtStart: CGFloat?

    static let tallest: CGFloat = 280
    static let shortest: CGFloat = 110

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Notes for the whole video").font(.headline)
            Text("About how the whole video should be edited, such as the style, captions and music. They are the first thing whoever edits it next reads, and they are never in the picture.")
                .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            HStack {
                Label(general.own ? "This video has its own notes. Changing the template does not change them." : "This video uses your template. Type to make a copy that is this video's own.",
                      systemImage: general.own ? "doc.text" : "doc.on.doc")
                    .font(.callout.weight(.medium)).foregroundStyle(general.own ? Color.primary : Color.accentColor)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Start over from template") { edit.startOverGeneral() }
                    .disabled(!general.own).fixedSize()
                    .howTo("Notes for the whole video")
            }
            DisclosureGroup(isExpanded: $peeking) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("For all your new videos. A video that has no notes of its own shows this. A video that has its own is never changed by it.")
                        .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                    field(Binding(get: { kits.kit.templateText }, set: { kits.setTemplate($0) }), height: 90)
                }
                .padding(.top, 4)
            } label: {
                (Text("Template").font(.callout.weight(.semibold)) + Text("  for all your new videos").font(.callout).foregroundColor(.secondary))
            }
            field(Binding(get: { general.text }, set: { edit.typeGeneral($0) }), height: height)
                .accessibilityLabel("Notes for the whole video")
            grip
        }
        .padding(16)
        .frame(width: 540)
        .onAppear { edit.syncGeneral() }
        .onDisappear { edit.endGeneral() }
        .onChange(of: kits.kit.template) { _, _ in edit.syncGeneral() }
    }

    private func field(_ text: Binding<String>, height: CGFloat) -> some View {
        TextEditor(text: text)
            .font(.system(size: 13))
            .scrollContentBackground(.hidden)
            .padding(6)
            .frame(height: height)
            .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Kit.line).allowsHitTesting(false))
    }

    /// Drag to make the box taller or shorter.
    private var grip: some View {
        Capsule().fill(.secondary.opacity(0.6)).frame(width: 44, height: 5)
            .frame(maxWidth: .infinity, minHeight: 14)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { g in
                let start = heightAtStart ?? height
                heightAtStart = start
                height = min(max(start + g.translation.height, Self.shortest), Self.tallest)
            }.onEnded { _ in heightAtStart = nil })
            .help("Drag to make the box taller or shorter.")
    }
}

/// The Notes tab in Settings: the tags, and the template for notes about the whole video.
struct NotesSettings: View {
    @ObservedObject var kits: NoteKitStore

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 8) {
                Text("Tags").font(.headline)
                Text("A tag tells whoever edits what a note asks for. Its name and meaning are in every export. Renaming a tag changes the notes that have it. A tag you delete is hidden, and notes that have it keep its last name.")
                    .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                ForEach(kits.kit.tags) { tag in row(tag.id) }
                HStack {
                    Button("Add Tag") { kits.add() }
                    Button("Reset to Standard Tags") { kits.resetTags() }.disabled(kits.kit.tags == NoteKit.standardTags)
                        .help("Brings back the nine standard tags with their own words. Tags you added are hidden, and notes that have them keep their names.")
                }
                .padding(.top, 4)
                Text("Shortest note").font(.headline).padding(.top, 14)
                Text("A note shorter than this is shown for this long in exports, so whoever edits has time to read it. It never goes past the end of the video, and the note itself is not changed. 0 turns it off.")
                    .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                HStack {
                    Stepper(value: Binding(get: { kits.kit.minimumNoteLength }, set: { kits.setMinimum($0) }), in: 0...NoteKit.longestMinimum, step: 0.5) {
                        Text(kits.kit.minimumNoteLength == 0 ? "Off" : kits.kit.minimumText).monospacedDigit().frame(minWidth: 48, alignment: .leading)
                    }
                    .fixedSize()
                    .help("How long a short note lasts in an exported video and in its list of notes.")
                    .accessibilityLabel("Shortest note, in seconds")
                    Button("Use 2 s") { kits.setMinimum(NoteKit.defaultMinimum) }.disabled(kits.kit.minimumNoteLength == NoteKit.defaultMinimum)
                }
                Text("Template").font(.headline).padding(.top, 14)
                Text("A starting point for the notes about the whole video, for all your new videos. A video shows it until you change something, and then keeps its own copy. Changing it here never changes a video that has its own notes.")
                    .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                TextEditor(text: Binding(get: { kits.kit.templateText }, set: { kits.setTemplate($0) }))
                    .font(.system(size: 13)).scrollContentBackground(.hidden).padding(6)
                    .frame(height: 150)
                    .background(.black.opacity(0.2), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Kit.line).allowsHitTesting(false))
                    .accessibilityLabel("Template for notes about the whole video")
                HStack {
                    Button("Use the Starter Again") { kits.setTemplate(nil) }.disabled(kits.kit.templateIsStarter)
                    if kits.kit.templateIsStarter { Text("This is the starter, so it is not exported until you change it.").font(.callout).foregroundStyle(.quiet) }
                }
            }
            .textFieldStyle(.kitBox)
            .padding(24)
        }
        .frame(width: 640, height: 540)
        .clipShape(RoundedRectangle(cornerRadius: Kit.Corner.panel, style: .continuous))
    }

    @ViewBuilder private func row(_ id: String) -> some View {
        if let i = kits.kit.tags.firstIndex(where: { $0.id == id }) {
            let tag = kits.kit.tags[i]
            HStack(spacing: 8) {
                Image(systemName: tag.symbol).frame(width: 22, height: 22).foregroundStyle(.white).background(tag.swiftColor, in: RoundedRectangle(cornerRadius: 5))
                TextField("Name", text: Binding(get: { kits.kit.tags.first { $0.id == id }?.name ?? "" }, set: { new in edit(id) { $0.name = new } }))
                    .labelsHidden().frame(width: 120)
                TextField("What it means", text: Binding(get: { kits.kit.tags.first { $0.id == id }?.meaning ?? "" }, set: { new in edit(id) { $0.meaning = new } })).labelsHidden()
                Button { kits.move(id, by: -1) } label: { Image(systemName: "chevron.up") }.disabled(i == 0).help("Move up")
                Button { kits.move(id, by: 1) } label: { Image(systemName: "chevron.down") }.disabled(i == kits.kit.tags.count - 1).help("Move down")
                Button { kits.delete(id) } label: { Image(systemName: "trash") }.help("Delete this tag. Notes that have it keep its name.")
            }
            .buttonStyle(.borderless)
        }
    }

    private func edit(_ id: String, _ change: (inout NoteTag) -> Void) {
        guard let i = kits.kit.tags.firstIndex(where: { $0.id == id }) else { return }
        change(&kits.kit.tags[i])
    }
}
