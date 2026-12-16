import Document
import Editing
import Foundation
import Jobs

extension AppModel {
    /// From the Overlays tab, the button over the picture and the Export menu. With jobs on, Claude lays them on the take here. Otherwise the person gets a message to paste, as before.
    func makeOverlays() {
        UserDefaults.standard.set("overlays", forKey: "editTab")
        guard let edit, edit.ready, jobs.block == nil else { return copyFinishedHandoff() }
        edit.endGeneral()
        let training = TrainingFolder.standard
        let read = training.ensureOverlays() ? [training.overlayLessons, training.overlayInstructions].map { Job.Input(kind: .file, path: $0.path) } : []
        do {
            try jobs.start(Self.overlaySentence(edit.timeline, general: edit.generalText, length: edit.length), takes: [edit.take.movie], more: read)
            say("Claude is making them. You can follow it in Jobs")
        } catch { say(error.localizedDescription) }
    }

    /// What the job is asked. Times are in the recording, which is what layers are saved in, so later cuts don't move them.
    static func overlaySentence(_ t: Timeline, general: String, length: Double) -> String {
        let notes = (t.notes ?? []).filter { !$0.text.isEmpty }.sorted { $0.start < $1.start }
        var out = "Add overlays to this take\(notes.isEmpty ? "" : ", as my notes ask")."
        out += "\n\nLay every caption, zoom, picture, graphic, clip and sound on the take with set_layers, so I can move and change each one. Don't make a finished video. My cuts and timing stay as they are."
        out += " If there are files with my instructions and lessons, read them first. Where they say to make a video or to save somewhere else, lay it on the take instead."
        if !notes.isEmpty {
            out += "\n\nMy notes, with when each one shows in the recording:"
            for n in notes {
                let end = n.end.map { min($0, length) } ?? length
                out += "\n- \(String(format: "%.1f to %.1f seconds", n.start, max(end, n.start))): \(n.text)"
            }
            out += "\nget_notes has the rest of them: tags, links and where on the picture."
        }
        let whole = general.trimmingCharacters(in: .whitespacesAndNewlines)
        if !whole.isEmpty { out += "\n\nFor the whole video:\n\(whole)" }
        return out
    }
}
