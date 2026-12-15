import Document
import Foundation

package extension Timeline {
    func layer(_ id: String) -> Layer? { layers?.first { $0.id == id } }

    /// One of the kinds this version knows, by start.
    func layers(_ kind: Layer.Kind) -> [Layer] { (layers ?? []).filter { $0.kind == kind && $0.isUsable }.sorted { ($0.start, $0.end) < ($1.start, $1.end) } }

    // MARK: Changing

    mutating func addLayer(_ layer: Layer) { layers = (layers ?? []) + [layer] }

    mutating func changeLayer(_ id: String, _ body: (inout Layer) -> Void) {
        guard let i = layers?.firstIndex(where: { $0.id == id }) else { return }
        body(&layers![i])
        layers![i].id = id
    }

    /// Starts at `t`, as long as it was.
    mutating func moveLayer(_ id: String, to t: Double, in length: Double) {
        changeLayer(id) {
            let n = min($0.length, length)
            $0.start = min(max(0, t), max(0, length - n))
            $0.end = $0.start + n
        }
    }

    /// Moves one end. B-roll keeps showing the same moment at the same time, so a later start also starts later in its clip.
    mutating func trimLayer(_ id: String, start: Bool, to t: Double, in length: Double) {
        changeLayer(id) {
            if start {
                var new = min(max(0, t), $0.end - Layer.shortest)
                if $0.kind == .broll {
                    new = max(new, $0.start - $0.from)  // its clip has nothing before its first frame
                    $0.from += new - $0.start
                }
                $0.start = new
            } else {
                $0.end = max(min(length, t), $0.start + Layer.shortest)
            }
        }
    }

    /// Shows another part of the clip, for the same time. `clip`: how long the clip is, when that is known.
    mutating func slideLayer(_ id: String, from: Double, clip: Double? = nil) {
        changeLayer(id) { l in l.from = max(0, min(from, clip.map { max(0, $0 - l.length) } ?? from)) }
    }

    /// A copy right after it, or over it at the end. It is the person's: undoing the job leaves it.
    mutating func duplicateLayer(_ id: String, in length: Double) -> String? {
        guard var copy = layer(id) else { return nil }
        let asset = copy.asset
        copy.id = UUID().uuidString
        copy.by = Layer.you
        // Its file is still the job's.
        if let asset { copy.asset = asset }
        let n = copy.length
        copy.start = max(0, min(copy.end, length - n))
        copy.end = copy.start + n
        addLayer(copy)
        return copy.id
    }

    mutating func removeLayers(_ ids: Set<String>) { layers?.removeAll { ids.contains($0.id) } }

    /// Everything one job added that is still there.
    mutating func removeLayers(by job: String) { layers?.removeAll { $0.by == job } }

    /// Who added layers, the person first, then jobs in the order their first layer comes.
    var layerOwners: [(by: String, layers: [Layer])] {
        let all = (layers ?? []).sorted { $0.start < $1.start }
        var order: [String] = []
        for l in all where !order.contains(l.by) { order.append(l.by) }
        return order.sorted { a, _ in a == Layer.you }.map { by in (by, all.filter { $0.by == by }) }
    }
}
