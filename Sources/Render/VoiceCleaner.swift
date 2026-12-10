import AVFoundation

/// Makes a cleaner copy of the voice: less rumble, less room noise between words, steadier level, about -14 LUFS.
/// Same length as the original, so it stays in sync.
package enum VoiceCleaner {
    package static func clean(_ source: URL, to target: URL) throws {
        let input = try AVAudioFile(forReading: source)
        let format = input.processingFormat
        guard input.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(input.length)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        try input.read(into: buffer)
        guard let channel = buffer.floatChannelData?[0] else { throw CocoaError(.fileReadCorruptFile) }
        var x = Array(UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength)))
        process(&x, rate: format.sampleRate)
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: format.sampleRate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(x.count)),
              let data = out.floatChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
        out.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { data.update(from: $0.baseAddress!, count: x.count) }
        let temp = target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".wav")
        do {
            let file = try AVAudioFile(
                forWriting: temp,
                settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: format.sampleRate, AVNumberOfChannelsKey: 1,
                           AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false],
                commonFormat: .pcmFormatFloat32, interleaved: false)
            try file.write(from: out)
        }  // closes the file
        try place(temp, at: target)
    }

    /// Moves a finished `temp` to `target`. When `target` is there already, or another writer put it there first,
    /// that one is the same voice: `temp` is removed and it counts as done.
    package static func place(_ temp: URL, at target: URL) throws {
        let fm = FileManager.default
        do {
            try fm.moveItem(at: temp, to: target)
        } catch {
            try? fm.removeItem(at: temp)
            guard fm.fileExists(atPath: target.path) else { throw error }
        }
    }

    static func process(_ x: inout [Float], rate: Double) {
        guard !x.isEmpty else { return }
        var rumble = Biquad.highPass(80, rate)
        for i in x.indices { x[i] = rumble.run(x[i]) }
        quietRoom(&x, rate)
        compress(&x, rate)
        // Up to -14 LUFS, but never more than 36 dB, so silence stays silent.
        guard let loudness = loudness(x, rate) else { return }
        let gain = Float(pow(10, min(36, -14 - loudness) / 20))
        limit(&x, gain: gain, ceiling: 0.89, rate)
    }

    /// Turns the room down by up to 15 dB when nobody is talking.
    static func quietRoom(_ x: inout [Float], _ rate: Double) {
        let block = max(1, Int(rate / 50))
        let levels = stride(from: 0, to: x.count, by: block).map { i -> Float in
            let end = min(i + block, x.count)
            return sqrt(x[i..<end].reduce(0) { $0 + $1 * $1 } / Float(end - i))
        }
        let sorted = levels.sorted()
        let noise = sorted[sorted.count / 10], speech = sorted[sorted.count * 9 / 10]
        guard speech > noise * 4 else { return }  // no clear difference: leave it alone
        let threshold = sqrt(noise * speech) * 0.7
        let floor: Float = 0.18
        let attack = Float(1 - exp(-1 / (0.005 * rate))), release = Float(1 - exp(-1 / (0.12 * rate)))
        var gain: Float = floor
        for i in x.indices {
            let b = i / block
            // One block ahead, so the start of a word is not lost.
            let level = max(levels[b], b + 1 < levels.count ? levels[b + 1] : 0)
            let wanted = min(1, max(floor, level / max(threshold, 1e-6)))
            gain += (wanted - gain) * (wanted > gain ? attack : release)
            x[i] *= gain
        }
    }

    static func compress(_ x: inout [Float], _ rate: Double, stop: VoiceSound.Stop? = nil) {
        guard let peak = x.map({ abs($0) }).max() else { return }
        compress(&x, rate, peak: peak, stop: stop)
    }

    /// The same, held under a `peak` measured over the whole take (`x` may be only a stretch of it).
    /// With `stop`, it gives up part way once stopped, and what is in `x` is then of no use.
    static func compress(_ x: inout [Float], _ rate: Double, peak: Float, stop: VoiceSound.Stop? = nil) {
        guard peak > 0 else { return }
        let threshold = peak * 0.2
        let attack = Float(1 - exp(-1 / (0.008 * rate))), release = Float(1 - exp(-1 / (0.15 * rate)))
        var level: Float = 0
        for i in x.indices {
            if VoiceSound.halted(stop, i) { return }
            let a = abs(x[i])
            level += (a - level) * (a > level ? attack : release)
            if level > threshold { x[i] *= pow(threshold / level, 0.6) }
        }
    }

    static func limit(_ x: inout [Float], gain: Float, ceiling: Float, _ rate: Double) {
        let release = Float(1 - exp(-1 / (0.08 * rate)))
        let ahead = max(1, Int(rate * 0.003))
        var hold = [Float](repeating: 1, count: x.count)
        for i in x.indices {
            let a = abs(x[i] * gain)
            if a > ceiling {
                for j in max(0, i - ahead)...i { hold[j] = min(hold[j], ceiling / a) }
            }
        }
        var g: Float = 1
        for i in x.indices {
            g = hold[i] < g ? hold[i] : g + (hold[i] - g) * release
            x[i] = min(max(x[i] * gain * g, -ceiling), ceiling)
        }
    }

    /// Integrated loudness, after ITU-R BS.1770. nil when there is nothing to hear.
    static func loudness(_ x: [Float], _ rate: Double) -> Double? {
        var shelf = Biquad.highShelf(1681.97, gain: 4, q: 0.7072, rate), low = Biquad.highPass(38.1, rate, q: 0.5003)
        let block = max(1, Int(rate * 0.1))
        var power: [Double] = []
        var sum = 0.0
        for (i, sample) in x.enumerated() {
            let y = Double(low.run(shelf.run(sample)))
            sum += y * y
            if (i + 1) % block == 0 { power.append(sum / Double(block)); sum = 0 }
        }
        return gated(power)
    }

    /// The power of each 100 ms block of `x` from `blocks.lowerBound` (counted from the start of `x`), as `loudness` reads it.
    /// The filters start `warm` samples early, so a stretch of the take gives what the whole would.
    static func powers(_ x: UnsafeBufferPointer<Float>, blocks: Range<Int>, _ rate: Double) -> [Double] {
        var shelf = Biquad.highShelf(1681.97, gain: 4, q: 0.7072, rate), low = Biquad.highPass(38.1, rate, q: 0.5003)
        let block = max(1, Int(rate * 0.1)), warm = Int(rate * 0.25)
        let start = blocks.lowerBound * block
        for i in max(0, start - warm)..<start { _ = low.run(shelf.run(x[i])) }
        var power = [Double](repeating: 0, count: blocks.count)
        for (k, b) in blocks.enumerated() {
            var sum = 0.0
            for i in (b * block)..<((b + 1) * block) {
                let y = Double(low.run(shelf.run(x[i])))
                sum += y * y
            }
            power[k] = sum / Double(block)
        }
        return power
    }

    /// Integrated loudness from the power of each 100 ms block: the 400 ms windows, then the two gates.
    static func gated(_ power: [Double]) -> Double? {
        guard power.count >= 4 else { return nil }
        let windows = (0...(power.count - 4)).map { power[$0..<$0 + 4].reduce(0, +) / 4 }
        func lufs(_ p: Double) -> Double { -0.691 + 10 * log10(max(p, 1e-12)) }
        let loud = windows.filter { lufs($0) > -70 }
        guard !loud.isEmpty else { return nil }
        let gate = lufs(loud.reduce(0, +) / Double(loud.count)) - 10
        let gated = loud.filter { lufs($0) > gate }
        return lufs(gated.reduce(0, +) / Double(gated.count))
    }

    package struct Biquad {
        var b0, b1, b2, a1, a2: Double
        private var z1 = 0.0, z2 = 0.0

        private init(_ b: (Double, Double, Double), _ a: (Double, Double, Double)) {
            b0 = b.0 / a.0; b1 = b.1 / a.0; b2 = b.2 / a.0
            a1 = a.1 / a.0; a2 = a.2 / a.0
        }

        mutating func run(_ x: Float) -> Float {
            let v = Double(x)
            let y = b0 * v + z1
            z1 = b1 * v - a1 * y + z2
            z2 = b2 * v - a2 * y
            return Float(y)
        }

        static func highPass(_ f: Double, _ rate: Double, q: Double = 0.7071) -> Biquad {
            let w = 2 * Double.pi * f / rate, c = cos(w), alpha = sin(w) / (2 * q)
            return Biquad(((1 + c) / 2, -(1 + c), (1 + c) / 2), (1 + alpha, -2 * c, 1 - alpha))
        }

        static func highShelf(_ f: Double, gain: Double, q: Double, _ rate: Double) -> Biquad {
            let a = pow(10, gain / 40), w = 2 * Double.pi * f / rate, c = cos(w)
            let k = 2 * sqrt(a) * sin(w) / (2 * q)
            return Biquad(
                (a * ((a + 1) + (a - 1) * c + k), -2 * a * ((a - 1) + (a + 1) * c), a * ((a + 1) + (a - 1) * c - k)),
                ((a + 1) - (a - 1) * c + k, 2 * ((a - 1) - (a + 1) * c), (a + 1) - (a - 1) * c - k))
        }
    }
}
