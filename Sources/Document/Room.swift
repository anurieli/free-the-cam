import Foundation

/// How tall the camera is in its room, as a fraction of the room's height.
package enum RoomSize: String, Codable, CaseIterable, Identifiable {
    case small, medium, large

    package var id: String { rawValue }

    package var height: Double {
        switch self {
        case .small: 0.5
        case .medium: 0.6
        case .large: 0.7
        }
    }

    package var label: String {
        switch self {
        case .small: "Small"
        case .medium: "Medium"
        case .large: "Large"
        }
    }

    /// For a vertical expansion, the shape of the camera's picture that is kept (width over height): the camera is cut in from its sides to it, and the part kept spans the picture's whole width.
    /// nil: the whole camera. Small keeps all of it, so you are the smallest; Large keeps a square, so you are the biggest.
    package var tallShape: Double? {
        switch self {
        case .small: nil
        case .medium: 4.0 / 3.0
        case .large: 1
        }
    }
}

/// A room made for the take's camera to sit in: `Rooms/<id>/room.json`. Dates are ISO 8601 in the file.
package struct Room: Codable, Equatable, Identifiable {
    package static let schema = "freethecam.room/1"

    /// A place in the room, as fractions of the room from the top left.
    package struct Box: Codable, Equatable {
        package var x, y, width, height: Double

        package init(x: Double, y: Double, width: Double, height: Double) {
            self.x = x
            self.y = y
            self.width = width
            self.height = height
        }
    }

    package struct Pixels: Codable, Equatable {
        package var width, height: Int

        package init(width: Int, height: Int) {
            self.width = width
            self.height = height
        }
    }

    package var schema: String
    package var id: UUID
    package var name: String
    package var made: Date
    /// Where the camera goes.
    package var frame: Box
    /// Where the desk layer starts, as a fraction of the height. nil: there is no desk layer.
    package var desk: Double?
    /// The camera size the room was made from.
    package var camera: Pixels
    package var size: RoomSize
    /// His description of the room.
    package var words: String
    package var model: String
    /// The setting (a saved room shown as a tile) this one was made again from, for a take framed differently. nil: a setting of its own. Always the original, never another remake.
    package var from: UUID?
    /// true: a vertical expansion, 2160 x 3840, made around a camera picture cut in from its sides (`size.tallShape`) that spans the picture's width. nil: a horizontal one, 3840 x 2160. New in 1.57.
    package var tall: Bool?

    /// A vertical expansion.
    package var isTall: Bool { tall == true }

    package init(schema: String = Room.schema, id: UUID = UUID(), name: String, made: Date = Date(), frame: Box, desk: Double? = nil, camera: Pixels, size: RoomSize, words: String, model: String, from: UUID? = nil, tall: Bool = false) {
        self.schema = schema
        self.id = id
        self.name = name
        self.made = made
        self.frame = frame
        self.desk = desk
        self.camera = camera
        self.size = size
        self.words = words
        self.model = model
        self.from = from
        self.tall = tall ? true : nil
    }
}

extension Timeline {
    /// The room a take sits in. `name` is shown if the room's folder is gone. `at` is the camera 1 time, in recording seconds, of the frame the room's light is matched to.
    package struct RoomRef: Codable, Equatable {
        package var id: UUID
        package var name: String
        package var at: Double

        package init(id: UUID, name: String, at: Double) {
            self.id = id
            self.name = name
            self.at = at
        }
    }
}
