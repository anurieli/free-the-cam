import Accelerate
import AVFoundation
import Document

/// Measures how a voice sounds, over the speech only: its tone, and how much its loudness moves.
/// A port of `measure()` in docs/superpowers/specs/2026-12-09-sound-tab-research/measure.py; the numbers match it.
package enum VoiceTone {
    private static let segment = 4096
    private static let minimumSpeech = 4.0

    /// The loudness of each 50 ms frame, and which frames are speech: above a gate set by the room and the voice.
    private static func frames(_ x: [Float], rate: Double) -> (rms: [Double], speech: [Bool], size: Int)? {
        let size = Int(rate * 0.05)
        let n = size > 0 ? x.count / size : 0
        guard n > 0 else { return nil }
        var rms = [Double](repeating: 0, count: n)
        for f in 0..<n {
            var sum = 0.0
            for i in (f * size)..<((f + 1) * size) { let v = Double(x[i]); sum += v * v }
            rms[f] = (sum / Double(size)).squareRoot()
        }
        let heard = rms.filter { $0 > 0 }.sorted()
        guard !heard.isEmpty else { return nil }
        let room = heard[heard.count / 10], talk = heard[heard.count * 95 / 100]
        let gate = max(room * 2.5, talk * 0.1)
        return (rms, rms.map { $0 > gate }, size)
    }

    /// How many seconds of the take are speech.
    package static func speechSeconds(_ x: [Float], rate: Double) -> Double {
        guard let f = frames(x, rate: rate) else { return 0 }
        return Double(f.speech.filter { $0 }.count) * Double(f.size) / rate
    }

    /// The level of each band in `Sound.bands` in the speech, in dB, set so the 300 Hz to 3 kHz bands average 0. Nil under 4 s of speech.
    package static func tone(_ x: [Float], rate: Double) -> [Double]? {
        guard let f = frames(x, rate: rate), Double(f.speech.filter { $0 }.count) * Double(f.size) / rate >= minimumSpeech else { return nil }
        let seg = segment, half = seg / 2
        var window = [Double](repeating: 0, count: seg)
        // numpy's hanning is the symmetric window, 0.5 - 0.5 cos(2 pi n / (N - 1)).
        for i in 0..<seg { window[i] = 0.5 - 0.5 * cos(2 * Double.pi * Double(i) / Double(seg - 1)) }
        guard let setup = vDSP_create_fftsetupD(vDSP_Length(12), FFTRadix(kFFTRadix2)) else { return nil }
        defer { vDSP_destroy_fftsetupD(setup) }

        var spectrum = [Double](repeating: 0, count: half + 1)
        var count = 0
        var real = [Double](repeating: 0, count: half), imag = [Double](repeating: 0, count: half)
        var i = 0
        while i < x.count - seg {
            defer { i += seg }
            let f0 = i / f.size
            let slice = f.speech[min(f0, f.speech.count)..<min(f0 + seg / f.size + 1, f.speech.count)]
            if !slice.isEmpty, Double(slice.filter { $0 }.count) / Double(slice.count) < 0.9 { continue }
            // Pack the windowed samples as even and odd pairs, for the real transform.
            for k in 0..<half {
                real[k] = Double(x[i + 2 * k]) * window[2 * k]
                imag[k] = Double(x[i + 2 * k + 1]) * window[2 * k + 1]
            }
            real.withUnsafeMutableBufferPointer { r in
                imag.withUnsafeMutableBufferPointer { m in
                    var split = DSPDoubleSplitComplex(realp: r.baseAddress!, imagp: m.baseAddress!)
                    vDSP_fft_zripD(setup, &split, 1, vDSP_Length(12), FFTDirection(kFFTDirection_Forward))
                }
            }
            // vDSP gives twice the transform; DC and Nyquist come packed in the first pair.
            spectrum[0] += (real[0] / 2) * (real[0] / 2)
            spectrum[half] += (imag[0] / 2) * (imag[0] / 2)
            for k in 1..<half { spectrum[k] += (real[k] / 2) * (real[k] / 2) + (imag[k] / 2) * (imag[k] / 2) }
            count += 1
        }

        let step = rate / Double(seg), edge = pow(2.0, 1.0 / 6)
        var bands = Sound.bands.map { c -> Double in
            let lo = c / edge, hi = c * edge
            var sum = 0.0
            for k in 0...half { let hz = Double(k) * step; if hz >= lo && hz < hi { sum += spectrum[k] } }
            return 10 * log10(sum / Double(max(count, 1)) + 1e-20)
        }
        let mid = Sound.bands.indices.filter { Sound.bands[$0] >= 300 && Sound.bands[$0] <= 3000 }
        let average = mid.map { bands[$0] }.reduce(0, +) / Double(mid.count)
        bands = bands.map { $0 - average }
        return bands
    }

    /// How far the speech level moves: the 90th minus the 10th percentile of the loudness of 400 ms blocks of speech, in dB.
    private static func spreadOf(_ x: ArraySlice<Float>, rate: Double) -> Double? {
        guard let f = frames(Array(x), rate: rate) else { return nil }
        let w = 8, m = f.rms.count / w
        var levels: [Double] = []
        for b in 0..<m {
            let range = (b * w)..<((b + 1) * w)
            guard Double(f.speech[range].filter { $0 }.count) / Double(w) > 0.7 else { continue }
            let mean = range.map { f.rms[$0] * f.rms[$0] }.reduce(0, +) / Double(w)
            levels.append(20 * log10(max(mean.squareRoot(), 1e-9)))
        }
        guard !levels.isEmpty else { return nil }
        levels.sort()
        func percentile(_ p: Double) -> Double {
            let at = p / 100 * Double(levels.count - 1), lo = Int(at.rounded(.down)), hi = min(lo + 1, levels.count - 1)
            return levels[lo] + (levels[hi] - levels[lo]) * (at - Double(lo))
        }
        return percentile(90) - percentile(10)
    }

    /// The middle value of the speech-level spread over 60-second windows, the whole take when it is shorter.
    package static func spread(_ x: [Float], rate: Double) -> Double? {
        let window = Int(rate * 60)
        let windows = max(1, x.count / max(window, 1))
        var values: [Double] = []
        for w in 0..<windows {
            let lo = w * x.count / windows, hi = (w + 1) * x.count / windows
            if let s = spreadOf(x[lo..<hi], rate: rate) { values.append(s) }
        }
        guard !values.isEmpty else { return nil }
        return values.sorted()[values.count / 2]
    }

    /// 1 when the speech level is already even (a spread of 4.5 dB or less), 0 at 9.5 dB or more.
    package static func evenness(spread: Double) -> Double {
        min(max((9.5 - spread) / 5, 0), 1)
    }

    /// Mono samples of any audio or video file, at `rate`. With `seconds`, only that much from the start, so a long file is not all in memory.
    package static func read(_ url: URL, rate: Double = 48000, seconds: Double? = nil) throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first else { throw RecorderError("\(url.lastPathComponent) has no sound to read") }
        let reader: AVAssetReader
        do { reader = try AVAssetReader(asset: asset) } catch { throw RecorderError("Could not read the sound in \(url.lastPathComponent)") }
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 32, AVLinearPCMIsFloatKey: true,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
            AVNumberOfChannelsKey: 1, AVSampleRateKey: rate,
        ])
        guard reader.canAdd(output) else { throw RecorderError("Could not read the sound in \(url.lastPathComponent)") }
        reader.add(output)
        let most = seconds.map { Int(max(0, $0) * rate) } ?? Int.max
        if let seconds { reader.timeRange = CMTimeRange(start: .zero, duration: CMTime(seconds: max(0, seconds), preferredTimescale: 48000)) }
        guard reader.startReading() else { throw RecorderError("Could not read the sound in \(url.lastPathComponent)") }
        var samples: [Float] = []
        while samples.count < most, let buffer = output.copyNextSampleBuffer(), let block = CMSampleBufferGetDataBuffer(buffer) {
            let length = CMBlockBufferGetDataLength(block)
            var chunk = [Float](repeating: 0, count: length / MemoryLayout<Float>.size)
            chunk.withUnsafeMutableBytes { _ = CMBlockBufferCopyDataBytes(block, atOffset: 0, dataLength: length, destination: $0.baseAddress!) }
            samples += chunk.prefix(most - samples.count)
        }
        if samples.count >= most, reader.status == .reading { reader.cancelReading() }
        if reader.status == .failed { throw RecorderError("Could not read the sound in \(url.lastPathComponent)") }
        guard !samples.isEmpty else { throw RecorderError("\(url.lastPathComponent) has no sound to read") }
        return samples
    }
}
