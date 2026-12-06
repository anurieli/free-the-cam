import Foundation

/// The take record written next to each recording: schema recorder.take/1.
/// All times are seconds on the file timeline.
struct Take: Codable, Equatable {
    static let schemaName = "recorder.take/1"

    struct Video: Codable, Equatable {
        var file: String
        var width: Int, height: Int
        var fps: Double
        var codec: String
        var droppedFrames: Int
        enum CodingKeys: String, CodingKey {
            case file, width, height, fps, codec
            case droppedFrames = "dropped_frames"
        }
    }

    struct Audio: Codable, Equatable {
        var file: String
        var device: String
        var sampleRate: Int
        enum CodingKeys: String, CodingKey {
            case file, device
            case sampleRate = "sample_rate"
        }
    }

    struct Script: Codable, Equatable {
        /// null for a script that did not come from a file.
        var path: String?
        var title: String
        var lines: [String]

        enum CodingKeys: String, CodingKey { case path, title, lines }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(path, forKey: .path)
            try c.encode(title, forKey: .title)
            try c.encode(lines, forKey: .lines)
        }
    }

    struct Segment: Codable, Equatable {
        var start: Double, end: Double
        var firstLine: Int?, lastLine: Int?

        enum CodingKeys: String, CodingKey {
            case start, end
            case firstLine = "first_line"
            case lastLine = "last_line"
        }
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: CodingKeys.self)
            try c.encode(start, forKey: .start)
            try c.encode(end, forKey: .end)
            try c.encode(firstLine, forKey: .firstLine)
            try c.encode(lastLine, forKey: .lastLine)
        }
    }

    struct Span: Codable, Equatable { var start: Double, end: Double }

    struct LineTime: Codable, Equatable { var line: Int, at: Double }

    var id: String?
    var startedAt: Date
    var duration: Double
    var video: Video
    var audio: Audio
    var camera: String
    var script: Script?
    var segments: [Segment]
    var mutes: [Span]
    var marks: [Mark]
    var lineTimes: [LineTime]

    enum CodingKeys: String, CodingKey {
        case schema, id, video, audio, camera, script, segments, mutes, marks
        case startedAt = "started_at"
        case duration = "duration_s"
        case lineTimes = "line_times"
    }
}

extension Take {
    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(Take.schemaName, forKey: .schema)
        try c.encode(id, forKey: .id)  // explicit null
        try c.encode(Take.dateFormatter().string(from: startedAt), forKey: .startedAt)
        try c.encode(duration, forKey: .duration)
        try c.encode(video, forKey: .video)
        try c.encode(audio, forKey: .audio)
        try c.encode(camera, forKey: .camera)
        try c.encode(script, forKey: .script)  // explicit null
        try c.encode(segments, forKey: .segments)
        try c.encode(mutes, forKey: .mutes)
        try c.encode(marks, forKey: .marks)
        try c.encode(lineTimes, forKey: .lineTimes)
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        let schema = try c.decode(String.self, forKey: .schema)
        guard schema == Take.schemaName else {
            throw DecodingError.dataCorruptedError(forKey: .schema, in: c, debugDescription: "Unknown schema \(schema)")
        }
        guard let date = Take.dateFormatter().date(from: try c.decode(String.self, forKey: .startedAt)) else {
            throw DecodingError.dataCorruptedError(forKey: .startedAt, in: c, debugDescription: "Bad date")
        }
        self.init(
            id: try c.decodeIfPresent(String.self, forKey: .id),
            startedAt: date,
            duration: try c.decode(Double.self, forKey: .duration),
            video: try c.decode(Video.self, forKey: .video),
            audio: try c.decode(Audio.self, forKey: .audio),
            camera: try c.decode(String.self, forKey: .camera),
            script: try c.decodeIfPresent(Script.self, forKey: .script),
            segments: try c.decode([Segment].self, forKey: .segments),
            mutes: try c.decode([Span].self, forKey: .mutes),
            marks: try c.decode([Mark].self, forKey: .marks),
            lineTimes: try c.decode([LineTime].self, forKey: .lineTimes))
    }

    func jsonData() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(self)
    }

    var cutCount: Int { marks.filter(\.isCut).count }

    private static func dateFormatter() -> ISO8601DateFormatter {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime]
        f.timeZone = .current
        return f
    }
}

enum Mark: Codable, Equatable {
    enum Reason: String, Codable { case scrap, manual, retake }

    /// `lines` is [first, last] of the lines a retake replaces.
    case cut(start: Double, end: Double, reason: Reason, lines: [Int]?)
    case keeper(at: Double)

    var isCut: Bool { if case .cut = self { return true } else { return false } }

    private enum CodingKeys: String, CodingKey { case type, start, end, reason, lines, at }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        switch self {
        case let .cut(start, end, reason, lines):
            try c.encode("cut", forKey: .type)
            try c.encode(start, forKey: .start)
            try c.encode(end, forKey: .end)
            try c.encode(reason, forKey: .reason)
            try c.encodeIfPresent(lines, forKey: .lines)
        case let .keeper(at):
            try c.encode("keeper", forKey: .type)
            try c.encode(at, forKey: .at)
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        switch try c.decode(String.self, forKey: .type) {
        case "cut":
            self = .cut(
                start: try c.decode(Double.self, forKey: .start), end: try c.decode(Double.self, forKey: .end),
                reason: try c.decode(Reason.self, forKey: .reason), lines: try c.decodeIfPresent([Int].self, forKey: .lines))
        case "keeper":
            self = .keeper(at: try c.decode(Double.self, forKey: .at))
        case let other:
            throw DecodingError.dataCorruptedError(forKey: .type, in: c, debugDescription: "Unknown mark \(other)")
        }
    }
}
