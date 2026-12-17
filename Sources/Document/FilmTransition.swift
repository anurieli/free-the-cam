import Foundation

/// How the film is revealed. The app draws it over the whole finished frame, whatever its shape, and over everything else that is laid on it.
/// The raw value is in files, as a transition layer's `style` and a Transition note's `style`. New in 1.85.
package enum FilmTransition: String, CaseIterable, Sendable {
    case barDoor = "bar-door", fade, blur, push = "push-in"

    package var name: String {
        switch self {
        case .barDoor: "Bar door"
        case .fade: "Fade"
        case .blur: "Blur"
        case .push: "Push in"
        }
    }

    /// What words written on a note ask for, when no style was picked. nil: they don't say.
    package static func named(in text: String) -> FilmTransition? {
        let words = Set(text.lowercased().split { !$0.isLetter }.map(String.init))
        func has(_ any: String...) -> Bool { !words.isDisjoint(with: any) }
        if has("door", "doors", "bar", "bars", "split", "shutter", "curtain", "letterbox") { return .barDoor }
        if has("blur", "blurry", "blurred", "sharp", "focus") { return .blur }
        if has("push", "grow", "grows") { return .push }
        return has("fade", "fades", "fading") ? .fade : nil
    }

    /// A plain sentence, for a tooltip and for whoever edits next.
    package var meaning: String {
        switch self {
        case .barDoor: "It starts black. Two black panels split in the middle, one goes up and out, one down and out."
        case .fade: "It starts black, and the film fades in."
        case .blur: "It starts blurred, and the film gets sharp."
        case .push: "It starts small on black, and the film grows until it fills the frame."
        }
    }

    /// How long a note without an end makes it. A transition until the take ends is nobody's wish.
    package static let usual = 2.0
}

package extension Note {
    var isTransition: Bool { tag == .transition }

    /// The one it asks for: what was picked, or what its words say, or the first.
    var look: FilmTransition { transition ?? .named(in: text) ?? .barDoor }

    /// The layer a Transition note asks for: the note's own start and end, and its style. Nothing to guess. nil: it's another note, or it starts after the take.
    func transitionLayer(in length: Double) -> Layer? {
        guard isTransition else { return nil }
        let from = max(0, start), to = min(end ?? from + FilmTransition.usual, length)
        guard to - from >= Layer.shortest else { return nil }
        var l = Layer(.transition, start: from, end: to)
        l.transition = look
        l.note = id
        return l
    }
}
