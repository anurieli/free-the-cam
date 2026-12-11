import Assist
import CoreGraphics
import Document
import Foundation
import ImageIO
import Render

/// Makes a room: the camera frame goes into a bigger canvas with a mask that keeps the frame, KIE fills in the room around it twice at once, each answer is lined up with the frame and lit to match, and the two are offered to pick from.
/// Nothing is saved until one is kept. The picture work runs off the main thread.
@MainActor
final class RoomMaker: ObservableObject {
    enum State: Equatable { case idle, working(String), picking, failed(String) }

    /// One result to pick: the room lit to match with the frame in it, and the desk layer if a desk line was found.
    struct Choice: Identifiable {
        let id = UUID()
        let room: CGImage
        let desk: CGImage?
        /// Where the desk layer starts, as a fraction of the room's height, as `Room.desk`. nil: no desk layer.
        let deskLine: Double?
        /// How the answer was lined up with the canvas. Kept for `--room-check`; nothing else reads it.
        var fit: RoomCanvas.Fit? = nil
    }

    @Published var state: State = .idle
    @Published var choices: [Choice] = []

    typealias Sleep = @Sendable (Duration) async throws -> Void

    private let send: KIE.Send
    private let key: () -> String?
    /// How waiting for KIE sleeps between asks. Tests pass one that returns at once.
    private let sleep: Sleep

    init(send: @escaping KIE.Send = KIE.live, key: @escaping () -> String? = KIEKey.read, sleep: @escaping Sleep = { try await Task.sleep(for: $0) }) {
        self.send = send
        self.key = key
        self.sleep = sleep
    }

    nonisolated static let noKey = "Add your KIE key in Settings, AI."
    nonisolated static let offLine = "The room came back out of line with the frame. Try again."

    /// Two calls at once, each made once more if its answer doesn't line up with the frame. Ends `.picking` with one or two choices, in a stable order, or `.failed` with the first call's problem.
    /// `sent` is the copy of `frame` that goes to KIE, with the take's blurs on it (the frame itself when nil): the canvas is made from it and the answer lined up with it.
    /// The room keeps the real `frame`, since it stays on the Mac. With `again`, the saved room's desk goes too, so KIE keeps the same desk and what is on it.
    func make(frame: CGImage, sent: CGImage? = nil, size: RoomSize, words: String, again: Rooms.Saved?) async {
        if case .working = state { return }
        choices = []
        guard let key = key()?.trimmingCharacters(in: .whitespacesAndNewlines), !key.isEmpty else {
            state = .failed(Self.noKey)
            return
        }
        state = .working("Sending the frame")
        let send = send, sleep = sleep, prompt = KIE.words(words, again: again != nil), sent = sent ?? frame
        do {
            // The pictures are made before anything is sent, so a room that can't be read sends nothing.
            let canvas = try await Task.detached { try Self.canvas(frame: sent, size: size, again: again) }.value
            // One upload for both calls: the same pictures, sent once. The canvas, then its mask, then with `again` the saved room's desk.
            var images = [try await KIE.upload(canvas.jpeg, name: "canvas.jpg", key: key, send: send)]
            let mask = try await KIE.upload(canvas.mask, name: "mask.png", key: key, send: send)
            if let old = canvas.old { images.append(try await KIE.upload(old, name: "room.jpg", key: key, send: send)) }
            // Stopped while sending, as when the take closes: no room is asked for.
            try Task.checkCancellation()
            state = .working("Making the room, about a minute")
            let lining: @Sendable () async -> Void = { [weak self] in await self?.liningUp() }
            let results = await withTaskGroup(of: (Int, Result<Choice, Error>).self) { group in
                for i in 0..<2 {
                    group.addTask {
                        do {
                            return (i, .success(try await Self.call(canvas: canvas.image, place: canvas.place, frame: frame, sent: sent, prompt: prompt, images: images, mask: mask, key: key, send: send, sleep: sleep, lining: lining)))
                        } catch {
                            return (i, .failure(error))
                        }
                    }
                }
                var out: [(Int, Result<Choice, Error>)] = []
                for await r in group { out.append(r) }
                return out.sorted { $0.0 < $1.0 }.map(\.1)
            }
            if Task.isCancelled { state = .idle; return }
            let made = results.compactMap { try? $0.get() }
            if made.isEmpty {
                let first = results.compactMap { r -> Error? in if case let .failure(e) = r { return e } else { return nil } }.first
                state = .failed(first.map(Self.words) ?? Self.offLine)
            } else {
                choices = made
                state = .picking
            }
        } catch {
            state = Task.isCancelled ? .idle : .failed(Self.words(error))
        }
    }

    /// Saves the picked room, named `name` (made unique among the saved rooms), with the frame as its reference, off the main thread. Then there is nothing left to pick.
    /// `from`: the setting it was made again from, if it was.
    func keep(_ choice: Choice, frame: CGImage, size: RoomSize, words: String, name: String, from: UUID? = nil) async throws -> Rooms.Saved {
        let place = RoomCanvas.place(camera: CGSize(width: frame.width, height: frame.height), size: size), c = RoomCanvas.size
        let room = Room(name: name, frame: .init(x: place.minX / c.width, y: place.minY / c.height, width: place.width / c.width, height: place.height / c.height),
                        desk: choice.deskLine, camera: .init(width: frame.width, height: frame.height), size: size, words: words, model: KIE.model, from: from)
        let image = choice.room, desk = choice.desk
        let saved = try await Task.detached { try Rooms.save(room, image: image, desk: desk, reference: frame) }.value
        choices = []
        state = .idle
        return saved
    }

    private func liningUp() {
        if case .working = state { state = .working("Lining it up") }
    }

    /// What people see for a problem.
    nonisolated static func words(_ error: Error) -> String {
        (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
    }

    // MARK: Off the main thread

    /// The canvas to send, as a picture and as a JPEG, where the frame is in it, its mask as a PNG (black over the frame, white around it), and with `again` the saved room's desk, as a JPEG.
    /// `frame` is the copy that leaves the Mac. Not private so `--room-check` can write the exact pictures that were sent.
    nonisolated static func canvas(frame: CGImage, size: RoomSize, again: Rooms.Saved?) throws -> (image: CGImage, place: CGRect, jpeg: Data, mask: Data, old: Data?) {
        let place = RoomCanvas.place(camera: CGSize(width: frame.width, height: frame.height), size: size)
        let image = RoomCanvas.canvas(frame: frame, place: place)
        guard let sent = jpeg(image), let mask = png(RoomCanvas.mask(place: place)) else { throw RecorderError("The frame couldn't be made ready to send.") }
        guard let again else { return (image, place, sent, mask, nil) }
        guard let room = Rooms.image(again.image) else { throw RecorderError("The saved room's picture can't be read.") }
        let f = again.room.frame, w = CGFloat(room.width), h = CGFloat(room.height)
        guard let old = RoomCanvas.deskBand(room: room, place: CGRect(x: f.x * w, y: f.y * h, width: f.width * w, height: f.height * h)),
              let data = jpeg(old) else { throw RecorderError("The saved room couldn't be made ready to send.") }
        return (image, place, sent, mask, data)
    }

    /// One call: start, wait, fetch, line up. Made once more when the answer doesn't line up. The answer is lined up with the canvas that was sent, made from `sent`.
    private nonisolated static func call(canvas: CGImage, place: CGRect, frame: CGImage, sent: CGImage, prompt: String, images: [URL], mask: URL, key: String,
                                         send: KIE.Send, sleep: Sleep, lining: @Sendable () async -> Void) async throws -> Choice {
        for _ in 0..<2 {
            let task = try await KIE.start(prompt: prompt, images: images, mask: mask, key: key, send: send)
            let url = try await KIE.wait(task: task, key: key, send: send, sleep: sleep)
            let data = try await KIE.download(url, send: send)
            await lining()
            try Task.checkCancellation()
            guard let result = decode(data) else { throw KIE.Problem.unreadable }
            if let fit = RoomCanvas.register(canvas: canvas, result: result, place: place),
               RoomCanvas.acceptable(fit, canvas: RoomCanvas.size, result: CGSize(width: result.width, height: result.height)) {
                return finish(canvas: canvas, result: result, fit: fit, place: place, frame: frame, sent: sent)
            }
        }
        throw RecorderError(offLine)
    }

    /// The answer at the canvas's size, the desk line, the light matched to the frame, and the two layers.
    /// The desk line and the light compare the answer with what was sent, blurs and all; the layers hold the real frame.
    private nonisolated static func finish(canvas: CGImage, result: CGImage, fit: RoomCanvas.Fit, place: CGRect, frame: CGImage, sent: CGImage) -> Choice {
        let aligned = RoomCanvas.aligned(result: result, fit: fit)
        let line = RoomCanvas.deskLine(canvas: canvas, aligned: aligned, place: place)
        let model = aligned.cropping(to: place.integral) ?? aligned
        let light = RoomCanvas.lightCube(model: model, real: sent)
        let made = RoomCanvas.layers(aligned: aligned, frame: frame, place: place, desk: line, light: light)
        return Choice(room: made.room, desk: made.desk, deskLine: line.map { $0 / Double(aligned.height) }, fit: fit)
    }

    private nonisolated static func jpeg(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, "public.jpeg" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, [kCGImageDestinationLossyCompressionQuality: 0.92] as CFDictionary)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }

    private nonisolated static func png(_ image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let out = CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(out, image, nil)
        return CGImageDestinationFinalize(out) ? data as Data : nil
    }

    private nonisolated static func decode(_ data: Data) -> CGImage? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        return CGImageSourceCreateImageAtIndex(source, 0, nil)
    }
}
