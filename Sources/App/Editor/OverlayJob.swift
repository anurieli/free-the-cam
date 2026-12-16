import Document
import Editing
import Foundation
import Jobs

extension AppModel {
    /// What a click on Make Overlays does.
    enum OverlayStep: Equatable {
        /// Not now, and why.
        case wait(String)
        /// Background work is off: the person picks.
        case ask
        /// Claude Code isn't there: a message to paste.
        case copy
        case start
    }

    /// `noClaude` comes first: turning jobs on wouldn't help without Claude Code.
    nonisolated static func overlayStep(wait: String?, isOn: Bool, noClaude: Bool) -> OverlayStep {
        if let wait { return .wait(wait) }
        if noClaude { return .copy }
        return isOn ? .start : .ask
    }

    /// Stays at the top of the room long enough to read, with a way to what it's about.
    struct OverlayNotice: Equatable {
        let id = UUID()
        let text: String
        /// The job it opens.
        var job: String?
    }

    /// From the Overlays tab, the button over the picture and the Export menu. It always says what it did.
    func makeOverlays() {
        guard let edit else { return }
        UserDefaults.standard.set("overlays", forKey: "editTab")
        switch Self.overlayStep(wait: edit.notReady, isOn: jobs.isOn, noClaude: jobs.answerBlock != nil) {
        case let .wait(why): tell(.init(text: why))
        case .ask:
            edit.pause()
            askingOverlays = true
        case .copy: copyFinishedHandoff(Self.noClaudeHere)
        case .start: startOverlays()
        }
    }

    static let noClaudeHere = "Claude Code isn't on this Mac, so Claude can't work here. "

    /// The person clicked Turn On and Make.
    func turnOnAndMakeOverlays() {
        jobs.turn(on: true)
        startOverlays()
    }

    /// `stays`: until the next one, or Dismiss.
    func tell(_ notice: OverlayNotice?, stays: Bool = false) {
        overlayNotice = notice
        guard let notice, !stays else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in
            MainActor.assumeIsolated { if self?.overlayNotice?.id == notice.id { self?.overlayNotice = nil } }
        }
    }

    private func startOverlays() {
        guard let edit else { return }
        edit.endGeneral()
        let training = TrainingFolder.standard
        let read = training.ensureOverlays() ? [training.overlayLessons, training.overlayInstructions].map { Job.Input(kind: .file, path: $0.path) } : []
        do {
            let id = try jobs.start(Self.overlaySentence(edit.timeline, general: edit.generalText, length: edit.length), takes: [edit.take.movie], more: read)
            tell(.init(text: "Claude started on your overlays. Follow it in Jobs.", job: id))
        } catch {
            tell(nil)
            problem = "The overlays didn't start. \(error.localizedDescription)"
        }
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
