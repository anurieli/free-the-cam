import Document
import Foundation
import Render

/// A camera that changed shape while it was filmed: the file kept its size, so the frames after it are stretched. Only a list of times is saved.
extension EditorModel {
    /// There is a camera's picture to fix.
    var canFixShape: Bool { media?.hasPicture == true }

    /// The recording's file at a moment of the take, and that moment in the file's own time.
    private func filePlace(atRecorded t: Double) -> (media: EditMedia, file: String, time: Double)? {
        guard let media else { return nil }
        let place = media.files(in: .init(start: t, end: t + 0.01)).first ?? media.files(in: .init(start: max(0, length - 0.05), end: length)).first
        guard let place, let m = place.media, m.hasPicture else { return nil }
        return (m, m.movie.lastPathComponent, place.range.start)
    }

    /// The fix that is there, at a moment of the take. nil: the playhead.
    func shapeFix(atRecorded t: Double? = nil) -> Timeline.ShapeFix? {
        guard let p = filePlace(atRecorded: t ?? head.recorded) else { return nil }
        return timeline.shapeFix(p.file, at: p.time)
    }

    /// Whether that file has a fix anywhere.
    func hasShapeFix(atRecorded t: Double? = nil) -> Bool {
        guard let p = filePlace(atRecorded: t ?? head.recorded) else { return false }
        return timeline.shapes?[p.file]?.isEmpty == false
    }

    /// From here on, the frames of this recording had this true shape. It starts at the first frame after a gap if the camera was switched near here. One undo step.
    func fixShape(width: Double, height: Double, atRecorded t: Double? = nil) {
        Task { await fixingShape(width: width, height: height, atRecorded: t) }
    }

    func fixingShape(width: Double, height: Double, atRecorded t: Double? = nil) async {
        guard let p = filePlace(atRecorded: t ?? head.recorded) else { return }
        if frameGaps[p.file] == nil {
            // Reads when every frame shows, off the main thread. Once for each file.
            let gaps = Timeline.gaps(in: await p.media.frameTimes())
            guard !closed else { return }
            frameGaps[p.file] = gaps
        }
        let start = Timeline.snapped(p.time, to: frameGaps[p.file] ?? [])
        change("Fix Stretched Picture") { $0.fixShape(p.file, from: start, width: width, height: height) }
    }

    func removeShapeFix(atRecorded t: Double? = nil) {
        guard let p = filePlace(atRecorded: t ?? head.recorded), timeline.shapes?[p.file] != nil else { return }
        change("Remove Picture Fix") { $0.removeShapeFix(p.file) }
    }
}
