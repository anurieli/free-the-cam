import Accelerate
import AVFoundation
import Document

/// Speech to text leaves out most ums. They're still in the sound: a voice, at one pitch, where there are no words.
package enum Hums {
    package static func find(in wav: URL, words: [Word]) throws -> [Timeline.Range] {
        let loud = try Loudness(of: wav), threshold = loud.threshold
        guard threshold.isFinite else { return [] }
        let file = try AVAudioFile(forReading: wav), rate = Loudness.rate
        let edges = [0] + words.map(\.end), next = words.map(\.start) + [Double(loud.levels.count) / rate]
        var out: [Timeline.Range] = []
        for (from, to) in zip(edges, next) where to - from >= 0.2 {
            let a = max(0, Int(from * rate)), b = min(loud.levels.count, Int(to * rate))
            guard a < b else { continue }
            var runs: [Range<Int>] = []
            for i in a..<b where loud.levels[i] > threshold {
                if let last = runs.last, i - last.upperBound < 4 { runs[runs.count - 1] = last.lowerBound..<i + 1 } else { runs.append(i..<i + 1) }
            }
            for r in runs where r.count >= 16 && r.count <= 120 {
                // The tail of a word, or the start of one.
                if r.lowerBound - a < 3 && from > 0 || b - r.upperBound < 3 && r.count < 25 { continue }
                let range = Timeline.Range(start: Double(r.lowerBound) / rate, end: Double(r.upperBound) / rate)
                if steady(try samples(file, range)) { out.append(range) }
            }
        }
        return out
    }

    private static func samples(_ file: AVAudioFile, _ r: Timeline.Range) throws -> [Float] {
        let hz = file.processingFormat.sampleRate, count = AVAudioFrameCount((r.end - r.start) * hz)
        guard count > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: count) else { return [] }
        file.framePosition = min(AVAudioFramePosition(r.start * hz), file.length)
        try file.read(into: buffer, frameCount: count)
        guard let data = buffer.floatChannelData else { return [] }
        // About 12000 a second is plenty for a pitch.
        let step = max(1, Int(hz / 12000)), channels = Int(buffer.format.channelCount)
        return stride(from: 0, to: Int(buffer.frameLength) - step + 1, by: step).map { i in
            var sum: Float = 0
            for c in 0..<channels { for j in i..<i + step { sum += data[c][j] } }
            return sum / Float(step * channels)
        }
    }

    /// One pitch, most of the way. Talking goes up and down, and breath has none.
    /// The sums go through Accelerate: done one sample at a time, a test build took ten seconds for forty seconds of sound.
    static func steady(_ s: [Float], rate: Double = 12000) -> Bool {
        let size = Int(rate * 0.04), hop = Int(rate * 0.01), low = Int(rate / 350), high = Int(rate / 70)
        var pitches: [Double] = [], frames = 0
        s.withUnsafeBufferPointer { buffer in
            guard let p = buffer.baseAddress else { return }
            let n = vDSP_Length(size)
            func dot(_ a: Int, _ b: Int) -> Float {
                var out: Float = 0
                vDSP_dotpr(p + a, 1, p + b, 1, &out, n)
                return out
            }
            for at in stride(from: 0, to: s.count - size - high, by: hop) {
                frames += 1
                var best: Float = 0, lag = 0
                let power = dot(at, at)
                guard power > 0 else { continue }
                for l in low...high {
                    let both = dot(at, at + l), other = dot(at + l, at + l)
                    let like = other > 0 ? both / (power * other).squareRoot() : 0
                    // The shortest that fits nearly as well, or it's an octave off.
                    if like > best + 0.03 { best = like; lag = l }
                }
                if best > 0.7 { pitches.append(rate / Double(lag)) }
            }
        }
        guard frames >= 6, Double(pitches.count) >= Double(frames) * 0.7 else { return false }
        let sorted = pitches.sorted(), middle = sorted[sorted.count / 2]
        return Double(pitches.filter { abs($0 / middle - 1) < 0.1 }.count) >= Double(pitches.count) * 0.75
    }
}
