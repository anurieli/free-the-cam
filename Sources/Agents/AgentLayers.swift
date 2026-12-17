import Document
import Editing
import Foundation

/// What a job wants laid over a take. Its layers from before go, and nobody else's are touched.
package extension AgentNote {
    struct LayerChange: Codable, Equatable {
        package var job: String
        package var layers: [Layer]

        package init(job: String, layers: [Layer]) { self.job = job; self.layers = layers }

        package static let most = 500

        /// Returns how many there are now. Checked again here, since anything can write in the folder notes are left in.
        func put(in t: inout Timeline, length: Double) -> Int {
            guard Self.isJob(job) else { return 0 }
            let others = (t.layers ?? []).filter { $0.by != job }
            var taken = Set(others.map(\.id)), new: [Layer] = []
            for var l in layers.prefix(Self.most) where l.isUsable && l.start >= 0 && l.start < length {
                l.end = min(l.end, length)
                guard l.length > 0 else { continue }
                l.by = job
                if let file = l.asset?.file { l.asset = .init(job: job, file: file) }
                if !taken.insert(l.id).inserted { l.id = UUID().uuidString; taken.insert(l.id) }
                new.append(l)
            }
            guard !new.isEmpty || others.count != (t.layers ?? []).count else { return 0 }
            t.removeLayers(by: job)
            t.addLayers(new)
            return max(new.count, 1)
        }

        /// A plain folder name, and not the person.
        package static func isJob(_ id: String) -> Bool {
            !id.isEmpty && id.count <= 120 && id != Layer.you && !id.hasPrefix(".") && id.unicodeScalars.allSatisfy { CharacterSet.alphanumerics.contains($0) || "-_.".unicodeScalars.contains($0) }
        }
    }
}

/// Reads what an AI program gave for `set_layers`. Throws a sentence it can act on.
enum LayerReader {
    struct Wrong: Error { let text: String }

    static let about = """
    Each layer: kind (transition, zoom, caption, broll, picture, graphic, sound), start and end in seconds in the recording (not in the cut video), and an optional id, to keep it the same layer next time, and name. \
    box {x, y, width, height}, each 0 to 1 from the picture's top left, for everything but transition, zoom and sound; the whole picture if left out. \
    asset {file}: a file in this job's assets folder, such as graphics/list.mov. Never a path, a link or .. . A caption, graphic or picture can be a video with a see-through background (ProRes 4444 or HEVC with alpha) or a picture. \
    transition: style (\(FilmTransition.allCases.map { "\($0.rawValue): \($0.meaning)" }.joined(separator: " "))). OpenCam draws it itself over the whole finished frame, whatever its shape, for exactly as long as the layer is. Never make one as a graphic. \
    zoom: amount (1 to 4) around x and y (0 to 1). caption: text and style, and asset {file, text, style} saying what its clip was made with; without a clip the app writes the words itself. \
    broll: clip, the id that search_footage gives, with its title as name, or an asset that was made for this job; from, seconds into the clip. sound: volume 0 to 1. enter: cut, fade, pop or slide. \
    note: the id of the person's note it was made for, as given to you or by get_notes. That note then leaves the picture, since the layer takes its place. Say it on every layer made for a note, and only when the note is fully done.
    """

    static func layers(_ given: Any?, job: String, length: Double, near movie: URL) throws -> [Layer] {
        guard let all = given as? [Any], all.count <= AgentNote.LayerChange.most else { throw Wrong(text: "Give layers, a list of at most \(AgentNote.LayerChange.most). An empty list takes this job's layers away.") }
        var ids = Set<String>()
        return try all.enumerated().map { n, one in
            func wrong(_ why: String) -> Wrong { Wrong(text: "Layer \(n + 1): \(why) Nothing was changed.") }
            guard let raw = one as? [String: Any], JSONSerialization.isValidJSONObject(raw), let data = try? JSONSerialization.data(withJSONObject: raw), var l = try? JSONDecoder().decode(Layer.self, from: data) else { throw wrong("it isn't an object.") }
            guard let kind = l.kind else { throw wrong("kind is \(Layer.Kind.allCases.map(\.rawValue).joined(separator: ", ")).") }
            guard l.isUsable, l.start >= 0, l.start < length, l.end <= length + 0.5 else { throw wrong("give start and a later end, in seconds in the recording, which is \(String(format: "%.2f", length)) seconds long.") }
            l.end = min(l.end, length)
            guard ids.insert(l.id).inserted else { throw wrong("another layer has the id \(l.id).") }
            if let box = raw["box"] {
                guard let b = box as? [String: Any], let w = (b["width"] as? NSNumber)?.doubleValue, let h = (b["height"] as? NSNumber)?.doubleValue, b["x"] is NSNumber, b["y"] is NSNumber, w > 0, h > 0 else { throw wrong("box needs x, y, width and height, from 0 to 1.") }
                let p = l.box
                guard p.x > -1, p.y > -1, p.x < 1, p.y < 1, w <= 2, h <= 2 else { throw wrong("box is in shares of the picture, from 0 to 1, not in pixels.") }
            }
            for (key, low, high) in [("amount", 1.0, 4.0), ("x", 0, 1), ("y", 0, 1), ("volume", 0, 1), ("from", 0, Double.infinity)] {
                guard let v = raw[key] else { continue }
                guard let x = (v as? NSNumber)?.doubleValue, x >= low, x <= high else { throw wrong("\(key) is a number\(high.isFinite ? " from \(Int(low)) to \(Int(high))" : ", 0 or more").") }
            }
            if let e = raw["enter"], (e as? String).flatMap(Layer.Enter.init) == nil { throw wrong("enter is \(Layer.Enter.allCases.map(\.rawValue).joined(separator: ", ")).") }
            if raw["asset"] != nil {
                guard let file = l.asset?.file else { throw wrong("asset needs file, the name of a file in this job's assets folder.") }
                l.asset = .init(job: job, file: file)
                guard let folder = Layer.assets(job: job, near: movie), Layer.file(file, in: folder) != nil else {
                    throw wrong("there is no \(file) in this job's assets folder, \(Layer.assets(job: job, near: movie)?.path ?? "jobs/\(job)/assets"). It must be a real file inside it: no full path, no .. and no links.")
                }
            }
            switch kind {
            case .zoom: break
            case .transition: if let s = raw["style"], (s as? String).flatMap(FilmTransition.init) == nil { throw wrong("style is \(FilmTransition.allCases.map(\.rawValue).joined(separator: ", ")).") }
            case .caption: guard l.words?.isEmpty == false else { throw wrong("a caption needs text, also when it has a clip.") }
            case .broll: guard (l.clip?.isEmpty == false) != (l.asset != nil) else { throw wrong("B-roll needs clip, the library's id, or asset. One of them.") }
            default: guard l.asset != nil else { throw wrong("a \(kind.rawValue) needs asset.") }
            }
            if raw["note"] != nil, l.note == nil { throw wrong("note is the id of the note it was made for, from get_notes.") }
            if let clip = l.clip, clip.contains("/") { throw wrong("clip is the library's id, not a path.") }
            l.by = job
            return l
        }
    }

    static func list(_ t: Timeline, length: Double) throws -> [String: Any] {
        let all = try JSONSerialization.jsonObject(with: JSONEncoder().encode(t.layers ?? []))
        return ["schema": LayersFile.schemaName, "seconds": (length * 1000).rounded() / 1000, "layers": all]
    }
}
