import AVFoundation
import Document
import Foundation

/// What is needed to finish a take that nothing finished, because the app or the Mac went away in the middle of it.
package struct LiveFacts: Codable, Equatable {
    /// Under the recordings folder, or a whole path.
    package var movie: String
    package var startedAt: Date
    package var camera: String, mic: String
    package var codec: String, fps: Double
    package var mirrored = false
    package var ownCard = false
    /// A name an AI program gave it.
    package var title: String?
    /// The take it was being recorded into.
    package var into: String?
    /// The second camera's file, and its time against the take's.
    package var second: String?, secondOffset: Double?, secondName: String?

    package init(movie: String, startedAt: Date, camera: String, mic: String, codec: String, fps: Double) {
        self.movie = movie
        self.startedAt = startedAt
        self.camera = camera
        self.mic = mic
        self.codec = codec
        self.fps = fps
    }
}

/// `.recording_<take>.json` in the recordings folder: there while a take is being recorded, gone once everything about it is saved.
/// One that is found at a start, and that nobody holds, is a take that was cut short.
/// The app recording it holds a lock on it, which macOS lets go of when the app is gone, however it went.
package final class LiveNote {
    private static let prefix = ".recording_"
    package let url: URL
    private let held: Int32
    package private(set) var facts: LiveFacts

    package init(_ facts: LiveFacts, movie: URL, in root: URL) throws {
        let url = root.appendingPathComponent(Self.prefix + movie.deletingPathExtension().lastPathComponent + ".json")
        // Locked from the moment it is there. A disk that has no locks gets one without.
        let how = O_RDWR | O_CREAT | O_CLOEXEC
        var file = open(url.path, how | O_EXLOCK | O_NONBLOCK, 0o644)
        if file < 0, errno == ENOTSUP { file = open(url.path, how, 0o644) }
        guard file >= 0 else { throw CocoaError(.fileWriteUnknown) }
        (self.url, held) = (url, file)
        self.facts = facts
        self.facts.movie = Self.path(movie, in: root)
        save()
    }

    private init?(found url: URL) {
        let file = open(url.path, O_RDWR | O_EXLOCK | O_NONBLOCK | O_CLOEXEC)
        guard file >= 0 else { return nil }  // a take that is being recorded now
        guard let data = try? Data(contentsOf: url), let facts = try? JSONDecoder().decode(LiveFacts.self, from: data) else {
            close(file)
            return nil
        }
        (self.url, held, self.facts) = (url, file, facts)
    }

    deinit { close(held) }

    /// In place, so the lock stays on the same file.
    private func save() {
        guard let data = try? JSONEncoder().encode(facts) else { return }
        _ = data.withUnsafeBytes { pwrite(held, $0.baseAddress, data.count, 0) }
        ftruncate(held, off_t(data.count))
    }

    package func change(_ body: (inout LiveFacts) -> Void) {
        let old = facts
        body(&facts)
        if facts != old { save() }
    }

    /// Everything about the take is saved.
    package func done() { try? FileManager.default.removeItem(at: url) }

    package static func path(_ file: URL, in root: URL) -> String {
        let folder = root.standardizedFileURL.path + "/", path = file.standardizedFileURL.path
        return path.hasPrefix(folder) ? String(path.dropFirst(folder.count)) : path
    }

    static func url(_ path: String, in root: URL) -> URL { path.hasPrefix("/") ? URL(fileURLWithPath: path) : root.appendingPathComponent(path) }

    static func left(in root: URL) -> [LiveNote] {
        let all = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return all.filter { $0.lastPathComponent.hasPrefix(prefix) && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }.compactMap(LiveNote.init(found:))
    }
}

package enum Disk {
    /// Puts what was written to these files so far onto the disk, so it is there if the power goes. Not the main thread.
    package static func flush(_ files: [URL]) {
        for url in files {
            let file = open(url.path, O_RDONLY | O_CLOEXEC)
            guard file >= 0 else { continue }
            fsync(file)
            close(file)
        }
    }
}

/// A take that was cut short, closed at the last picture that is on the disk.
package struct CutShort {
    package let note: LiveNote
    package let movie: URL
    package let take: Take
    /// Where the take's file for other programs is.
    package let json: URL?
    package let second: SecondResult?
    package var name: String { movie.deletingPathExtension().lastPathComponent }

    /// Closes every one left in this folder. Its note stays until the caller is done with it, so nothing is lost if this is cut short too.
    package static func find(in root: URL) async -> [CutShort] {
        var out: [CutShort] = []
        for note in LiveNote.left(in: root) {
            let facts = note.facts, movie = LiveNote.url(facts.movie, in: root)
            // Nothing playable came, it was thrown away, or it did get into the take it was for.
            guard let found = await measure(movie), (try? Edit.load(for: movie))?.partOf == nil else { note.done(); continue }
            let name = movie.deletingPathExtension().lastPathComponent, folder = movie.deletingLastPathComponent()
            let files = TakeFiles(movie: movie, wav: folder.appendingPathComponent(name + ".WAV"), folder: folder, baseName: name)
            let saved = Take.load(for: movie) ?? Take(
                startedAt: facts.startedAt, duration: 0,
                video: .init(file: files.movie.lastPathComponent, width: found.width, height: found.height, fps: facts.fps, codec: facts.codec, droppedFrames: 0),
                audio: .init(file: files.wav.lastPathComponent, device: facts.mic, sampleRate: 48000),
                camera: facts.camera, segments: [], mutes: [], marks: [], lineTimes: [])
            let take = saved.ending(at: found.seconds)
            // Not saved: the note stays, and the next start tries again.
            guard let json = try? TakeFileWriter(files, goingOn: true).save(take) else { continue }
            var second: SecondResult?
            if let path = facts.second, let offset = facts.secondOffset {
                let file = LiveNote.url(path, in: root)
                if let s = await measure(file) { second = .init(file: file, offset: offset, duration: s.seconds, width: s.width, height: s.height, problem: nil) }
            }
            out.append(CutShort(note: note, movie: movie, take: take, json: json, second: second))
        }
        return out
    }

    /// How much of a movie plays. nil: none of it.
    package static func measure(_ movie: URL) async -> (seconds: Double, width: Int, height: Int)? {
        guard FileManager.default.fileExists(atPath: movie.path),
              let track = try? await AVURLAsset(url: movie).loadTracks(withMediaType: .video).first,
              let (range, size) = try? await track.load(.timeRange, .naturalSize), range.end.seconds.isFinite, range.end.seconds > 0 else { return nil }
        return (range.end.seconds, Int(size.width), Int(size.height))
    }
}

extension Take {
    /// The take as it would be if it had been stopped at `end`. What was last saved can be some seconds older than the video, or a moment newer.
    /// Marks stay as they were saved: a cut is never made longer than what the person saw.
    func ending(at end: Double) -> Take {
        let end = (end * 1000).rounded() / 1000, was = duration
        var t = self
        t.duration = end
        t.segments = segments.compactMap { $0.start < end ? .init(start: $0.start, end: min($0.end, end), firstLine: $0.firstLine, lastLine: $0.lastLine) : nil }
        if end > was {
            if let i = t.segments.indices.last, t.segments[i].end >= was - 0.01 { t.segments[i].end = end } else { t.segments.append(.init(start: t.segments.last?.end ?? 0, end: end)) }
        }
        t.mutes = mutes.compactMap { $0.start < end ? .init(start: $0.start, end: min($0.end, end)) : nil }
        func inside(_ m: Mark) -> Mark? {
            switch m {
            case let .cut(start, stop, reason, lines): return start < end ? .cut(start: start, end: min(stop, end), reason: reason, lines: lines) : nil
            case let .keeper(at): return .keeper(at: min(at, end))
            }
        }
        t.marks = marks.compactMap(inside)
        t.removed = removed.compactMap(inside)
        t.splits = splits.filter { $0 < end }
        t.lineTimes = lineTimes.filter { $0.at <= end }
        return t
    }
}
