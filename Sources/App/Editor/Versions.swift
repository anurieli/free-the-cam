import Document
import SwiftUI

/// What is asked about a version of the open take.
enum VersionAsk: Equatable {
    case save, rename(FilmVersions.Version), delete(FilmVersions.Version)
}

/// Saving a version of a take, and going from one to another.
extension AppModel {
    /// Why the versions of this take can't be used now.
    private func versionsWait(_ take: TakeItem) -> String? {
        if state != .idle || placing || over != nil { return "Finish recording first" }
        if let why = busy([take]) { return why }
        guard let edit, edit.take.id == take.id else { return nil }
        if edit.typing != nil { return "Finish your note first" }
        if edit.rooming.busy { return "A frame expansion is being made. Try again when it's done." }
        return edit.isSettled ? nil : "The take is still opening. Try again in a moment."
    }

    func askToSaveVersion() {
        guard let edit else { return }
        if let why = versionsWait(edit.take) { return say(why) }
        versionAsk = .save
    }

    /// The take's edit as it is this moment, with what the editor still had in hand.
    private func now(_ take: TakeItem) throws -> Edit {
        if let edit, edit.take.id == take.id {
            guard let now = edit.settled() else { throw TakeLibrary.Problem("The edits of this take can't be saved right now, so nothing was changed.") }
            return now
        }
        var now = try Edit.load(for: take.movie)
        // A take that was never edited has the marks made while recording.
        if now.timeline == nil { now.timeline = Timeline(marks: take.marks, splits: take.splits, removed: take.removed) }
        return now
    }

    private func versionsChanged(_ take: TakeItem) {
        if let edit, edit.take.id == take.id { edit.versions = (try? FilmVersions.load(for: take.movie)) ?? edit.versions }
        library.reload()
    }

    @discardableResult func saveVersion(_ take: TakeItem, name: String? = nil) throws -> FilmVersions.Version {
        if let why = versionsWait(take) { throw TakeLibrary.Problem(why) }
        defer { versionsChanged(take) }
        return try FilmVersions.save(now(take), name: name, for: take.movie)
    }

    /// Returns the version that was saved first, so nothing is lost.
    @discardableResult func openVersion(_ id: UUID, of take: TakeItem) throws -> FilmVersions.Version? {
        if let why = versionsWait(take) { throw TakeLibrary.Problem(why) }
        defer { versionsChanged(take) }
        let kept = try FilmVersions.open(id, now: now(take), for: take.movie)
        if let open = edit, open.take.id == take.id {
            // Opened again, at the same moment: another version can have other parts, cameras and layers.
            let at = open.head.time
            open.stopSaving()
            closeEditor()
            let new = EditorModel(open.take)
            new.start(at: at)
            use(new)
        }
        return kept
    }

    func renameVersion(_ id: UUID, of take: TakeItem, to name: String) throws {
        defer { versionsChanged(take) }
        try FilmVersions.rename(id, to: name, for: take.movie)
    }

    func deleteVersion(_ id: UUID, of take: TakeItem) throws {
        defer { versionsChanged(take) }
        try FilmVersions.delete(id, for: take.movie)
    }
}

struct SaveVersionButton: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel

    var body: some View {
        Button("Save version") { model.askToSaveVersion() }.buttonStyle(.pill).fixedSize().focusable(false).howTo("Save a version")
    }
}

/// Every version of the open take, newest first. A click opens one.
struct VersionsMenu: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel

    var body: some View {
        let all = Array(edit.versions.versions.reversed())
        PillMenu {
            if !all.isEmpty {
                Section("Open a version") {
                    ForEach(all) { v in Toggle(Self.line(v), isOn: Binding(get: { v.id == edit.versions.current }, set: { _ in open(v) })) }
                }
                Divider()
            }
            Button("Save Version...") { model.askToSaveVersion() }
            if !all.isEmpty {
                Menu("Rename") { ForEach(all) { v in Button(Self.line(v)) { model.versionAsk = .rename(v) } } }
                Menu("Delete") { ForEach(all) { v in Button(Self.line(v)) { model.versionAsk = .delete(v) } } }
            }
        } face: { Text(all.isEmpty ? "Versions" : FilmVersions.label(all.count)) }
        .fixedSize().focusable(false).howTo("Go to another version")
    }

    static func line(_ v: FilmVersions.Version) -> String { "\(v.name)  \u{00B7}  \(v.createdAt.formatted(date: .abbreviated, time: .shortened))" }

    private func open(_ v: FilmVersions.Version) {
        model.attempt {
            let kept = try model.openVersion(v.id, of: edit.take)
            model.say(kept == nil ? "Opened \(v.name)" : "Opened \(v.name). What you had is saved as \u{201C}\(FilmVersions.beforeSwitching)\u{201D}.")
        }
    }
}

/// A version's name, and whether to delete one.
struct VersionQuestions: ViewModifier {
    @ObservedObject var model: AppModel
    @State private var name = ""

    private var asksName: Binding<Bool> {
        Binding(get: { switch model.versionAsk { case .save, .rename: true; default: false } }, set: { if !$0 { model.versionAsk = nil } })
    }
    private var leaving: FilmVersions.Version? { if case let .delete(v) = model.versionAsk { v } else { nil } }

    func body(content: Content) -> some View {
        content
            .onChange(of: model.versionAsk) { _, ask in if case let .rename(v) = ask { name = v.name } else { name = "" } }
            .alert(model.versionAsk == .save ? "Save version" : "Rename version", isPresented: asksName, presenting: model.versionAsk) { ask in
                TextField(ask == .save ? model.edit?.versions.nextName ?? "Name" : "Name", text: $name)
                Button("Save") { answer(ask) }
                Button("Cancel", role: .cancel) {}
            } message: { ask in
                if ask == .save { Text("Keeps the whole edit as it is now. Leave the name empty for \(model.edit?.versions.nextName ?? "the next number").") }
            }
            .confirmationDialog("Delete \u{201C}\(leaving?.name ?? "")\u{201D}?", isPresented: Binding(get: { leaving != nil }, set: { if !$0 { model.versionAsk = nil } }), presenting: leaving) { v in
                Button("Delete Version", role: .destructive) { if let take = model.edit?.take { model.attempt { try model.deleteVersion(v.id, of: take) } } }
                Button("Cancel", role: .cancel) {}
            } message: { _ in Text("It goes to the Trash. The film you have open and your other versions stay.") }
    }

    private func answer(_ ask: VersionAsk) {
        guard let take = model.edit?.take else { return }
        model.attempt {
            if case let .rename(v) = ask { return try model.renameVersion(v.id, of: take, to: name) }
            model.say("Saved \(try model.saveVersion(take, name: name).name)")
        }
    }
}
