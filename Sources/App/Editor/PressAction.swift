import AppKit

/// What a press on the timeline does when it is dragged.
enum PressAction: Equatable {
    case scrub, move, trim

    /// Where on the timeline the press began.
    enum Spot: Equatable { case part, partEdge, elsewhere }

    /// A part moves only with Command or Shift held as the drag starts. Its edges trim without a key.
    /// Everything else moves the playhead.
    static func at(_ spot: Spot, _ modifiers: NSEvent.ModifierFlags) -> PressAction {
        switch spot {
        case .partEdge: return .trim
        case .part: return modifiers.isDisjoint(with: [.command, .shift]) ? .scrub : .move
        case .elsewhere: return .scrub
        }
    }
}
