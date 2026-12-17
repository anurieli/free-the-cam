import Document

/// One way to lay the cards out, for a menu.
package struct LayoutChoice: Identifiable, Equatable {
    package var title: String
    /// It's how it is now.
    package var on: Bool
    package var scene: SceneLayout
    package var id: String { title }
}

package enum LayoutChoices {
    /// In menu groups. `has`: what is in the take there. `about`: the card that was right-clicked, so "Full Screen" and "Speaker" are about that one. nil: each card is offered by name.
    package static func all(_ now: SceneLayout, has: [CardSource], about: CardSource? = nil, _ shape: FrameShape) -> [[LayoutChoice]] {
        let has = SceneLayout.ordered(has)
        guard has.count > 1 else { return [] }
        let screen = has.contains(where: \.isScreen)
        func one(_ title: String, _ scene: SceneLayout) -> LayoutChoice { .init(title: title, on: scene.look == now.look, scene: scene) }
        func make(_ a: Arrangement, _ main: CardSource? = nil) -> SceneLayout { now.arranged(a, has: has, main: main, shape) }

        var first = [one("Just Me", now.inMode(.camera, shape))]
        if screen { first += [one("Screen Over Me", now.inMode(.overlay, shape)), one("Me Over Screen", now.inMode(.background, shape))] }

        var second: [LayoutChoice]
        if let about {
            let beside = about == .me ? nil : about
            second = [one("Full Screen", make(.solo, about)), one("Side by Side", make(.side, beside)), one("Stacked", make(.stack, beside)), one("Speaker", make(.speaker, about))]
            if about == .me { second.removeFirst() }
        } else {
            second = [one("Side by Side", make(.side)), one("Stacked", make(.stack))]
            second += has.map { one("Speaker, \(SceneLayout.name($0)) Big", make(.speaker, $0)) }
            second += has.filter { $0 != .me }.map { one("Only \(SceneLayout.name($0))", make(.solo, $0)) }
        }
        if screen { second.append(one("Screen Stage", make(.stage))) }
        // The same two cards can be arranged by hand into what is offered already.
        let shown = now.shownCards.filter { has.contains($0) }
        var third: [LayoutChoice] = []
        for s in has where about == nil || about == s || !shown.contains(s) {
            if shown.contains(s) {
                if shown.count > 1 { third.append(.init(title: "Hide \(SceneLayout.name(s))", on: false, scene: now.hiding(s, has: has, shape))) }
            } else {
                third.append(.init(title: "Show \(SceneLayout.name(s))", on: false, scene: now.showing(s, has: has, shape)))
            }
        }
        return [first, second, third].filter { !$0.isEmpty }
    }

    /// Fill changes something: a screen shows that isn't floating.
    package static func canFill(_ now: SceneLayout) -> Bool { now.arrangement == nil ? now.mode == .background : now.shownCards.contains(where: \.isScreen) }
}
