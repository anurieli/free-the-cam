import CoreGraphics
import CoreImage
import Document
import Foundation

/// A room ready to draw behind one take: its pictures with the take's light match already in them. Made once per take and match, never per frame.
package struct RoomLook {
    package let id: UUID
    /// The room with the take's match applied, at the canvas size: extent (0, 0, 3840, 2160), or (0, 0, 2160, 3840) for a vertical expansion.
    package let image: CIImage
    /// The canvas size: the picture a take with this room is drawn at.
    package let size: CGSize
    /// A vertical expansion: the take's camera is cut in from its sides (`RoomCanvas.tallCrop`, by `keep`) before it goes in the camera box.
    package let tall: Bool
    /// How much of the camera a vertical expansion keeps.
    package let keep: RoomSize
    /// The room with the whole camera box filled, matched the same way, for a frame with no camera picture. nil: the same as `image`.
    package let empty: CIImage?
    /// The desk layer, matched the same way, at the same size. nil: the room has none.
    package let desk: CIImage?
    /// The camera box, as fractions of the frame from the top left (`Room.frame`).
    package let place: CGRect
    /// Where the camera's picture shows, at the canvas size: white shows it, black the room. nil: the camera fades at its own left, right and top edges.
    package let matte: CIImage?

    package init(id: UUID, room: CGImage, empty: CGImage? = nil, desk: CGImage?, place: CGRect, match: Data?, matte: CGImage? = nil, keep: RoomSize = .medium) {
        let size = RoomCanvas.size(of: CGSize(width: room.width, height: room.height))
        self.id = id
        self.place = place
        self.size = size
        self.tall = size == RoomCanvas.tallSize
        self.keep = keep
        self.matte = matte.map { Self.matched($0, nil, size) }
        image = Self.matched(room, match, size)
        self.empty = empty.map { Self.matched($0, match, size) }
        self.desk = desk.map { Self.matched($0, match, size) }
    }

    /// The shape of `camera`'s picture in this room's camera box: cut in for a vertical expansion.
    package func shape(of camera: CGSize) -> CGSize { RoomCanvas.shape(of: camera, tall: tall, size: keep) }

    /// Reads the room's files. `room.png` holds the frame it was made from in its camera box. Where this take's camera covers the box (`SceneCompositor.roomTarget`), that frame stays,
    /// so the camera's faded edges blend into matching pixels. The strips it leaves, with a camera of another shape, are filled from the room around them, so a person from another session never shows.
    /// `empty` has the whole box filled, for a frame with no camera picture; with no `take` there is no shape to keep, so the whole box is filled.
    /// With `take` (its camera-1 frame, as recorded), the room's light is then matched to it from the edges of both pictures. nil: the room's picture can't be read.
    package static func make(_ saved: Rooms.Saved, take: CGImage?) -> RoomLook? {
        guard let made = Rooms.image(saved.image) else { return nil }
        let f = saved.room.frame, w = CGFloat(made.width), h = CGFloat(made.height)
        let place = CGRect(x: f.x, y: f.y, width: f.width, height: f.height), box = CGRect(x: f.x * w, y: f.y * h, width: f.width * w, height: f.height * h)
        let empty = RoomCanvas.emptied(room: made, place: box)
        // The matte was made for the frame the room was made around: it holds only for a take whose camera fills the same box.
        var matte: CGImage?
        let room = take.map { take in
            let size = CGSize(width: w, height: h)
            let shape = RoomCanvas.shape(of: CGSize(width: take.width, height: take.height), tall: saved.room.isTall, size: saved.room.size)
            let target = SceneCompositor.roomTarget(camera: shape, place: place, size: size)
            let keep = RoomCanvas.flipped(target, height: h)
            if keep.insetBy(dx: -1.5, dy: -1.5).contains(box) { matte = saved.matte.flatMap(Rooms.image) }
            return RoomCanvas.emptied(room: made, place: box, keep: keep)
        } ?? empty
        // A vertical expansion's reference is the camera cut in; the take is cut in the same way, so their rings are of the same part of the picture.
        let match = take.flatMap { take in Rooms.image(saved.reference).map { RoomCanvas.matchCube(reference: $0, take: saved.room.isTall ? RoomCanvas.tallFrame(take, size: saved.room.size) : take) } }
        return RoomLook(id: saved.id, room: room, empty: room === empty ? nil : empty, desk: saved.desk.flatMap(Rooms.image), place: place, match: match, matte: matte, keep: saved.room.size)
    }

    /// At the canvas size, with `match` drawn in once, so playing never applies it again.
    private static func matched(_ picture: CGImage, _ match: Data?, _ size: CGSize) -> CIImage {
        let full = CGRect(origin: .zero, size: size)
        var image = CIImage(cgImage: picture)
        if image.extent.size != full.size {
            image = image.clampedToExtent().transformed(by: CGAffineTransform(scaleX: full.width / image.extent.width, y: full.height / image.extent.height)).cropped(to: full)
        }
        guard let match else { return image }
        return RoomCanvas.render(GradeTools.apply(cube: match, to: image), full).map { CIImage(cgImage: $0) } ?? image
    }
}
