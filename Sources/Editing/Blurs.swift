import Document
import Foundation

package extension Timeline {
    func blur(_ id: UUID) -> Blur? { hidden.first { $0.id == id } }

    mutating func changeBlur(_ id: UUID, _ body: (inout Blur) -> Void) {
        guard let i = hidden.firstIndex(where: { $0.id == id }) else { return }
        body(&blurs![i])
    }

    mutating func removeBlur(_ id: UUID) {
        blurs?.removeAll { $0.id == id }
        if hidden.isEmpty { blurs = nil }
    }

    /// Which row each blur is on, so none overlap on the timeline.
    var blurRows: [(blur: Blur, row: Int)] {
        var ends: [Double] = []
        return hidden.sorted { $0.start < $1.start }.map { b in
            let row = ends.firstIndex { $0 <= b.start } ?? ends.count
            if row == ends.count { ends.append(b.end) } else { ends[row] = b.end }
            return (b, row)
        }
    }
}
