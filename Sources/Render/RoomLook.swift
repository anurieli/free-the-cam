import CoreGraphics
import CoreImage
import Document
import Foundation

/// A room ready to draw behind one take: its pictures with the take's light match already in them. Made once per take and match, never per frame.
package struct RoomLook {
    package let id: UUID
    /// The room with the take's match applied, at the canvas size: extent (0, 0, 3840, 2160).
    package let image: CIImage
    /// The desk layer, matched the same way, at the same size. nil: the room has none.
    package let desk: CIImage?
    /// The camera box, as fractions of the frame from the top left (`Room.frame`).
    package let place: CGRect

    package init(id: UUID, room: CGImage, desk: CGImage?, place: CGRect, match: Data?) {
        self.id = id
        self.place = place
        image = Self.matched(room, match)
        self.desk = desk.map { Self.matched($0, match) }
    }

    /// Reads the room's files. With `take` (its camera-1 frame, as recorded), the room's light is matched to it from the edges of both pictures.
    package static func make(_ saved: Rooms.Saved, take: CGImage?) -> RoomLook? {
        guard let room = Rooms.image(saved.image) else { return nil }
        let match = take.flatMap { take in Rooms.image(saved.reference).map { RoomCanvas.matchCube(reference: $0, take: take) } }
        let f = saved.room.frame
        return RoomLook(id: saved.id, room: room, desk: saved.desk.flatMap(Rooms.image), place: CGRect(x: f.x, y: f.y, width: f.width, height: f.height), match: match)
    }

    /// At the canvas size, with `match` drawn in once, so playing never applies it again.
    private static func matched(_ picture: CGImage, _ match: Data?) -> CIImage {
        let full = CGRect(origin: .zero, size: RoomCanvas.size)
        var image = CIImage(cgImage: picture)
        if image.extent.size != full.size {
            image = image.clampedToExtent().transformed(by: CGAffineTransform(scaleX: full.width / image.extent.width, y: full.height / image.extent.height)).cropped(to: full)
        }
        guard let match else { return image }
        return RoomCanvas.render(GradeTools.apply(cube: match, to: image), full).map { CIImage(cgImage: $0) } ?? image
    }
}
