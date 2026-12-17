import SwiftUI

/// How wide the parts of the editor are. Each is as wide as fits the window until its handle is dragged, then it keeps that width in every take.
enum EditorColumns {
    /// The words beside a wide video, the tall video beside the words, and the footage or layer panel.
    static let words = "editorWordsWidth", tall = "editorTallWidth", panel = "editorPanelWidth"
    static let least = 220.0
    /// What is left for the video, or for the words beside a panel.
    static let rest = 260.0

    static func key(_ kind: StageLayout.Kind) -> String { kind == .tall ? tall : words }

    /// What was dragged for this key. nil: never, or put back.
    static func picked(_ key: String) -> Double? {
        let w = UserDefaults.standard.double(forKey: key)
        return w > 0 ? w : nil
    }

    /// The panel's width with this much room for it and what's beside it. `usual` is its width until it's dragged.
    static func panel(_ picked: Double, usual: Double, room: Double, gap: Double) -> Double {
        picked > 0 ? max(least, min(picked, room - gap - rest)) : usual
    }
}

/// The handle between two parts, like the one above the timeline. Goes on the part whose width it changes, and sits in the gap beside it.
/// Drag it to resize, double-click it for the usual width.
struct ColumnGrip: ViewModifier {
    let edge: HorizontalEdge
    let gap: Double
    @AppStorage private var width: Double
    @State private var start: Double?

    init(_ key: String, edge: HorizontalEdge, gap: Double) {
        self.edge = edge
        self.gap = gap
        _width = AppStorage(wrappedValue: 0, key)
    }

    static func dragged(from start: Double, by x: Double, edge: HorizontalEdge) -> Double { max(EditorColumns.least, start + (edge == .trailing ? x : -x)) }

    func body(content: Content) -> some View {
        content.overlay {
            GeometryReader { geo in
                let wide = max(gap, 10)
                Capsule().fill(.white.opacity(start == nil ? 0.25 : 0.6)).frame(width: 4, height: 44)
                    .frame(width: wide, height: geo.size.height)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global)
                        .onChanged { g in
                            // From how wide it is now, which can be less than what was picked in a bigger window.
                            if start == nil { start = geo.size.width }
                            width = Self.dragged(from: start ?? geo.size.width, by: g.translation.width, edge: edge).rounded()
                        }
                        .onEnded { _ in start = nil })
                    .onTapGesture(count: 2) { width = 0 }
                    .pointer(.sideways)
                    .howTo("Resize the editor's parts", "Drag to make this side wider or narrower. Double-click for the usual size.")
                    .offset(x: edge == .trailing ? geo.size.width + (gap - wide) / 2 : -(gap + wide) / 2)
            }
        }
    }
}
