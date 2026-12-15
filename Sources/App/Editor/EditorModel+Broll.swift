import Document
import Editing
import Foundation

/// Covering what you say with a clip. The talking goes on underneath, and nothing is ever copied.
extension EditorModel {
    /// What the next clip would cover.
    enum CoverPlace: Equatable {
        /// The B-roll that is selected gets another clip.
        case swap(Layer)
        /// In the recording, with the words said there.
        case over(Timeline.Range, String)
        case nowhere(String)
    }

    /// The words you picked, the B-roll you picked, or else the sentence at the playhead.
    var coverPlace: CoverPlace {
        let words = said
        if let pick = wordPick, pick.upperBound <= words.count {
            return timeline.span(of: pick, in: words).map { CoverPlace.over($0, spoken(pick)) } ?? .nowhere("Those words are cut, so there is nothing to cover.")
        }
        if let l = selectedLayer, l.kind == .broll { return .swap(l) }
        if let i = currentWord { return place(around: i) }
        let start = head.recorded, end = min(length, start + 4)
        return end - start >= Layer.shortest ? .over(.init(start: start, end: end), "") : .nowhere("The take ends here. Click a word to pick another place.")
    }

    private func place(around i: Int) -> CoverPlace {
        let words = said
        guard let r = timeline.sentence(around: i, in: words), let span = timeline.span(of: r, in: words) else { return .nowhere("A clip can't lie over a part that was cut or added. Click another word.") }
        return .over(span, spoken(r))
    }

    private func spoken(_ r: Range<Int>) -> String { said[r].filter { !timeline.isCut($0) }.map { $0.text.trimmingCharacters(in: .whitespaces) }.joined(separator: " ") }

    func cover(_ c: Cover) { cover(c, at: coverPlace) }
    /// From a drop on a word.
    func cover(_ c: Cover, word i: Int) { cover(c, at: place(around: i)) }

    private func cover(_ c: Cover, at place: CoverPlace) {
        var id: String?
        switch place {
        case let .nowhere(why): onSay?(why); return
        case let .swap(l):
            change("Swap B-roll") { $0.swapLayer(l.id, for: c) }
            id = l.id
        case let .over(r, _):
            change(timeline.cover(over: r) == nil ? "Add B-roll" : "Swap B-roll") { id = $0.cover(c, over: r) }
        }
        guard let l = id.flatMap({ timeline.layer($0) }) else { return }
        if playing { pause() }
        seek(l.start)
        var asked = l.length
        if case let .over(r, _) = place { asked = r.length } else if case let .swap(old) = place { asked = old.length }
        onSay?(l.length < asked - 0.1 ? "\(c.name) is \(String(format: "%.1f", l.length)) seconds, so it covers only the first part" : "\(c.name) covers \(Layer.clock(l.start)) to \(Layer.clock(l.end))")
    }

    /// Beside the words: the library, or what was there before.
    func toggleFootage() { inspector = inspector == .footage ? .layers : .footage }

    /// One entry for each clip that lies over this take, by where it's first used.
    var usedClips: [(id: String, name: String, layers: [Layer])] {
        var out: [(id: String, name: String, layers: [Layer])] = []
        for l in timeline.layers(.broll) {
            guard let id = l.clip ?? l.asset.map(MadeClips.id) else { continue }
            if let i = out.firstIndex(where: { $0.id == id }) { out[i].layers.append(l) } else { out.append((id, l.label, [l])) }
        }
        return out
    }
}
