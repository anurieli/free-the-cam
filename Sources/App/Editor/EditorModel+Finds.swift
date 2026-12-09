import Document
import Editing
import Foundation

/// What was found and not cut yet, and what was cut, for each kind the panel lists.
/// Finds live in the take's `finds`, apart from the timeline, so undo never takes one away.
/// A find shows only while no cut covers it, and a find that was declined stays out.
extension EditorModel {
    /// The words as they are, for knowing what was looked at.
    var fingerprint: String { Edit.Finds.fingerprint(said.map(\.text)) }

    /// Starts a look for what is missing, if it may: the transcript is ready, the sound is loaded, and nothing is recorded.
    func autoFind() {
        guard !closed, case .ready = words, !peaks.isEmpty, mayFind() else { return }
        finder.look(.auto, for: self, finderSource)
    }

    /// How a find of this kind is called in a cut and in `declined`.
    static func why(_ kind: ItemKind) -> String { kind == .slips ? "Clean up" : kind.why }

    /// What is found and not cut, for every kind at once. Pauses are found in the sound, so they are in `remainingPauses`.
    private var allFound: [ItemKind: [Timeline.Cut]] {
        if let findCache, findCache.version == findVersion { return findCache.found }
        let declined = timeline.declined ?? []
        let made = Timeline.merged(timeline.cuts.filter { $0.on && $0.gone != true && $0.fill == nil }.map { .init(start: $0.start, end: $0.end) }, in: length)
        func covered(_ c: Timeline.Cut) -> Bool {
            let length = c.end - c.start
            guard length > 0 else { return true }
            var inside = 0.0
            for r in made where r.end > c.start && r.start < c.end { inside += min(r.end, c.end) - max(r.start, c.start) }
            return inside >= length * 0.8
        }
        var out: [ItemKind: [Timeline.Cut]] = [:]
        let inTimeline = timeline.cuts.filter(\.isSuggestion)
        let listed = inTimeline + (finds?.cuts ?? []).filter { s in !inTimeline.contains { $0.why == s.why && abs($0.start - s.start) < 0.05 && abs($0.end - s.end) < 0.05 } }
        let others = listed.filter { $0.hint?.join != true }
        for c in listed where c.fill == nil {
            let kind = ItemKind(c)
            guard kind != .cuts, !covered(c), !declined.contains(where: { $0.covers(c.start, c.end, c.why) }) else { continue }
            // Its try that stays was cut since, by a cut or by keeping another one: it is not a find any more.
            if let keep = c.hint?.keep, covered(.init(start: keep.start, end: keep.end, why: c.why)) { continue }
            // A find at a join that another find has already.
            if c.hint?.join == true, others.contains(where: { $0.duplicates(c) }) { continue }
            out[kind, default: []].append(c)
        }
        for kind in out.keys { out[kind]?.sort { $0.start < $1.start } }
        findCache = (findVersion, out)
        return out
    }

    func found(_ kind: ItemKind) -> [Timeline.Cut] { allFound[kind] ?? [] }

    /// What the list of finds shows. Tries at one line are one row.
    func foundRows(_ kind: ItemKind) -> [Retakes.Row] { kind == .repeats ? Retakes.rows(found(kind)) : found(kind).map { .one($0) } }

    /// What Already cut shows.
    func cutRows(_ kind: ItemKind) -> [Retakes.Row] { kind == .repeats ? Retakes.rows(cutOnes(kind)) : cutOnes(kind).map { .one($0) } }

    /// Every find that is left, of any kind, for the timeline to show.
    var suggested: [Timeline.Cut] { allFound.values.flatMap { $0 } }

    /// What is cut, of this kind.
    func cutOnes(_ kind: ItemKind) -> [Timeline.Cut] {
        timeline.cuts.filter { $0.on && $0.gone != true && $0.fill == nil && ItemKind($0) == kind }.sorted { $0.start < $1.start }
    }

    func remainingPauses() -> [Timeline.Pause] { peaks.isEmpty ? [] : pauses(PauseRule(UserDefaults.standard)) }

    /// How many are found and not cut. Nothing left shows no number.
    func left(_ kind: ItemKind) -> Int {
        switch kind {
        case .pauses: return remainingPauses().count
        case .repeats: return foundRows(.repeats).count
        case .fillers, .slips: return found(kind).count
        default: return count(kind)
        }
    }

    /// Puts what was found in the list of finds. Not a step to undo, and not a cut. nil leaves that kind as it is. What was declined is kept, so Show declined can bring it back, but it is not listed or counted.
    @discardableResult func put(repeats: [Timeline.Suggestion]?, slips: [Timeline.Suggestion]?, fillers: [Timeline.Suggestion]?, finds new: Edit.Finds?) -> [ItemKind: Int] {
        var n: [ItemKind: Int] = [:], store = new ?? finds ?? Edit.Finds()
        // `new` was copied before the look began, so what is listed now wins.
        store.cuts = finds?.cuts
        store.joins = finds?.joins
        let declined = timeline.declined ?? []
        for (kind, all) in [(ItemKind.repeats, repeats), (.slips, slips), (.fillers, fillers)] {
            guard let all else { continue }
            let why = Self.why(kind)
            var scratch = Timeline()
            scratch.suggest(all, why: why, in: length)
            // What was found at joins is its own pass, and stays.
            store.cuts = (store.cuts ?? []).filter { $0.why != why || $0.hint?.join == true } + scratch.cuts
            n[kind] = scratch.cuts.filter { c in !declined.contains { $0.covers(c.start, c.end, why) } }.count
        }
        store.cuts = store.cuts?.sorted { $0.start < $1.start }
        keep(finds: store)
        return n
    }

    /// What a model found for repeats and slips, if it read this transcript. Clean up uses it so the model isn't asked twice.
    func keptParts() -> [Timeline.Suggestion]? {
        guard finds?.ai == fingerprint else { return nil }
        return (found(.repeats) + found(.slips)).filter { $0.hint?.by == nil }.compactMap { cut in
            cut.hint.map { .init(range: .init(start: cut.start, end: cut.end), hint: $0) }
        }
    }

    // MARK: Cutting and not cutting

    /// Cuts these finds. A find stays in the list of finds, hidden under its cut, so undoing the cut brings it back.
    func accept(_ ids: [UUID]) {
        learn(.kept, ids, step: "Cut")
        pause()
        let stored = (finds?.cuts ?? []).filter { ids.contains($0.id) }, length = length
        change("Cut") { t in
            for i in t.cuts.indices where ids.contains(t.cuts[i].id) { t.cuts[i].on = true }
            for why in Set(stored.map(\.why)) {
                t.suggest(stored.filter { $0.why == why }.compactMap { c in c.hint.map { .init(range: .init(start: c.start, end: c.end), hint: $0) } }, why: why, in: length, replace: false, on: true)
            }
        }
    }

    /// Finds are declined, and cuts are taken away. A declined find is not found again.
    func dontCut(_ ids: [UUID]) {
        learn(.declined, ids, step: "Don't Cut")
        pause()
        let stored = Set((finds?.cuts ?? []).map(\.id))
        change("Don't Cut") { t in
            for c in t.cuts where ids.contains(c.id) && c.isSuggestion { t.decline(c.start, c.end, c.why) }
            for c in (finds?.cuts ?? []) where ids.contains(c.id) && stored.contains(c.id) { t.decline(c.start, c.end, c.why) }
            t.cuts.removeAll { ids.contains($0.id) && $0.fill == nil }
        }
    }

    /// Says no to a pause.
    func dontCut(_ pause: Timeline.Pause) {
        guard case let .recording(r)? = pause.places.first else { return }
        change("Don't Cut") { $0.decline(r.start, r.end, Timeline.Cut.pause) }
    }

    /// How many of this kind were declined.
    func declinedCount(_ kind: ItemKind) -> Int {
        let why = Self.why(kind)
        return (timeline.declined ?? []).filter { $0.why == why }.count
    }

    /// Shows what was declined again.
    func showDeclined(_ kind: ItemKind) {
        let why = Self.why(kind)
        change("Show Declined") { $0.declined = $0.declined?.filter { $0.why != why }.nilIfEmpty }
    }

    /// Of several tries, this one stays and the others are cut. A find that is not cut yet changes in the list. One step to undo when it changes cuts.
    func keepInstead(_ id: UUID) {
        let found = finds?.cuts?.contains { $0.id == id } == true
        var pool = found ? finds?.cuts ?? [] : timeline.cuts
        learnSwap(id, instead: Retakes.groups(pool).first { $0.cuts.contains { $0.id == id } }?.kept)
        guard Retakes.keep(id, in: &pool) != nil else { return }
        if found {
            var store = finds ?? Edit.Finds()
            store.cuts = pool
            return keep(finds: store)
        }
        change("Keep This One") { $0.cuts = pool }
    }

    /// Selects all the tries of a group, here and on the timeline.
    func pick(_ group: Retakes.Group, add: Bool = false) {
        let ids = Set(group.cuts.map { ItemID.cut($0.id) })
        pause()
        choose(add ? picked.union(ids) : ids)
        pickedTries = group.ranges
    }

    /// Cuts one pause.
    func cutPause(_ pause: Timeline.Pause) {
        self.pause()
        change("Cut Pause") { $0.cut([pause], in: length) }
    }

    /// Takes these cuts out of the video again. A cut that was found is a find again, and one made by hand is gone.
    func putBack(_ ids: [UUID]) {
        learn(.declined, ids, step: ids.count == 1 ? "Undo Cut" : "Undo Cuts", cutOnly: true)
        pause()
        let kept = finds?.cuts ?? []
        change(ids.count == 1 ? "Undo Cut" : "Undo Cuts") { t in
            for i in t.cuts.indices.reversed() where ids.contains(t.cuts[i].id) && t.cuts[i].fill == nil && t.cuts[i].on {
                let c = t.cuts[i]
                // A cut that took the other try's place has no find of its own, but the find of that try is there.
                let swapped = c.hint?.keep.map { k in kept.contains { $0.why == c.why && $0.start < k.end && k.start < $0.end } } ?? false
                if c.hint != nil, !swapped, !kept.contains(where: { $0.why == c.why && abs($0.start - c.start) < 0.05 && abs($0.end - c.end) < 0.05 }) {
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
        if kind == .repeats || kind == .slips { findJoins(force: true) }
        finder.look(.again(kind), for: self, source ?? finderSource)
    }
}

extension Timeline {
    /// Remembers a no, once.
    mutating func decline(_ start: Double, _ end: Double, _ why: String) {
        var all = declined ?? []
        guard !all.contains(where: { $0.covers(start, end, why) }) else { return }
        all.append(.init(start: start, end: end, why: why))
        declined = all
    }
}

private extension Array {
    var nilIfEmpty: [Element]? { isEmpty ? nil : self }
}
