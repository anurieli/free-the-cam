import CoreGraphics
import Foundation

/// What a card shows. Saved as words: `me`, `camera2`, `screen:0`, `guest:<id>`.
package enum CardSource: Hashable, Codable {
    /// The first camera.
    case me
    case camera2
    /// A shared screen, from 0. Which of its files plays is in the layout's `source`.
    case screen(Int)
    /// Someone else in the take, by the id in the take's list of guests.
    case guest(String)

    package var isScreen: Bool { if case .screen = self { true } else { false } }

    package var word: String {
        switch self {
        case .me: "me"
        case .camera2: "camera2"
        case let .screen(n): "screen:\(n)"
        case let .guest(id): "guest:\(id)"
        }
    }

    package init?(word: String) {
        let parts = word.split(separator: ":", maxSplits: 1).map(String.init)
        switch (parts.first, parts.count) {
        case ("me", 1): self = .me
        case ("camera2", 1): self = .camera2
        case ("screen", 2): guard let n = Int(parts[1]), n >= 0 else { return nil }; self = .screen(n)
        case ("guest", 2): self = .guest(parts[1])
        default: return nil
        }
    }

    package init(from decoder: Decoder) throws {
        let c = try decoder.singleValueContainer(), word = try c.decode(String.self)
        guard let one = CardSource(word: word) else { throw DecodingError.dataCorruptedError(in: c, debugDescription: "Unknown card \(word)") }
        self = one
    }

    package func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        try c.encode(word)
    }
}

/// One source in an arrangement.
package struct Card: Codable, Equatable {
    package var source: CardSource
    /// It's in the take, and doesn't show here.
    package var hidden: Bool?
    /// Where the face is in its own picture, as fractions from the top left. What is cut off a picture never goes through it. nil: not known, so it's cut from the middle.
    package var face: CGRect?

    package init(_ source: CardSource, hidden: Bool = false, face: CGRect? = nil) {
        self.source = source
        self.hidden = hidden ? true : nil
        self.face = face
    }
}

/// How the cards share the picture.
package enum Arrangement: String, Codable, CaseIterable, Hashable {
    /// One card fills the picture.
    case solo
    /// Beside each other, the same size.
    case side
    /// On top of each other, the same size.
    case stack
    /// The first card is big, the others are small in the corner.
    case speaker
    /// The screen in the middle, the people in a row above it.
    case stage

    package var label: String {
        switch self {
        case .solo: "Full screen"
        case .side: "Side by side"
        case .stack: "Stacked"
        case .speaker: "Speaker"
        case .stage: "Screen stage"
        }
    }
}

extension SceneLayout {
    /// Where one card is. Counted from the top left of the frame.
    package struct Place: Equatable {
        package var source: CardSource
        /// What shows.
        package var box: CGRect
        /// Where the card's whole picture is (a screen's: the part with something in it). Bigger than the box where it's cut off.
        package var picture: CGRect
        package var radius: CGFloat

        package init(source: CardSource, box: CGRect, picture: CGRect, radius: CGFloat) {
            self.source = source
            self.box = box
            self.picture = picture
            self.radius = radius
        }
    }

    /// Behind cards that don't fill the picture: red, green and blue.
    package static let backdrop = (0.09, 0.09, 0.1)

    /// Only the first camera, filling the picture.
    package var isJustMe: Bool { arrangement == nil && mode == .camera }
    /// A room goes around the first camera. With a screen behind it, or with cards, there is none.
    package var takesRoom: Bool { arrangement == nil && mode != .background }

    /// What makes two layouts the same kind: moving or cropping one doesn't change it.
    package struct Look: Hashable {
        package var arrangement: Arrangement?
        package var mode: Mode
        package var cards: [CardSource]
    }
    package var look: Look { .init(arrangement: arrangement, mode: arrangement == nil ? mode : .camera, cards: arrangement == nil ? [] : shownCards) }

    /// The cards that aren't hidden, in order.
    package var shownCards: [CardSource] {
        guard arrangement == nil else { return (cards ?? []).filter { $0.hidden != true }.map(\.source) }
        return mode == .camera ? [.me] : [.me, .screen(0)]
    }

    package func shows(_ source: CardSource) -> Bool { shownCards.contains(source) }

    /// In plain words, for the editor's Layout row.
    package var label: String {
        if let arrangement { return arrangement == .solo ? "Only \(Self.name(shownCards.first ?? .me).lowercased())" : arrangement.label }
        switch mode {
        case .camera: return "Just me"
        case .overlay: return "Screen over me"
        case .background: return "Me over screen"
        }
    }

    package static func name(_ source: CardSource) -> String {
        switch source {
        case .me: "Me"
        case .camera2: "Camera 2"
        case .screen: "Screen"
        case .guest: "Guest"
        }
    }

    // MARK: Changing it

    /// One of the three ways from before cards. What the cards knew is let go.
    package func inMode(_ mode: Mode, _ shape: FrameShape) -> SceneLayout {
        var new = self
        new.arrangement = nil
        new.cards = nil
        new.mode = mode
        new.box = Self.box(for: mode, shape)
        if mode != .background { new.fill = nil }
        return new
    }

    /// `arrangement` with what is in the take (`has`, which always has `me`). `main`: the card it is about, so the one that fills the picture, is big, or is beside you.
    package func arranged(_ arrangement: Arrangement, has: [CardSource], main: CardSource? = nil, _ shape: FrameShape) -> SceneLayout {
        let order = Self.ordered(has)
        guard order.count > 1 else { return inMode(.camera, shape) }
        let main = main.flatMap { order.contains($0) ? $0 : nil }
        var on: [CardSource]
        switch arrangement {
        case .solo: on = [main ?? .me]
        case .side, .stack: on = [.me, main.flatMap { $0 == .me ? nil : $0 } ?? Self.partner(order)]
        case .speaker: on = [main ?? .me]; on += order.filter { $0 != on[0] }
        case .stage: on = order
        }
        if on == [.me] { return inMode(.camera, shape) }
        return with(arrangement, on, off: order.filter { !on.contains($0) }, shape)
    }

    /// Without one of its cards. The last one always stays.
    package func hiding(_ source: CardSource, has: [CardSource], _ shape: FrameShape) -> SceneLayout {
        let on = shownCards.filter { has.contains($0) }, left = on.filter { $0 != source }
        guard left.count < on.count else { return self }
        if left.isEmpty { return source == .me ? self : inMode(.camera, shape) }
        if left == [.me] { return inMode(.camera, shape) }
        return with(left.count == 1 ? .solo : arrangement ?? .side, left, off: Self.ordered(has).filter { !left.contains($0) }, shape)
    }

    /// With a card that was hidden, or wasn't there.
    package func showing(_ source: CardSource, has: [CardSource], _ shape: FrameShape) -> SceneLayout {
        let on = shownCards.filter { has.contains($0) }
        guard has.contains(source), !on.contains(source) else { return self }
        let all = on + [source], next = arrangement == nil || arrangement == .solo ? (shape == .tall ? .stack : .side) : arrangement!
        return with(next, next == .speaker ? all : Self.ordered(all), off: Self.ordered(has).filter { !all.contains($0) }, shape)
    }

    /// Where the face is in a card's picture.
    package func knowing(_ face: CGRect?, in source: CardSource) -> SceneLayout {
        guard let i = cards?.firstIndex(where: { $0.source == source }) else { return self }
        var new = self
        new.cards![i].face = face
        return new
    }

    private func with(_ arrangement: Arrangement, _ on: [CardSource], off: [CardSource], _ shape: FrameShape) -> SceneLayout {
        var new = self
        new.arrangement = arrangement
        let faces = Dictionary((cards ?? []).compactMap { c in c.face.map { (c.source, $0) } }) { $1 }
        new.cards = on.map { Card($0, face: faces[$0]) } + off.map { Card($0, hidden: true, face: faces[$0]) }
        // What a version from before cards shows.
        new.mode = on.contains(where: \.isScreen) ? .background : .camera
        new.box = Self.box(for: new.mode, shape)
        return new
    }

    /// Me, guests, camera 2, then screens.
    package static func ordered(_ sources: [CardSource]) -> [CardSource] {
        func rank(_ s: CardSource) -> Int { switch s { case .me: 0; case .guest: 1; case .camera2: 2; case .screen: 3 } }
        return sources.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element), $1.offset) }.map(\.element)
    }

    /// Who goes beside you: a guest, else the screen, else camera 2.
    private static func partner(_ has: [CardSource]) -> CardSource {
        has.first { if case .guest = $0 { true } else { false } } ?? has.first(where: \.isScreen) ?? has.first { $0 != .me } ?? .me
    }

    // MARK: Where they go

    /// Where each card is, back to front. `size`: how big a source's picture is, nil when there is none there, which counts as hidden.
    /// People fill their place and are cut to it, keeping the face. A screen keeps all of itself, unless Fill is on.
    /// `mirrored`: the pictures drawn the other way around.
    package func places(in frame: CGSize, mirrored: Set<CardSource> = [], size: (CardSource) -> CGSize?) -> [Place] {
        func real(_ s: CardSource) -> CGSize? {
            guard let whole = size(s), whole.width > 0, whole.height > 0 else { return nil }
            return s.isScreen ? visible(whole).size : whole
        }
        var there = shownCards.compactMap { s in real(s).map { (source: s, size: $0) } }
        // Never an empty picture while the camera is there.
        if there.isEmpty { there = real(.me).map { [(.me, $0)] } ?? [] }
        guard !there.isEmpty, frame.width > 0, frame.height > 0 else { return [] }
        let W = frame.width, H = frame.height, least = min(W, H), gap = least * 0.025, tall = H > W

        /// One card in its place.
        func put(_ card: (source: CardSource, size: CGSize), _ cell: CGRect, radius: CGFloat = 0, padded: Bool = true) -> Place {
            if card.source.isScreen, fill != true {
                let inside = padded ? cell.insetBy(dx: gap, dy: gap) : cell
                let k = min(inside.width / card.size.width, inside.height / card.size.height)
                let r = CGRect(x: inside.midX - card.size.width * k / 2, y: inside.midY - card.size.height * k / 2, width: card.size.width * k, height: card.size.height * k)
                return Place(source: card.source, box: r, picture: r, radius: padded ? least * 0.015 : radius)
            }
            return Place(source: card.source, box: cell, picture: covering(card.source, card.size, cell, mirrored: mirrored.contains(card.source)), radius: radius)
        }

        func row(_ across: Bool) -> [Place] {
            let n = CGFloat(there.count)
            return there.enumerated().map { i, card in
                let i = CGFloat(i)
                return put(card, across ? CGRect(x: W / n * i, y: 0, width: W / n, height: H) : CGRect(x: 0, y: H / n * i, width: W, height: H / n))
            }
        }

        let whole = CGRect(origin: .zero, size: frame)
        if there.count == 1 || arrangement == .solo || arrangement == nil { return [put(there[0], whole, padded: false)] }
        switch arrangement! {
        case .solo: return []
        case .side: return row(true)
        case .stack: return row(false)
        case .speaker:
            let small = there.dropFirst()
            var boxes = small.map { card -> CGSize in
                let w = W * (tall ? 0.34 : 0.24), h = w * card.size.height / card.size.width, k = min(1, H * 0.3 / h)
                return CGSize(width: w * k, height: h * k)
            }
            let room = H - gap * CGFloat(boxes.count + 1), k = min(1, room / boxes.reduce(0) { $0 + $1.height })
            boxes = boxes.map { CGSize(width: $0.width * k, height: $0.height * k) }
            var bottom = H - gap, out = [put(there[0], whole, padded: false)]
            for (card, b) in zip(small, boxes) {
                out.append(put(card, CGRect(x: W - gap - b.width, y: bottom - b.height, width: b.width, height: b.height), radius: min(b.width, b.height) * 0.06, padded: false))
                bottom -= b.height + gap
            }
            return out
        case .stage:
            let people = there.filter { !$0.source.isScreen }
            guard let screen = there.first(where: \.source.isScreen), !people.isEmpty else { return row(!tall) }
            var h = H * (tall ? 0.2 : 0.26)
            let wide = people.reduce(0) { $0 + h * $1.size.width / $1.size.height }, space = W - gap * CGFloat(people.count + 1)
            h *= min(1, space / wide)
            let room = CGSize(width: W - gap * 2, height: H - h - gap * 3)
            let k = min(room.width / screen.size.width, room.height / screen.size.height)
            let s = fill == true ? room : CGSize(width: screen.size.width * k, height: screen.size.height * k)
            let top = (H - h - gap - s.height) / 2, widths = people.map { h * $0.size.width / $0.size.height }
            var x = (W - widths.reduce(0, +) - gap * CGFloat(people.count - 1)) / 2
            var out = [put(screen, CGRect(x: (W - s.width) / 2, y: top + h + gap, width: s.width, height: s.height), radius: least * 0.015, padded: false)]
            for (card, w) in zip(people, widths) {
                out.append(put(card, CGRect(x: x, y: top, width: w, height: h), radius: min(w, h) * 0.06))
                x += w + gap
            }
            return out
        }
    }

    /// `size` grown until it covers `box`, from the middle, moved only as far as the face needs. The first camera's zoom counts too.
    private func covering(_ source: CardSource, _ size: CGSize, _ box: CGRect, mirrored: Bool) -> CGRect {
        var k = max(box.width / size.width, box.height / size.height)
        let zoomed = source == .me && isZoomed
        if zoomed { k *= CGFloat(min(zoom ?? 1, Self.mostZoom)) }
        let w = size.width * k, h = size.height * k, spareX = max(0, w - box.width), spareY = max(0, h - box.height)
        let px = zoomed ? CGFloat(min(max(panX ?? 0, -1), 1)) : 0, py = zoomed ? CGFloat(min(max(panY ?? 0, -1), 1)) : 0
        var x = -spareX * (1 + px) / 2, y = -spareY * (1 + py) / 2
        if !zoomed, var face = cards?.first(where: { $0.source == source })?.face {
            if mirrored { face.origin.x = 1 - face.maxX }
            func shift(_ at: CGFloat, _ from: CGFloat, _ to: CGFloat, _ length: CGFloat, _ spare: CGFloat) -> CGFloat {
                // Wider than the place: its middle.
                let new = to - from > length ? length / 2 - (from + to) / 2 : at + from < 0 ? -from : at + to > length ? length - to : at
                return min(0, max(-spare, new))
            }
            x = shift(x, face.minX * w, face.maxX * w, box.width, spareX)
            y = shift(y, face.minY * h, face.maxY * h, box.height, spareY)
        }
        return CGRect(x: box.minX + x, y: box.minY + y, width: w, height: h)
    }
}
