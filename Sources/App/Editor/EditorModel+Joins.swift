import Document
import Editing
import Foundation

/// Finds where a part that was added meets the recording. They are local rules on the transcript, so they run by themselves, and again whenever a part is added, changed or removed.
extension EditorModel {
    /// Where in the recording each later recording starts.
    var continuedAt: [Double] {
        guard let media else { return [] }
        var at = media.ownLength, out: [Double] = []
        for part in media.more.dropLast() {
            out.append(at)
            at += part.length
        }
        return media.more.isEmpty ? [] : out + [at]
    }

    /// Looks at the joins, if the words changed since the last look. With `force`, always.
    func findJoins(force: Bool = false) {
        guard !closed, case .ready = words, mayFind() else { return }
        let key = Joins.fingerprint(said, timeline, continued: continuedAt)
        guard force || finds?.joins != key else { return }
        put(joins: Joins.find(in: said, timeline, continued: continuedAt), key: key)
    }

    /// Replaces the finds made at joins, and only those. The ones the rules and the AI found stay as they are.
    func put(joins found: Joins.Found, key: String) {
        var store = finds ?? Edit.Finds()
        let before = store.cuts ?? [], old = before.filter { $0.hint?.join == true }
        var scratch = Timeline()
        scratch.suggest(found.repeats, why: Self.why(.repeats), in: length)
        scratch.suggest(found.slips, why: Self.why(.slips), in: length, replace: false)
        // The same find keeps its place, so what is selected stays selected.
        let new = scratch.cuts.map { c -> Timeline.Cut in
            var c = c
            if let same = old.first(where: { $0.why == c.why && abs($0.start - c.start) < 0.05 && abs($0.end - c.end) < 0.05 && $0.hint == c.hint }) { c.id = same.id }
            return c
        }
        store.joins = key
        store.cuts = (before.filter { $0.hint?.join != true } + new).sorted { $0.start < $1.start }.nilIfEmpty
        if store != finds { keep(finds: store) }
    }

    /// What the joins found and is not cut or declined, for Clean up.
    func joinParts() -> [Timeline.Suggestion] {
        (found(.repeats) + found(.slips)).filter { $0.hint?.join == true }.compactMap { cut in
            cut.hint.map { .init(range: .init(start: cut.start, end: cut.end), hint: $0) }
        }
    }
}

private extension Array {
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}
