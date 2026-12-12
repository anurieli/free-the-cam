import AVFoundation
import Foundation

/// Plays back the take that is still being recorded, while it is paused.
/// The movie file is open and growing, so every `load` reads it fresh.
@MainActor
final class PausedPlayback: ObservableObject {
    @Published private(set) var isPlaying = false
    @Published private(set) var time: Double = 0
    /// The only sound here. Tests must never be heard.
    let player: AVPlayer = {
        let player = AVPlayer()
        player.volume = 1
        player.isMuted = NSClassFromString("XCTestCase") != nil
        return player
    }()
    /// Cuts to jump over while playing.
    var skipping: [ClosedRange<Double>] = []

    private var observer: Any?
    private var ended: NSObjectProtocol?
    private var duration: Double = 0

    init() {
        observer = player.addPeriodicTimeObserver(forInterval: CMTime(value: 1, timescale: 30), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t.seconds) }
        }
        ended = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] note in
            MainActor.assumeIsolated {
                guard let self, note.object as? AVPlayerItem === self.player.currentItem else { return }
                self.isPlaying = false
                self.time = self.duration
            }
        }
    }

    deinit {
        if let observer { player.removeTimeObserver(observer) }
        if let ended { NotificationCenter.default.removeObserver(ended) }
    }

    /// The end of the cut `t` is inside, following cuts that touch it. Nil when `t` is not in a cut.
    nonisolated static func skip(_ t: Double, _ cuts: [ClosedRange<Double>]) -> Double? {
        var end: Double?
        var at = t
        var moved = true
        while moved {
            moved = false
            for c in cuts where c.contains(at) && c.upperBound > (end ?? -.infinity) {
                end = c.upperBound
                at = c.upperBound
                moved = true
            }
        }
        return end
    }

    /// Reads the movie as it is now. False when there is nothing to show yet, or when `isCurrent` says,
    /// once the file is read, that this load is no longer wanted. Then the player is left as it was.
    func load(_ movie: URL, isCurrent: @MainActor () -> Bool = { true }) async -> Bool {
        let asset = AVURLAsset(url: movie)
        guard let length = try? await asset.load(.duration).seconds, length.isFinite, length >= 0.1, isCurrent() else { return false }
        isPlaying = false
        player.pause()
        duration = length
        player.replaceCurrentItem(with: AVPlayerItem(asset: asset))
        time = 0
        return true
    }

    func seek(to t: Double) {
        let to = min(max(0, t), duration)
        time = to
        // Rounded up to the next tick, so the time we land on is never just below `to`.
        player.seek(to: CMTime(value: CMTimeValue((to * 600).rounded(.up)), timescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
    }

    func play() {
        guard player.currentItem != nil else { return }
        if time >= duration - 0.05 { seek(to: 0) }
        isPlaying = true
        player.play()
    }

    func stop() {
        isPlaying = false
        player.pause()
    }

    enum Step: Equatable { case carryOn, jump(to: Double), finish }

    /// What to do at time `t` while playing. A cut's end is outside the cut, so landing on it never jumps again.
    nonisolated static func step(_ t: Double, _ cuts: [ClosedRange<Double>], duration: Double) -> Step {
        guard let to = skip(t, cuts), t < to else { return .carryOn }
        return to >= duration ? .finish : .jump(to: to)
    }

    func tick(_ t: Double) {
        guard isPlaying else { return }
        switch Self.step(t, skipping, duration: duration) {
        case .carryOn: time = t
        case .jump(let to): seek(to: to)
        case .finish: stop(); time = duration
        }
    }
}
