import Document
import Foundation

extension SecondResult {
    /// The picture to add as camera 2 of the recording it was filmed with.
    package var picture: Timeline.Picture { .init(file: file.lastPathComponent, offset: offset, sound: false, length: duration) }

    /// Where its file goes, beside the take's: `<take>_cam2.mov`, never one that exists.
    package static func url(beside files: TakeFiles) -> URL {
        var n = 1, url = files.folder.appendingPathComponent(files.baseName + "_cam2.mov")
        while FileManager.default.fileExists(atPath: url.path) || TakeStore.url(for: url).map({ FileManager.default.fileExists(atPath: $0.path) }) == true {
            n += 1
            url = files.folder.appendingPathComponent(files.baseName + "_cam2_\(n).mov")
        }
        return url
    }

    /// Makes the file a part of the take, the way a camera's file that was brought in is: it has a take document of its own, and the list hides it.
    package func keep(partOf host: String, startedAt: Date, camera: String) throws {
        let base = file.deletingPathExtension().lastPathComponent, folder = file.deletingLastPathComponent()
        let files = TakeFiles(movie: file, wav: folder.appendingPathComponent(base + ".WAV"), folder: folder, baseName: base)
        let seconds = (duration * 1000).rounded() / 1000
        let take = Take(
            startedAt: startedAt, duration: seconds,
            video: .init(file: file.lastPathComponent, width: width, height: height, fps: 30, codec: "hevc", droppedFrames: 0),
            audio: .init(file: "", device: "", sampleRate: 48000),
            camera: camera, segments: [.init(start: 0, end: seconds, firstLine: nil, lastLine: nil)], mutes: [], marks: [], lineTimes: [])
        var edit = Edit(title: camera)
        edit.partOf = host
        try edit.save(for: file)
        _ = try TakeFileWriter(files).save(take)
        if Package.of(file) != nil { try TakeStore.register(file) }
    }

    /// On a take that has just been recorded.
    package func attach(to movie: URL, marks: [Mark], splits: [Double] = [], removed: [Mark] = []) throws {
        var edit = try Edit.load(for: movie)
        var t = edit.timeline ?? Timeline(marks: marks, splits: splits, removed: removed)
        t.angles = (t.angles ?? [:]).merging([movie.lastPathComponent: [picture]]) { $1 }
        edit.timeline = t
        try edit.save(for: movie)
    }
}
