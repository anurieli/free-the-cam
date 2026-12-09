import Assist
import Document
import Foundation

/// What the person decides about the AI's finds, and what they cut themselves, kept as plain words in a log on this Mac.
/// The AI sees a few of them as examples once there are enough. Nothing here changes the video.
extension EditorModel {
    private func action(_ cut: Timeline.Cut) -> AIAction? {
        switch ItemKind(cut) {
        case .repeats: return .repeats
        case .fillers: return .fillers
        case .slips: return .cleanUp
        default: return nil
        }
    }

    /// Finds of the app's own AI, not what another program suggested or the person cut.
    private func aiFinds(_ ids: [UUID], cut: Bool?) -> [(cut: Timeline.Cut, action: AIAction)] {
        (timeline.cuts + (finds?.cuts ?? [])).compactMap { c in
            guard ids.contains(c.id), c.fill == nil, c.hint != nil, c.hint?.by == nil, cut == nil || c.on == cut, let a = action(c) else { return nil }
            return (c, a)
        }
    }

    /// Before an action that keeps or drops finds. `cutOnly` is for finds that were cut already and are put back.
    func learn(_ choice: Decision.Choice, _ ids: [UUID], step: String, cutOnly: Bool = false) {
        guard learning.on else { return }
        let all = aiFinds(ids, cut: cutOnly ? true : choice == .kept ? false : nil).map { c, a -> Decision in
            let said = spoken(c.start, c.end)
            return Decision(action: a.rawValue, choice: choice, take: take.name, start: c.start, end: c.end, words: said.isEmpty ? (c.hint?.reason ?? "") : said, by: finds?.by)
        }
        learning.record(all.filter { !$0.words.isEmpty }, step: step)
    }

    /// Before the other try is kept instead. The person preferred one, so that is what is remembered.
    func learnSwap(_ id: UUID, instead kept: Timeline.Range? = nil) {
        guard learning.on else { return }
        var all: [Decision] = []
        if let c = (timeline.cuts + (finds?.cuts ?? [])).first(where: { $0.id == id }), c.fill == nil, c.hint?.by == nil, let keep = kept ?? c.hint?.keep {
            let chosen = spoken(c.start, c.end), instead = spoken(keep.start, keep.end)
            if !chosen.isEmpty, !instead.isEmpty {
                all = [Decision(action: AIAction.repeats.rawValue, choice: .swapped, take: take.name, start: c.start, end: c.end, words: chosen, other: instead, by: finds?.by,
                                key: Decision.key(AIAction.repeats.rawValue, take.name, min(c.start, keep.start)))]
            }
        }
        learning.record(all, step: "Keep This One")
    }

    /// After a cut that was made by hand.
    func learnByHand(_ start: Double, _ end: Double, step: String) {
        guard learning.on else { return }
        let said = spoken(start, end)
        learning.record(said.isEmpty ? [] : [Decision(action: AIAction.cleanUp.rawValue, choice: .byHand, take: take.name, start: start, end: end, words: said)], step: step)
    }

    /// Before words are cut in the transcript.
    func learnWords(_ picked: [Range<Int>]) {
        guard learning.on else { return }
        let all = picked.compactMap { r -> Decision? in
            guard r.lowerBound >= 0, r.lowerBound < r.upperBound, r.upperBound <= said.count else { return nil }
            let text = said[r].map(\.text).joined(separator: " ")
            return Decision(action: AIAction.cleanUp.rawValue, choice: .byHand, take: take.name, start: said[r.lowerBound].start, end: said[r.upperBound - 1].end, words: text)
        }
        learning.record(all, step: "Cut Words")
    }
}
