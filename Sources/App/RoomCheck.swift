import AVFoundation
import Assist
import Combine
import Document
import Foundation
import ImageIO
import Render

/// `Recorder --room-check <movie> <seconds> <out-folder> [words]`: a room made through KIE for a real take, end to end, for a developer to look at.
/// Grabs camera 1 at `seconds`, makes a room (medium) with the live KIE send, or with `--again <saved room folder>` makes that room again for this take at its size, keeps choice 1 as "Check" in `<out>/Rooms`, and exports 10 seconds from `seconds` with it on.
/// The key is `KIE_KEY` when it is set (empty counts as no key), otherwise the one saved in Settings. It costs KIE credits, so `swift test` never runs it. Plays nothing.
enum RoomCheck {
    static func run(_ args: [String]) -> Never {
        let i = args.firstIndex(of: "--room-check")!
        let rest = Array(args[(i + 1)...])
        guard rest.count >= 3, let seconds = Double(rest[1]), seconds >= 0 else {
            say("Usage: Recorder --room-check <movie> <seconds> <out-folder> [--again <saved room folder>] [words]")
            exit(1)
        }
        let movie = URL(fileURLWithPath: rest[0]), out = URL(fileURLWithPath: rest[2])
        var tail = Array(rest.dropFirst(3)), again: URL?
        if let a = tail.firstIndex(of: "--again") {
            guard a + 1 < tail.count else { say("--again needs a saved room folder."); exit(1) }
            again = URL(fileURLWithPath: tail[a + 1])
            tail.removeSubrange(a...(a + 1))
        }
        let words = tail.joined(separator: " ")
        Task { @MainActor in
            do {
                try await check(movie: movie, at: seconds, out: out, words: words, againFrom: again)
                exit(0)
            } catch {
                say("FAILED \(RoomMaker.words(error))")
                exit(1)
            }
        }
        dispatchMain()
    }

    private static let begin = Date()
    /// What a check writes that is already in `out`, by name: the video, the pictures sent, the choices and the frame. Empty: `out` is free to use.
    static func taken(in out: URL) -> [String] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: out.path)) ?? []
        return names.filter { ["room-check.mp4", "canvas.jpg", "mask.png", "room-sent.jpg", "frame-at-2s.png"].contains($0) || ($0.hasPrefix("choice-") && $0.hasSuffix(".png")) }.sorted()
    }

    private static func say(_ s: String) { FileHandle.standardOutput.write((s + "\n").data(using: .utf8)!) }
    private static func log(_ s: String) { say(String(format: "[%6.1fs] ", Date().timeIntervalSince(begin)) + s) }

    @MainActor private static func check(movie: URL, at seconds: Double, out: URL, words: String, againFrom: URL?) async throws {
        let env = ProcessInfo.processInfo.environment["KIE_KEY"]
        guard let key = (env ?? KIEKey.read())?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            throw RecorderError("No KIE key: set KIE_KEY, or add the key in Settings, AI.")
        }
        log("key from \(env != nil ? "KIE_KEY" : "Settings")")
        let fm = FileManager.default
        let exported = out.appendingPathComponent("room-check.mp4")
        // Checked before anything is sent, so a run that can't finish spends nothing, and nothing from an earlier run is written over.
        if let first = taken(in: out).first { throw RecorderError("\(out.appendingPathComponent(first).path) is already there. Use a new out folder.") }
        try fm.createDirectory(at: out, withIntermediateDirectories: true)
        Rooms.folder = out.appendingPathComponent("Rooms")
        // The room to make again, copied into this run's rooms (never moved), and read the way the Room panel reads it.
        var again: Rooms.Saved?
        if let from = againFrom {
            guard let id = UUID(uuidString: from.lastPathComponent) else { throw RecorderError("\(from.path) isn't a saved room folder.") }
            try fm.createDirectory(at: Rooms.folder, withIntermediateDirectories: true)
            try fm.copyItem(at: from, to: Rooms.folder.appendingPathComponent(from.lastPathComponent))
            guard let saved = Rooms.find(id) else { throw RecorderError("\(from.path) can't be read as a saved room.") }
            again = saved
            log("again from \"\(saved.room.name)\" at \(saved.room.size)")
        }
        let roomSize = again?.room.size ?? .medium

        // 1. Camera 1 at `seconds`, as the Room panel takes it.
        var media = try await EditMedia.open(movie: movie, wav: EditMedia.wav(of: movie))
        guard media.hasPicture else { throw RecorderError("\(movie.lastPathComponent) has no picture.") }
        guard seconds < media.length else { throw RecorderError("The take is \(String(format: "%.1f", media.length)) s long.") }
        guard let frame = await media.cameraFrame(Timeline(), at: seconds, camera: 1, maxWidth: 3840) else { throw RecorderError("Couldn't read camera 1 at \(seconds) s.") }
        log("frame \(frame.width)x\(frame.height) at \(seconds) s")

        // The pictures that go to KIE, from the same calls RoomMaker makes.
        let canvasURL = out.appendingPathComponent("canvas.jpg"), maskURL = out.appendingPathComponent("mask.png")
        let sent = try RoomMaker.canvas(frame: frame, size: roomSize, again: again)
        try sent.jpeg.write(to: canvasURL)
        try sent.mask.write(to: maskURL)
        let roomSentURL = out.appendingPathComponent("room-sent.jpg")
        if let old = sent.old { try old.write(to: roomSentURL) }

        // 2. The room, with every step said.
        let maker = RoomMaker(send: KIE.live, key: { key })
        let watching = maker.$state.removeDuplicates().sink { log("state \(describe($0))") }
        await maker.make(frame: frame, size: roomSize, words: words, again: again)
        watching.cancel()
        if case let .failed(why) = maker.state { throw RecorderError(why) }
        guard case .picking = maker.state, let first = maker.choices.first else { throw RecorderError("No room came back.") }

        var written = [canvasURL, maskURL] + (sent.old != nil ? [roomSentURL] : [])
        for (n, choice) in maker.choices.enumerated() {
            let room = out.appendingPathComponent("choice-\(n + 1).png")
            try png(choice.room, to: room)
            written.append(room)
            if let desk = choice.desk {
                let url = out.appendingPathComponent("choice-\(n + 1)-desk.png")
                try png(desk, to: url)
                written.append(url)
            }
        }

        // 3. Keep choice 1.
        let saved = try await maker.keep(first, frame: frame, size: roomSize, words: words, name: "Check")
        log("kept \"\(saved.room.name)\" in \(saved.folder.path)")

        // 4. 10 seconds from `seconds` with the room on, through the app's own export.
        var t = Timeline()
        t.room = Timeline.RoomRef(id: saved.id, name: saved.room.name, at: seconds)
        let end = min(seconds + 10, media.length)
        if seconds >= Timeline.shortest { t.cuts.append(.init(start: 0, end: seconds, why: "Cut")) }
        if media.length - end >= Timeline.shortest { t.cuts.append(.init(start: end, end: media.length, why: "Cut")) }
        // As a take is exported without being open: matched to camera 1 at `t.room.at`.
        media.room = await EditorModel.roomLook(saved, media, t)
        guard media.room != nil else { throw RecorderError("The kept room's pictures can't be read.") }
        let session = try ExportKind.mp4.session(media, t)
        session.outputURL = exported
        log("exporting \(String(format: "%.1f", end - seconds)) s")
        await session.export()
        guard session.status == .completed else { throw RecorderError("Export failed: \(session.error?.localizedDescription ?? "unknown reason")") }
        log("exported")
        written.append(exported)

        // The composited frame 2 seconds in, through the same video composition.
        let still = AVAssetImageGenerator(asset: session.asset)
        still.videoComposition = session.videoComposition
        still.appliesPreferredTrackTransform = true
        still.requestedTimeToleranceBefore = .zero
        still.requestedTimeToleranceAfter = .zero
        let at2 = out.appendingPathComponent("frame-at-2s.png")
        try png(try await still.image(at: EditMedia.time(min(2, end - seconds - 0.1))).image, to: at2)
        written.append(at2)

        // 5. What came out.
        let size = try await exportedSize(exported)
        say("")
        say("ROOM CHECK")
        for url in written { say("  \(url.path)") }
        say("  room folder: \(saved.folder.path)")
        say("export size: \(Int(size.width))x\(Int(size.height))")
        for (n, c) in maker.choices.enumerated() {
            let fit = c.fit.map { String(format: "scale %.4f x %.4f, shift %.1f, %.1f px, turn %.3f", $0.scaleX, $0.scaleY, $0.dx, $0.dy, $0.rotation) } ?? "none"
            let desk = c.deskLine.map { String(format: "%.3f of the height", $0) } ?? "none"
            say("choice \(n + 1): fit \(fit); desk line \(desk)")
        }
        guard size == RoomCanvas.size else { throw RecorderError("The export is \(Int(size.width))x\(Int(size.height)), not 3840x2160.") }
        say("OK")
    }

    private static func describe(_ s: RoomMaker.State) -> String {
        switch s {
        case .idle: "idle"
        case let .working(what): "working: \(what)"
        case .picking: "picking"
        case let .failed(why): "failed: \(why)"
        }
    }

    private static func exportedSize(_ url: URL) async throws -> CGSize {
        guard let track = try await AVURLAsset(url: url).loadTracks(withMediaType: .video).first else { throw RecorderError("The export has no picture.") }
        let (size, turn) = try await track.load(.naturalSize, .preferredTransform)
        let upright = size.applying(turn)
        return CGSize(width: abs(upright.width), height: abs(upright.height))
    }

    private static func png(_ image: CGImage, to url: URL) throws {
        guard let out = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else { throw RecorderError("Couldn't write \(url.lastPathComponent).") }
        CGImageDestinationAddImage(out, image, nil)
        guard CGImageDestinationFinalize(out) else { throw RecorderError("Couldn't write \(url.lastPathComponent).") }
    }
}
