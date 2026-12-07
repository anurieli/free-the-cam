import CoreGraphics
import Foundation

/// The shape of the finished video. The recording itself is never cropped.
package enum FrameShape: String, Codable, CaseIterable, Identifiable {
    case native, wide, tall
    package var id: String { rawValue }

    package var label: String {
        switch self {
        case .native: return "Frame: camera"
        case .wide: return "Frame: horizontal"
        case .tall: return "Frame: vertical"
        }
    }

    package func size(camera: CGSize) -> CGSize {
        guard self != .native, camera.width > 0, camera.height > 0 else { return camera }
        let shape = self == .wide ? 16.0 / 9 : 9.0 / 16
        var w = Double(camera.width), h = w / shape
        if h > Double(camera.height) { h = Double(camera.height); w = h * shape }
        let grow = max(1, 1080 / min(w, h))
        return CGSize(width: (w * grow / 2).rounded() * 2, height: (h * grow / 2).rounded() * 2)
    }
}

/// How the camera and the screen share the picture.
package struct SceneLayout: Codable, Equatable {
    package enum Mode: String, Codable, CaseIterable {
        /// Just the camera.
        case camera
        /// The screen floats over the camera.
        case overlay
        /// The screen fills the picture and the camera floats over it.
        case background
    }

    /// The floating one: its center and width, as fractions of the frame, from the top left.
    package struct Box: Codable, Equatable {
        package var x: Double, y: Double, width: Double

        package init(x: Double, y: Double, width: Double) {
            self.x = x
            self.y = y
            self.width = width
        }
    }

    package var mode = Mode.camera
    package var box = Box(x: 0.5, y: 0.5, width: 0.4)
    /// The part of the screen's video that has something in it, as fractions from the top left. nil: all of it.
    package var crop: CGRect?
    /// Behind the camera, the screen covers the whole picture and its edges are cut off.
    package var fill: Bool?

    package init(mode: Mode = .camera, box: Box = Box(x: 0.5, y: 0.5, width: 0.4), crop: CGRect? = nil, fill: Bool? = nil) {
        self.mode = mode
        self.box = box
        self.crop = crop
        self.fill = fill
    }

    /// Where the crop is, in a picture this size.
    package func visible(_ size: CGSize) -> CGRect {
        let all = CGRect(origin: .zero, size: size)
        guard let crop, crop.width > 0, crop.height > 0 else { return all }
        let r = CGRect(x: crop.minX * size.width, y: crop.minY * size.height, width: crop.width * size.width, height: crop.height * size.height)
        let kept = r.intersection(all)
        return kept.isNull || kept.width < 1 || kept.height < 1 ? all : kept
    }

    package static func box(for mode: Mode, _ shape: FrameShape) -> Box {
        switch (mode, shape) {
        case (.background, .tall): return Box(x: 0.5, y: 0.75, width: 0.9)
        case (.background, _): return Box(x: 0.85, y: 0.82, width: 0.25)
        case (_, .tall): return Box(x: 0.5, y: 0.22, width: 0.88)
        default: return Box(x: 0.73, y: 0.3, width: 0.46)
        }
    }

    package struct Placement: Equatable {
        /// The top left is 0, 0. Can be bigger than the frame, which cuts off the rest.
        package var camera: CGRect
        /// The part that shows, when there is a crop.
        package var screen: CGRect?
        package var radius: CGFloat = 0

        /// What floats.
        package func front(_ mode: Mode) -> CGRect? {
            guard let screen else { return nil }
            return mode == .overlay ? screen : mode == .background ? camera : nil
        }
    }

    package func place(in frame: CGSize, camera: CGSize, screen: CGSize?) -> Placement {
        func scaled(_ s: CGSize, _ k: CGFloat) -> CGRect {
            let w = s.width * k, h = s.height * k
            return CGRect(x: (frame.width - w) / 2, y: (frame.height - h) / 2, width: w, height: h)
        }
        func floating(_ s: CGSize) -> CGRect {
            var w = frame.width * CGFloat(min(max(self.box.width, 0.1), 1)), h = w * s.height / s.width
            let k = min(1, frame.height * 0.9 / h)
            w *= k
            h *= k
            let x = min(max(frame.width * CGFloat(self.box.x) - w / 2, 0), frame.width - w)
            let y = min(max(frame.height * CGFloat(self.box.y) - h / 2, 0), frame.height - h)
            return CGRect(x: x, y: y, width: w, height: h)
        }
        guard camera.width > 0, camera.height > 0 else { return Placement(camera: CGRect(origin: .zero, size: frame)) }
        let full = scaled(camera, max(frame.width / camera.width, frame.height / camera.height))
        guard let whole = screen, mode != .camera, whole.width > 0, whole.height > 0 else { return Placement(camera: full) }
        let screen = visible(whole).size
        if mode == .overlay {
            let box = floating(screen)
            return Placement(camera: full, screen: box, radius: min(box.width, box.height) * 0.06)
        }
        let fits = min(frame.width / screen.width, frame.height / screen.height), covers = max(frame.width / screen.width, frame.height / screen.height)
        var back = scaled(screen, fill == true ? covers : fits)
        if fill != true, frame.height > frame.width { back.origin.y = min(back.origin.y, frame.height * 0.06) }  // room for the camera below
        let box = floating(camera)
        return Placement(camera: box, screen: back, radius: min(box.width, box.height) * 0.06)
    }
}

/// In the take's document, or `<take>.scene.json`: the frame, and every layout change. The screen is in `<take>.screen.mov`.
package struct SceneFile: Codable, Equatable {
    package struct Change: Codable, Equatable {
        package var at: Double, scene: SceneLayout

        package init(at: Double, scene: SceneLayout) {
            self.at = at
            self.scene = scene
        }
    }

    package var schema = "recorder.scene/1"
    package var frame = FrameShape.native
    package var changes: [Change] = []

    package static func url(for movie: URL) -> URL { movie.deletingPathExtension().appendingPathExtension("scene.json") }
    package static func screenURL(for movie: URL) -> URL { movie.deletingPathExtension().appendingPathExtension("screen.mov") }

    package static func load(for movie: URL) -> SceneFile? {
        if Package.of(movie) != nil { return (try? TakeStore.read(movie))?.scene }
        return (try? Data(contentsOf: url(for: movie))).flatMap { try? JSONDecoder().decode(SceneFile.self, from: $0) }
    }

    package func save(for movie: URL) throws {
        if Package.of(movie) != nil { return try TakeStore.update(movie) { $0.scene = self } }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(self).write(to: Self.url(for: movie), options: .atomic)
    }

    package func scene(at t: Double) -> SceneLayout { changes.last { $0.at <= t }?.scene ?? changes.first?.scene ?? SceneLayout() }

    /// At most 30 a second, so dragging does not fill the file.
    package mutating func add(_ scene: SceneLayout, at t: Double) {
        if let last = changes.last {
            if last.scene == scene { return }
            if t - last.at < 1.0 / 30, changes.count > 1 || t <= 0 { changes[changes.count - 1].scene = scene; return }
        }
        changes.append(.init(at: t, scene: scene))
    }

    /// Nothing worth keeping.
    package var isPlain: Bool { frame == .native && changes.allSatisfy { $0.scene.mode == .camera } }

    package init(schema: String = "recorder.scene/1", frame: FrameShape = FrameShape.native, changes: [Change] = []) {
        self.schema = schema
        self.frame = frame
        self.changes = changes
    }
}
