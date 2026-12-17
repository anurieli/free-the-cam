import AppKit
import AVFoundation
import Document
import Jobs
import Render

/// What the jobs that lay things on a take have there now, with one frame of the finished video for each. For the list and for Home.
@MainActor
final class JobLook: ObservableObject {
    /// By the job's id.
    @Published private(set) var laid: [String: JobLaid] = [:]
    @Published private(set) var pictures: [String: NSImage] = [:]
    /// Nothing is drawn while this is on: a recording needs the Mac.
    var isPaused = false { didSet { if !isPaused { for id in later { want(id) } } } }
    private var asked: [String: JobLaid] = [:], later: Set<String> = []
    private var drawing: Task<Void, Never>?

    func take(_ new: [String: JobLaid]) {
        guard new != laid else { return }
        laid = new
        for id in asked.keys where new[id] == nil { (asked[id], pictures[id]) = (nil, nil) }
        for id in asked.keys { want(id) }
    }

    /// A frame with its layers on it. One at a time, and again only after the take was saved.
    func want(_ id: String) {
        guard let l = laid[id], asked[id] != l else { return }
        guard !isPaused else { later.insert(id); return }
        later.remove(id)
        asked[id] = l
        drawing = Task { [weak self, before = drawing] in
            await before?.value
            guard let self, self.asked[id] == l else { return }
            let image = await Task.detached(priority: .utility) { await Self.frame(l) }.value
            guard self.asked[id] == l, let image else { return }
            self.pictures[id] = NSImage(cgImage: image, size: .zero)
        }
    }

    nonisolated static func frame(_ l: JobLaid) async -> CGImage? {
        guard let face = l.face, let (media, t) = try? await EditorModel.laidOut(l.movie), media.hasPicture else { return nil }
        let pieces = media.pieces(t)
        guard let run = t.layerRuns(pieces).first(where: { $0.layer.id == face.id }), let built = try? media.build(t, pieces: pieces, picture: true, voice: false) else { return nil }
        let maker = AVAssetImageGenerator(asset: built.asset)
        maker.videoComposition = built.video
        maker.maximumSize = CGSize(width: 640, height: 640)
        return try? await maker.image(at: EditMedia.time((run.start + run.end) / 2)).image
    }
}
