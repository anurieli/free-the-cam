import AppKit
import AVFoundation
import Capture
import Document
import Editing
import Interop
import Render
import SwiftUI

/// Videos that were filmed somewhere else.
extension AppModel {
    struct Importing {
        var left: [(url: URL, project: String?)]
        var now: String?
        var count: Int
        var made: [URL] = []
        var problems: [String] = []
        var running: Bool { now != nil || !left.isEmpty }
    }

    /// Camera cards that are plugged in.
    nonisolated static func cards(in volumes: URL = URL(fileURLWithPath: "/Volumes")) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: volumes, includingPropertiesForKeys: nil)) ?? [])
            .map { $0.appendingPathComponent("DCIM") }.filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    private func pickVideos(several: Bool, message: String) -> [URL] {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.movie]
        panel.allowsMultipleSelection = several
        panel.canChooseDirectories = several
        panel.message = message
        if let card = Self.cards().first { panel.directoryURL = card }
        return panel.runModal() == .OK ? panel.urls : []
    }

    func askImport() {
        guard state == .idle else { return say("Stop the take first") }
        importVideos(pickVideos(several: true, message: "Pick videos to copy into \(library.shownName). The originals stay where they are."))
    }

    /// Copied into the project on screen.
    func importVideos(_ urls: [URL]) {
        guard !urls.isEmpty else { return }
        guard state == .idle else { return say("Stop the take first") }
        let videos = Importer.videos(in: urls)
        guard !videos.isEmpty else { return say("No videos there. Free the Cam opens MOV, MP4 and M4V.") }
        showTakes = true
        let new = videos.map { (url: $0, project: library.current) }
        if importing?.running == true {
            importing?.left += new
            importing?.count += new.count
            return
        }
        importing = Importing(left: new, count: new.count)
        importTask = Task { await importAll() }
    }

    private func importAll() async {
        while importing?.left.isEmpty == false, !Task.isCancelled {
            guard let next = importing?.left.removeFirst() else { break }
            importing?.now = next.url.lastPathComponent
            let folder = Package.url(next.project ?? TakeLibrary.inbox, in: library.root).appendingPathComponent("media")
            do {
                let made = try await Task.detached { [task = next.url] in try await Importer.bring(task, into: folder) }.cancellableValue
                importing?.made.append(made)
                library.reload()
            } catch {
                if !Task.isCancelled { importing?.problems.append("\(next.url.lastPathComponent): \(error.localizedDescription)") }
            }
        }
        importTask = nil
        guard var done = importing else { return }
        done.now = nil
        importing = done.made.isEmpty && done.problems.isEmpty ? nil : done
        if done.count == 1, let movie = done.made.first, state == .idle, over == nil { openEditor(await TakeLibrary.item(movie)) }
        let id = done.made
        DispatchQueue.main.asyncAfter(deadline: .now() + 15) { [weak self] in
            MainActor.assumeIsolated { if let now = self?.importing, !now.running, now.problems.isEmpty, now.made == id { self?.importing = nil } }
        }
    }

    func cancelImport() {
        importing?.left = []
        importTask?.cancel()
    }

    // MARK: Footage

    /// Says so when Footage has brought in clips since last time.
    func checkFootage() {
        guard hasFootage else { return }
        let key = "footageSeen"
        guard let seen = UserDefaults.standard.object(forKey: key) as? Date else { return UserDefaults.standard.set(Date(), forKey: key) }
        Task {
            let new = await Task.detached { Self.fresh(FootageLibrary.clips(), since: seen) }.value
            if newClips != new { newClips = new }
        }
    }

    /// Not what Free the Cam sent there itself.
    nonisolated static func fresh(_ clips: [FootageClip], since seen: Date) -> [FootageClip] {
        clips.filter { $0.file != nil && ($0.imported ?? .distantPast) > seen && !$0.name.hasPrefix("REC_") }
    }

    func sawFootage() {
        newClips = []
        UserDefaults.standard.set(Date(), forKey: "footageSeen")
    }

    // MARK: Lining up

    func startLineUp(_ take: TakeItem) {
        guard state == .idle else { return say("Stop the take first") }
        guard Package.of(take.movie) != nil else { problem = "This take isn't in a project yet. Right-click it, choose Move to Project, and try again."; return }
        openEditor(take)
        guard let edit, edit.take.id == take.id else { return }
        edit.pause()
        lineUp = LineUpModel(edit)
    }

    func pickCameraFile() -> URL? { pickVideos(several: false, message: "Pick the video your camera recorded.").first }

    func useOriginalPicture() {
        edit?.originalPicture()
        say("Your own recording again")
    }
}

extension Task where Failure == Error {
    /// Waits for it, and stops it if whoever waits is stopped.
    var cancellableValue: Success {
        get async throws { try await withTaskCancellationHandler { try await value } onCancel: { cancel() } }
    }
}

/// Puts a camera's own file in place of the picture Free the Cam recorded.
@MainActor
final class LineUpModel: ObservableObject, Identifiable {
    enum Step: Equatable { case pick, listening, found, copying, failed(String) }

    let edit: EditorModel
    @Published private(set) var step = Step.pick
    @Published private(set) var likely: [FootageClip] = []
    @Published private(set) var file: URL?
    /// For each recording it goes with: seconds to add to get the same moment in the camera's file.
    private var offsets: [String: Double] = [:]
    /// The recording that's shown, where they overlap in it, and the camera's frame rate.
    private var shown: URL?
    @Published private(set) var range = 0.0...1.0
    private var fps = 30.0
    @Published private(set) var nudge = 0
    @Published var time = 0.0 { didSet { look() } }
    @Published var sound = false
    @Published private(set) var mine: CGImage?
    @Published private(set) var theirs: CGImage?
    private var work: Task<Void, Never>?
    private var looking: Task<Void, Never>?

    init(_ edit: EditorModel) {
        self.edit = edit
        let take = edit.take
        Task { likely = await Task.detached { await Self.filmed(during: take.date, take.length) }.value }
    }

    /// In Footage, or on a card, at the same time.
    nonisolated static func filmed(during start: Date, _ length: Double) async -> [FootageClip] {
        var all = FootageLibrary.clips().filter { $0.file != nil && !$0.name.hasPrefix("REC_") }
        for file in Importer.videos(in: AppModel.cards()) where !all.contains(where: { $0.name == file.lastPathComponent }) {
            let filmed = await Importer.date(of: file)
            guard abs(filmed.timeIntervalSince(start)) < 43200 else { continue }
            let length = (try? await AVURLAsset(url: file).load(.duration).seconds) ?? 0
            all.append(.init(id: file.path, name: file.lastPathComponent, filmed: filmed, imported: nil, length: length, camera: "On the card", file: file, drive: nil, picture: nil))
        }
        return overlap(all, start, length)
    }

    /// Clocks can be a few minutes apart.
    nonisolated static func overlap(_ clips: [FootageClip], _ start: Date, _ length: Double, slack: Double = 180) -> [FootageClip] {
        clips.filter { c in
            guard let filmed = c.filmed?.timeIntervalSince(start) else { return false }
            return filmed < length + slack && filmed + c.length > -slack
        }
    }

    func use(_ url: URL) {
        file = url
        step = .listening
        work?.cancel()
        work = Task {
            do { try await listen(url) } catch {
                if !Task.isCancelled { step = .failed(error.localizedDescription) }
            }
        }
    }

    private func listen(_ url: URL) async throws {
        for _ in 0..<100 where edit.media == nil && edit.problem == nil { try await Task.sleep(for: .milliseconds(100)) }
        guard let media = edit.media else { throw TakeLibrary.Problem("This take couldn't be opened.") }
        // Everything recorded for this take, not just the first recording.
        let hosts = media.files(in: .init(start: 0, end: media.length)).compactMap(\.media) + Set(edit.timeline.parts).sorted().compactMap { media.fills[$0] }
        let found = try await Task.detached { () -> ([String: Double], Double, Double) in
            let asset = AVURLAsset(url: url)
            guard let video = try await asset.loadTracks(withMediaType: .video).first else { throw TakeLibrary.Problem("That isn't a video this Mac can open.") }
            let theirs = try await LineUp.loudness(of: url)
            guard !theirs.isEmpty else { throw TakeLibrary.Problem("That video has no sound, so there is nothing to line it up by.") }
            var out: [String: Double] = [:]
            for host in hosts where host.hasVoice && out[host.movie.lastPathComponent] == nil {
                try Task.checkCancellation()
                if let offset = LineUp.offset(try await LineUp.loudness(of: EditMedia.wav(of: host.movie) ?? host.movie), theirs) { out[host.movie.lastPathComponent] = offset }
            }
            return (out, try await video.load(.timeRange).end.seconds, Double(try await video.load(.nominalFrameRate)))
        }.cancellableValue
        try Task.checkCancellation()
        guard let first = hosts.first(where: { found.0[$0.movie.lastPathComponent] != nil }), let offset = found.0[first.movie.lastPathComponent] else {
            throw TakeLibrary.Problem("No match. The sound in that video isn't the sound in this take, or there's too little of it. Pick another file.")
        }
        offsets = found.0
        fps = max(found.2, 1)
        shown = first.movie
        nudge = 0
        sound = false
        let start = max(0, -offset), end = min(first.ownLength, found.1 - offset)
        range = start...max(end - 0.1, start + 0.1)
        step = .found
        time = (start + end) / 2
    }

    private var shift: Double { Double(nudge) / fps }

    /// For people.
    var summary: String {
        guard let shown, let offset = offsets[shown.lastPathComponent].map({ $0 + shift }) else { return "" }
        let seconds = String(format: "%.2f seconds", abs(offset))
        let covers = "It covers \(clockText(range.lowerBound)) to \(clockText(range.upperBound))" + (offsets.count > 1 ? ", and \(offsets.count - 1) more recorded \(offsets.count == 2 ? "part" : "parts")" : "") + "."
        return "Matched by sound. Your camera started \(seconds) \(offset >= 0 ? "before" : "after") Free the Cam. \(covers)"
    }

    /// Later in the camera's file, in frames.
    func move(_ frames: Int) {
        nudge += frames
        look()
    }

    private func look() {
        guard step == .found, let shown, let file, let offset = offsets[shown.lastPathComponent] else { return }
        looking?.cancel()
        let t = time, other = t + offset + shift
        looking = Task {
            async let a = Self.frame(shown, t)
            async let b = Self.frame(file, other)
            let (x, y) = await (a, b)
            guard !Task.isCancelled else { return }
            mine = x
            theirs = y
        }
    }

    private nonisolated static func frame(_ url: URL, _ t: Double) async -> CGImage? {
        let maker = AVAssetImageGenerator(asset: AVURLAsset(url: url))
        maker.appliesPreferredTrackTransform = true
        maker.maximumSize = CGSize(width: 900, height: 900)
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = .zero
        return try? await maker.image(at: EditMedia.time(max(0, t))).image
    }

    func confirm(_ done: @escaping () -> Void) {
        guard step == .found, let file else { return }
        step = .copying
        let take = edit.take, all = offsets.mapValues { $0 + shift }
        work = Task {
            do {
                let movie = try await Task.detached { try await Importer.bring(file, into: take.folder, partOf: take.name) }.cancellableValue
                try Task.checkCancellation()
                try await edit.replacePicture(with: movie, at: all, sound: sound)
                done()
            } catch {
                if !Task.isCancelled { step = .failed(error.localizedDescription) }
            }
        }
    }

    func again() { step = .pick; file = nil; mine = nil; theirs = nil }

    func stop() {
        work?.cancel()
        looking?.cancel()
    }
}
