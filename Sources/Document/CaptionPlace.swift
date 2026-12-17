import Foundation

/// Where captions go on the picture. Only picked, never saved: what is saved is each caption's own box.
package enum CaptionPlace: String, CaseIterable, Sendable {
    case smart, bottom, middle, top, left, right

    package var name: String {
        switch self {
        case .smart: "Smart"
        case .bottom: "Bottom"
        case .middle: "Middle"
        case .top: "Top"
        case .left: "Left of me"
        case .right: "Right of me"
        }
    }

    package var meaning: String {
        switch self {
        case .smart: "Finds your face in the video. The words go just under your chin, or beside you where there is more room."
        case .bottom: "In the lower part of the picture, every one in the same place."
        case .middle: "In the middle of the picture."
        case .top: "In the upper part of the picture."
        case .left: "On the left side of the picture, at the height of your head."
        case .right: "On the right side of the picture, at the height of your head."
        }
    }

    /// It depends on where the person is, so the video has to be looked at first.
    package var needsFace: Bool { [.smart, .left, .right].contains(self) }

    /// Beside the person.
    package static let beside = 0.4

    /// The same place for every caption, whoever is in the picture.
    package func box(_ show: CaptionShow, _ size: CaptionSize, aspect: Double) -> Layer.Box {
        switch self {
        case .smart, .bottom: return show.box(size, aspect: aspect)
        case .middle: return show.box(size, aspect: aspect, y: 0.5)
        case .top:
            guard show == .word else { return show.box(size, aspect: aspect, y: 0.36) }
            // Lower than other boxes, so the word is close to the top and not on a forehead.
            var b = show.box(size, aspect: aspect)
            b.height = min(b.height, max(0.22, 2 * show.letter(size) * min(aspect, 1)))
            b.y = 0.03
            return b
        case .left, .right: return show.box(size, aspect: aspect, x: self == .left ? 0.24 : 0.76, y: 0.5, width: Self.beside)
        }
    }

    /// What is on the picture while one caption shows.
    package struct Scene: Equatable, Sendable {
        /// Every face, one list for each moment that was looked at. From the eyebrows to the chin.
        package var faces: [[Layer.Box]]
        /// Pictures, clips and graphics that lie on a part of it.
        package var taken: [Layer.Box]
        package init(faces: [[Layer.Box]] = [], taken: [Layer.Box] = []) { (self.faces, self.taken) = (faces, taken) }

        /// The person's whole head across those moments: hair and a little air, down to the lowest chin. nil: nobody is seen.
        package var head: Layer.Box? {
            let people = faces.compactMap { $0.max { $0.width * $0.height < $1.width * $1.height } }
            guard let large = people.map(\.height).max() else { return nil }
            // A face far smaller than the largest is someone on a poster, or a mistake.
            return Self.around(people.filter { $0.height >= large * 0.4 }.map(Self.head))
        }

        /// The others who are in it.
        package var others: [Layer.Box] {
            faces.flatMap { all -> [Layer.Box] in
                guard let main = all.max(by: { $0.width * $0.height < $1.width * $1.height }) else { return [] }
                return all.filter { $0 != main && $0.height >= main.height * 0.4 }.map(Self.head)
            }
        }

        static func head(_ f: Layer.Box) -> Layer.Box {
            let x = max(0, f.x - f.width * 0.15), y = max(0, f.y - f.height * 0.35)
            return .init(x: x, y: y, width: min(1, f.x + f.width * 1.15) - x, height: min(1, f.y + f.height * 1.05) - y)
        }

        private static func around(_ all: [Layer.Box]) -> Layer.Box? {
            guard let x = all.map(\.x).min(), let y = all.map(\.y).min(), let r = all.map({ $0.x + $0.width }).max(), let b = all.map({ $0.y + $0.height }).max() else { return nil }
            return .init(x: x, y: y, width: r - x, height: b - y)
        }
    }

    /// The place for one caption. `before`: where the last one in the same look went, so captions that could stay there do.
    package func box(_ show: CaptionShow, _ size: CaptionSize, aspect: Double, in scene: Scene, before: Layer.Box? = nil) -> Layer.Box {
        let plain = box(show, size, aspect: aspect)
        guard needsFace, let head = scene.head else { return plain }
        let new = self == .smart ? Self.smart(show, size, aspect, head, scene) : Self.side(show, size, aspect, head, left: self == .left, least: 0.24) ?? plain
        guard let before, abs(before.midX - new.midX) < 0.06, abs(before.midY - new.midY) < 0.06, !before.meets(head), self != .smart || (scene.others + scene.taken).allSatisfy({ !before.meets($0) }) else { return new }
        return before
    }

    private static let air = 0.015, edge = 0.03

    /// Under the chin. If there is no room: beside the head, over it, and then wherever the face isn't.
    private static func smart(_ show: CaptionShow, _ size: CaptionSize, _ aspect: Double, _ head: Layer.Box, _ scene: Scene) -> Layer.Box {
        let full = show.box(size, aspect: aspect), letter = show.letter(size) * min(aspect, 1)
        // Less than this and the words would be much smaller than was picked.
        let least = show == .word ? letter * 2.2 : full.height * 0.6
        // On the person's own middle, unless they are nearly in the middle of the picture.
        let x = abs(head.midX - 0.5) < 0.1 ? 0.5 : min(max(head.midX, 0.2), 0.8), wide = min(0.9, 2 * min(x, 1 - x) - 0.04)
        func strip(_ top: Double, _ bottom: Double, least: Double, down: Bool) -> Layer.Box? {
            let h = min(full.height, bottom - top)
            return h >= least ? .init(x: x - wide / 2, y: down ? top : bottom - h, width: wide, height: h) : nil
        }
        let chin = head.y + head.height + air, roomLeft = head.x, roomRight = 1 - head.x - head.width
        // In a tall picture a narrow box makes the words too small to read.
        let narrow = aspect < 1 ? 0.34 : 0.2
        let sides = (roomLeft > roomRight ? [true, false] : [false, true]).compactMap { side(show, size, aspect, head, left: $0, least: narrow, strict: true) }
        let good = [strip(chin, 1 - edge, least: least, down: true)].compactMap { $0 } + sides + [strip(edge, head.y - air, least: least, down: false)].compactMap { $0 }
        let taken = scene.others + scene.taken
        if let free = good.first(where: { b in taken.allSatisfy { !b.meets($0) } }) { return free }
        // Something else is everywhere it could go. The face still stays free.
        if let first = good.first { return first }
        let small = [strip(chin, 1 - edge, least: letter, down: true), strip(edge, head.y - air, least: letter, down: false)].compactMap { $0 } + (roomLeft > roomRight ? [true, false] : [false, true]).compactMap { side(show, size, aspect, head, left: $0, least: 0.1, strict: true) }
        return small.max { $0.width * $0.height < $1.width * $1.height } ?? full
    }

    /// Beside the head, at its height. `strict`: nil if it would need more room than there is.
    private static func side(_ show: CaptionShow, _ size: CaptionSize, _ aspect: Double, _ head: Layer.Box, left: Bool, least: Double, strict: Bool = false) -> Layer.Box? {
        let room = (left ? head.x : 1 - head.x - head.width) - air - 0.02
        guard !strict || room >= least else { return nil }
        let w = min(beside, max(room, least)), middle = left ? 0.02 + max(room, w) / 2 : 0.98 - max(room, w) / 2
        // Not far out at the edge when there is much room: next to the person.
        let near = left ? max(middle, head.x - air - w / 2 - 0.04) : min(middle, head.x + head.width + air + w / 2 + 0.04)
        return show.box(size, aspect: aspect, x: room >= w ? near : left ? 0.02 + w / 2 : 0.98 - w / 2, y: head.midY, width: w)
    }
}

package extension Layer.Box {
    var midX: Double { x + width / 2 }
    var midY: Double { y + height / 2 }
    /// More than touching.
    func meets(_ b: Self) -> Bool { x + width > b.x + 0.001 && b.x + b.width > x + 0.001 && y + height > b.y + 0.001 && b.y + b.height > y + 0.001 }

    /// Around another middle, whole inside the picture.
    func centered(_ cx: Double, _ cy: Double) -> Self {
        .init(x: width >= 1 ? cx - width / 2 : min(max(cx - width / 2, 0), 1 - width), y: height >= 1 ? cy - height / 2 : min(max(cy - height / 2, 0), 1 - height), width: width, height: height)
    }
}

package extension Timeline {
    /// Where each of these captions goes. `scenes`: what is on the picture while each shows. One that isn't there never shows, or nothing was looked at.
    static func boxes(_ place: CaptionPlace, for captions: [Layer], aspect: Double, scenes: [String: CaptionPlace.Scene] = [:]) -> [String: Layer.Box] {
        var last: [String: Layer.Box] = [:], out: [String: Layer.Box] = [:]
        for l in captions.sorted(by: { ($0.start, $0.end, $0.id) < ($1.start, $1.end, $1.id) }) {
            let show = l.showsWords ?? .word, look = "\(show) \(l.textSize)", scene = scenes[l.id] ?? .init()
            out[l.id] = place.box(show, l.textSize, aspect: aspect, in: scene, before: last[look])
            // Over a clip that hides the person, it goes to the bottom. The next one is compared with where they were before.
            if !place.needsFace || scene.head != nil { last[look] = out[l.id] }
        }
        return out
    }

    /// What lies on the picture while a caption shows, and what hides the person.
    func over(_ l: Layer) -> (taken: [Layer], hiding: [Layer]) {
        let others = (layers ?? []).filter { $0.isUsable && [.broll, .picture, .graphic].contains($0.kind) && $0.start < l.end && $0.end > l.start }
        let whole = others.filter { $0.box.width >= 0.95 && $0.box.height >= 0.95 }
        // A graphic over the whole picture is mostly see-through: its box says nothing about where it is.
        return (others.filter { o in !whole.contains { $0.id == o.id } }, whole.filter { $0.kind != .graphic })
    }

    /// Every caption where `id` is, in its own size and look. Ones that show and are as large as it get the very same box.
    mutating func putCaptions(where id: String) {
        guard let model = layer(captioned: id) else { return }
        for i in (layers ?? []).indices where layers![i].kind == .caption && layers![i].id != id {
            layers![i].box = layers![i].around(model)
        }
    }

    private func layer(captioned id: String) -> Layer? { layers?.first { $0.id == id && $0.kind == .caption } }

    mutating func place(_ boxes: [String: Layer.Box]) {
        for i in (layers ?? []).indices where layers![i].kind == .caption { if let b = boxes[layers![i].id] { layers![i].box = b } }
    }
}

private extension Layer {
    func around(_ o: Layer) -> Box {
        if let show = showsWords, show == o.showsWords, textSize == o.textSize { return o.box }
        return box.centered(o.box.midX, o.box.midY)
    }
}
