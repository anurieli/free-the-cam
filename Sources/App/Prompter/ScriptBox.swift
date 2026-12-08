import SwiftUI

/// Where the script is over the picture, in parts of the picture's area, from the top left.
struct PrompterBox: Codable, Equatable {
    var x = 0.1, y = 0.02, width = 0.8, height = 0.36

    static let least = CGSize(width: 220, height: 130)
    private static let snap = 8.0

    init() {}

    init(_ rect: CGRect, in area: CGSize) {
        guard area.width > 0, area.height > 0 else { return }
        (x, y) = (rect.minX / area.width, rect.minY / area.height)
        (width, height) = (rect.width / area.width, rect.height / area.height)
    }

    /// All of it inside, and never too small to grab, in an area of any size.
    func rect(in area: CGSize) -> CGRect {
        func fit(_ at: Double, _ length: Double, _ least: Double, _ all: Double) -> (Double, Double) {
            let length = min(max(length * all, least), all)
            return (min(max(at * all, 0), all - length), length)
        }
        let (x, width) = fit(x, width, Self.least.width, area.width), (y, height) = fit(y, height, Self.least.height, area.height)
        return CGRect(x: x, y: y, width: width, height: height)
    }

    /// Stays inside, and sticks to the sides and the middle.
    static func moved(_ rect: CGRect, by d: CGSize, in area: CGSize) -> CGRect {
        func place(_ at: Double, _ length: Double, _ all: Double) -> Double {
            let at = min(max(at, 0), all - length)
            return [0, (all - length) / 2, all - length].first { abs($0 - at) <= snap } ?? at
        }
        return CGRect(x: place(rect.minX + d.width, rect.width, area.width), y: place(rect.minY + d.height, rect.height, area.height),
                      width: rect.width, height: rect.height)
    }

    /// `px` and `py` say which edges move: 0 the left or top, 1 the right or bottom, 0.5 neither. The others stay put.
    static func resized(_ rect: CGRect, _ px: Double, _ py: Double, by d: CGSize, in area: CGSize) -> CGRect {
        func edges(_ low: Double, _ high: Double, _ part: Double, _ d: Double, _ least: Double, _ all: Double) -> (Double, Double) {
            let least = min(least, all)
            switch part {
            case 0: let at = low + d; return (min(at <= snap ? 0 : at, high - least), high)
            case 1: let at = high + d; return (low, max(at >= all - snap ? all : at, low + least))
            default: return (low, high)
            }
        }
        let (x0, x1) = edges(rect.minX, rect.maxX, px, d.width, least.width, area.width)
        let (y0, y1) = edges(rect.minY, rect.maxY, py, d.height, least.height, area.height)
        return CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0)
    }
}

/// On its own, so that dragging only draws the box again.
@MainActor
final class PrompterPlace: ObservableObject {
    private static let key = "prompter.box"
    private let defaults: UserDefaults
    @Published var box: PrompterBox

    init(defaults: UserDefaults) {
        self.defaults = defaults
        box = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(PrompterBox.self, from: $0) } ?? PrompterBox()
    }

    func save() { defaults.set(try? JSONEncoder().encode(box), forKey: Self.key) }

    func reset() {
        box = PrompterBox()
        save()
    }
}

/// The script over the picture, in a box that can be moved and resized. It is never in the recording.
struct ScriptBox: View {
    let model: AppModel
    @ObservedObject var prompter: PrompterModel
    @ObservedObject var place: PrompterPlace
    let area: CGSize
    @State private var hover = false
    /// Where the mouse went down, and the box then.
    @State private var start: (at: CGPoint, rect: CGRect)?

    init(model: AppModel, prompter: PrompterModel, area: CGSize) {
        self.model = model
        self.prompter = prompter
        place = prompter.place
        self.area = area
    }

    var body: some View {
        let rect = place.box.rect(in: area)
        VStack(spacing: 0) {
            VStack(spacing: 0) {
                Capsule().fill(.white.opacity(hover ? 0.8 : 0.4)).frame(width: 44, height: 4)
                    .frame(maxWidth: .infinity).frame(height: 18)
                    .contentShape(Rectangle())
                    .simultaneousGesture(TapGesture(count: 2).onEnded { place.reset() })
                    .howTo("Move the script box")
                    .pointer(.move)
                PrompterHeader(model: model)
                    .background(Color.black.opacity(0.001).onTapGesture(count: 2) { place.reset() })
            }
            .simultaneousGesture(move)
            PrompterView(model: prompter, overlay: true)
                .frame(maxHeight: .infinity)
                .contentShape(Rectangle())
                // While typing, dragging selects words.
                .simultaneousGesture(move, including: prompter.draft == nil ? .all : .subviews)
        }
        .frame(width: rect.width, height: rect.height, alignment: .top)
        .background(Color.black.opacity(0.6))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .overlay { RoundedRectangle(cornerRadius: 10).strokeBorder(.white.opacity(hover ? 0.7 : 0.3), lineWidth: hover ? 2 : 1).allowsHitTesting(false) }
        .overlay { handles(rect.size) }
        .onHover { hover = $0 }
        .position(x: rect.midX, y: rect.midY)
        .frame(width: area.width, height: area.height)
        .coordinateSpace(name: "script box")
    }

    private var move: some Gesture {
        drag(3) { PrompterBox.moved($0, by: $1, in: area) }
    }

    private func drag(_ distance: Double, _ change: @escaping (CGRect, CGSize) -> CGRect) -> some Gesture {
        // Not the box's own space: it moves with the mouse.
        DragGesture(minimumDistance: distance, coordinateSpace: .named("script box"))
            .onChanged { g in
                if start?.at != g.startLocation { start = (g.startLocation, place.box.rect(in: area)) }
                guard let start else { return }
                let box = PrompterBox(change(start.rect, g.translation), in: area)
                if box != place.box { place.box = box }
            }
            .onEnded { _ in
                start = nil
                place.save()
            }
    }

    private func handles(_ size: CGSize) -> some View {
        ZStack {
            handle(0.5, 0, size); handle(0.5, 1, size); handle(0, 0.5, size); handle(1, 0.5, size)
            handle(0, 0, size); handle(1, 0, size); handle(0, 1, size); handle(1, 1, size)
        }
    }

    private func handle(_ px: Double, _ py: Double, _ size: CGSize) -> some View {
        let edge = 7.0, corner = 18.0
        let w = px == 0.5 ? size.width - 2 * corner : py == 0.5 ? edge : corner
        let h = py == 0.5 ? size.height - 2 * corner : px == 0.5 ? edge : corner
        return Color.white.opacity(0.001)
            .overlay {
                if px != 0.5, py != 0.5 { Circle().fill(.white).frame(width: 9, height: 9).opacity(hover ? 1 : 0.6) }
            }
            .frame(width: max(w, 0), height: max(h, 0))
            .contentShape(Rectangle())
            .help(HelpCatalog.tip("Move the script box"))
            .pointer(.resize(px, py))
            .gesture(drag(1) { PrompterBox.resized($0, px, py, by: $1, in: area) })
            .position(x: w / 2 + px * (size.width - w), y: h / 2 + py * (size.height - h))
    }
}
