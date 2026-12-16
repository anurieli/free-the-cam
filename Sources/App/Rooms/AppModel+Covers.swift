import Combine
import Document
import Editing
import Foundation
import Interop
import Jobs
import Render

/// The files behind library clips that lie over a take, from the one list the Library shows.
struct FootageAssets: LayerAssets {
    let library: @MainActor @Sendable () -> LibraryModel?

    func clip(_ id: String, original: Bool) async -> LayerSource {
        await library()?.source(id, original: original) ?? .missing("Open Free the Cam again to find it.")
    }
}

extension AppModel {
    /// From the start of the app.
    func followCovers() {
        LayerLibrary.assets = FootageAssets { [weak self] in self?.footageRoom }
        coverWatch = jobs.$all.combineLatest(library.$takes).debounce(for: .milliseconds(300), scheduler: RunLoop.main).sink { [weak self] jobs, takes in
            MainActor.assumeIsolated {
                guard let room = self?.footageRoom, !room.made.isEmpty || jobs.contains(where: { $0.job.clips?.isEmpty == false }) else { return }
                Task { room.use(made: await Task.detached(priority: .utility) { MadeClips.read(jobs, takes: takes) }.value) }
            }
        }
    }

    /// Tells Footage which clips a take uses, a moment after they changed.
    func followUses(of edit: EditorModel) {
        usesWatch = edit.$timeline.map(\.libraryClips).removeDuplicates().combineLatest(footageRoom.$state.removeDuplicates())
            .debounce(for: .seconds(1.5), scheduler: RunLoop.main).sink { [weak self, weak edit] _ in
                MainActor.assumeIsolated { if let self, let edit { self.tellUses(of: edit) } }
            }
    }

    func tellUses(of edit: EditorModel) {
        // Edits that could not be read say nothing about what is used.
        guard edit.isReadable else { return }
        footageRoom.uses(edit.take.name, title: edit.take.title, edit.timeline.libraryClips)
    }
}
