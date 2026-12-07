import AVFoundation
import Document

/// How loud a recording is, a hundred times a second. Speech to text puts the silence before a word into the word. This takes it out again.
struct Loudness {
    static let rate = 100.0
    var levels: [Float]

    init(levels: [Float]) { self.levels = levels }

    init(of wav: URL) throws {
        let file = try AVAudioFile(forReading: wav)
        let step = Int(file.processingFormat.sampleRate / Self.rate)
        levels = []
        guard step > 0, let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: AVAudioFrameCount(step * 1000)) else { return }
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard buffer.frameLength > 0, let channels = buffer.floatChannelData else { break }
            let count = Int(buffer.frameLength)
            for from in stride(from: 0, to: count, by: step) {
                let to = min(from + step, count)
                var loudest: Float = 0
                for c in 0..<Int(buffer.format.channelCount) {
                    var sum: Float = 0
                    for i in from..<to { sum += channels[c][i] * channels[c][i] }
                    loudest = max(loudest, (sum / Float(to - from)).squareRoot())
                }
                levels.append(loudest)
            }
        }
    }

    /// Louder than this is a voice: well above the room, well below the talking.
    var threshold: Float {
        let heard = levels.filter { $0 > 0 }.sorted()  // muted parts are exactly zero
        guard heard.count > 50 else { return .infinity }
        let room = heard[heard.count / 10], talking = heard[heard.count * 98 / 100]
        guard talking > room * 4 else { return .infinity }
        return max(room * 2.5, talking * 0.06)
    }

    func tighten(_ words: [Word]) -> [Word] {
        let threshold = threshold
        guard threshold.isFinite else { return words }
        return words.map { word in
            let from = max(0, Int(word.start * Self.rate)), to = min(levels.count, Int((word.end * Self.rate).rounded(.up)))
            guard to - from > 25 else { return word }
            // Stretches of voice. A short gap is part of the word.
            var bursts: [Range<Int>] = []
            for i in from..<to where levels[i] > threshold {
                if let last = bursts.last, i - last.upperBound < 25 { bursts[bursts.count - 1] = last.lowerBound..<i + 1 } else { bursts.append(i..<i + 1) }
            }
            // The silence comes before the word. A blip is a click, or the next word starting.
            guard let voice = bursts.last(where: { $0.count >= 8 }) ?? bursts.max(by: { $0.count < $1.count }) else { return word }
            var out = word
            out.start = max(word.start, Double(voice.lowerBound) / Self.rate - 0.06)
            out.end = min(word.end, Double(voice.upperBound) / Self.rate + 0.08)
            return out
        }
    }
}
