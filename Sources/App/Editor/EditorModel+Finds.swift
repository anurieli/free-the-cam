import Document
import Editing
import Foundation

/// What was found and not cut yet, and what was cut, for each kind the panel lists.
extension EditorModel {
    /// The words as they are, for knowing what was looked at.
    var fingerprint: String { Edit.Finds.fingerprint(said.map(\.text)) }

    /// Starts a look for what is missing, if it may: the transcript is ready, the sound is loaded, and nothing is recorded.
    func autoFind() {
        guard !closed, case .ready = words, !peaks.isEmpty, mayFind() else { return }
        finder.look(.auto, for: self, finderSource)
    }

    /// What is found and still in the video. Pauses are found in the sound, so they are in `remainingPauses`.
    func found(_ kind: ItemKind) -> [Timeline.Cut] {
        timeline.cuts.filter { $0.isSuggestion && ItemKind($0) == kind }.sorted { $0.start < $1.start }
    }

    /// What is cut, of this kind.
    func cutOnes(_ kind: ItemKind) -> [Timeline.Cut] {
        timeline.cuts.filter { $0.on && $0.gone != true && $0.fill == nil && ItemKind($0) == kind }.sorted { $0.start < $1.start }
    }

    func remainingPauses() -> [Timeline.Pause] { peaks.isEmpty ? [] : pauses(PauseRule(UserDefaults.standard)) }

    /// How many are found and not cut. Nothing left shows no number.
    func left(_ kind: ItemKind) -> Int {
        switch kind {
        case .pauses: return remainingPauses().count
        case .repeats, .fillers, .slips: return found(kind).count
        default: return count(kind)
        }
    }

    /// Puts what was found in the lists. Not a step to undo, and not a cut. nil leaves that kind as it is.
    @discardableResult func put(repeats: [Timeline.Suggestion]?, slips: [Timeline.Suggestion]?, fillers: [Timeline.Suggestion]?, finds new: Edit.Finds?) -> [ItemKind: Int] {
        var n: [ItemKind: Int] = [:]
        let length = length
        keep(finds: new ?? finds) { t in
            for (kind, all) in [(ItemKind.repeats, repeats), (.slips, slips), (.fillers, fillers)] {
                if let all { n[kind] = t.suggest(all, why: kind == .slips ? "Clean up" : kind.why, in: length) }
            }
        }
        return n
    }

    /// What a model found for repeats and slips, if it read this transcript. Clean up uses it so the model isn't asked twice.
    func keptParts() -> [Timeline.Suggestion]? {
        guard finds?.ai == fingerprint else { return nil }
        return timeline.cuts.filter { $0.isSuggestion && $0.hint?.by == nil && ($0.why == "Repeat" || $0.why == "Clean up") }.compactMap { cut in
            cut.hint.map { .init(range: .init(start: cut.start, end: cut.end), hint: $0) }
        }
    }

    /// Cuts one pause.
    func cutPause(_ pause: Timeline.Pause) {
        self.pause()
        change("Cut Pause") { $0.cut([pause], in: length) }
    }

    /// Takes these cuts out of the video again. What was found goes back to the list, and what was made by hand is gone.
    func putBack(_ ids: [UUID]) {
        learn(.declined, ids, step: ids.count == 1 ? "Undo Cut" : "Undo Cuts", cutOnly: true)
        pause()
        change(ids.count == 1 ? "Undo Cut" : "Undo Cuts") { t in
            for i in t.cuts.indices.reversed() where ids.contains(t.cuts[i].id) && t.cuts[i].fill == nil && t.cuts[i].on {
                if t.cuts[i].hint != nil {
                    t.cuts[i].on = false
                    t.cuts[i].hint?.done = nil
                } else {
                    t.cuts.remove(at: i)
                }
            }
        }
    }

    /// Looks again at the video as it is now.
    func lookAgain(_ kind: ItemKind, _ source: Cleaner.Source? = nil) {
        if kind == .pauses { return forgetPauses() }
        finder.look(.again(kind), for: self, source ?? finderSource)
    }
}
