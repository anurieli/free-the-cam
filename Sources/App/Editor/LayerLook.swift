import Document
import SwiftUI

extension Layer.Kind {
    /// One of them, and its row.
    var title: String { switch self { case .transition: "Transition"; case .zoom: "Zoom"; case .caption: "Caption"; case .broll: "B-roll"; case .picture: "Picture"; case .graphic: "Graphic"; case .sound: "Sound" } }
    var row: String { self == .broll ? title : title + "s" }

    /// The same in the words, on the strip and on the picture.
    var rgb: (Double, Double, Double) {
        switch self {
        case .transition: (255, 150, 130)
        case .zoom: (140, 200, 255)
        case .caption: (255, 233, 170)
        case .broll: (123, 224, 160)
        case .picture: (203, 170, 255)
        case .graphic: (255, 158, 206)
        case .sound: (120, 226, 224)
        }
    }
    var color: Color { Color(.sRGB, red: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255) }
    var nsColor: NSColor { NSColor(srgbRed: rgb.0 / 255, green: rgb.1 / 255, blue: rgb.2 / 255, alpha: 1) }
    /// Words on the solid color.
    static let ink = NSColor(srgbRed: 0x10 / 255, green: 0x20 / 255, blue: 0x2e / 255, alpha: 1)
}

extension Layer {
    /// What its chip and its bar say.
    var chip: String {
        kind == .broll ? "\(label), \(Int(length.rounded()))s" : label
    }

    /// "0:46 to 0:49".
    var when: String { "\(Self.clock(start)) to \(Self.clock(end))" }
    static func clock(_ t: Double) -> String { let s = max(0, Int(t)); return String(format: "%d:%02d", s / 60, s % 60) }

    /// Covers the whole picture, so a click there isn't for it until it is selected.
    var isWhole: Bool { box.width >= 0.95 && box.height >= 0.95 }
}

extension Layer.Enter {
    var title: String { switch self { case .cut: "At once"; case .fade: "Fade"; case .pop: "Pop"; case .slide: "Slide" } }
}

struct LayerMenu: View {
    let edit: EditorModel
    let id: String

    var body: some View {
        if edit.timeline.layer(id)?.kind == .caption {
            if edit.captions.count > 1 { Button("Put All Captions Here") { edit.putAllCaptions(where: id) } }
            Menu("Place") { ForEach(CaptionPlace.allCases, id: \.self) { p in Button(p.name) { edit.placeCaption(id, at: p) } } }
            Divider()
        }
        Button("Duplicate") { edit.duplicateLayer(id) }
        Button("Delete") { edit.deleteLayer(id) }
    }
}
