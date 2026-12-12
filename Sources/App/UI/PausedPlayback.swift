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

    /// Reads the movie as it is now. False when there is nothing to show yet.
    func load(_ movie: URL) async -> Bool {
        let asset = AVURLAsset(url: movie)
        guard let length = try? await asset.load(.duration).seconds, length.isFinite, length >= 0.1 else { return false }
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
        player.seek(to: CMTime(seconds: to, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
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

    private func tick(_ t: Double) {
        guard isPlaying else { return }
        if let to = Self.skip(t, skipping) {
            if to >= duration { stop(); time = duration; return }
            seek(to: to)
            return
        }
        time = t
    }
}
