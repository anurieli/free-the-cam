import Accelerate
import AVFoundation
import Document

/// Makes a copy of the voice that sounds like a chosen `Sound`: Clean's rumble cut and room gate, a compressor for evenness,
/// an EQ toward the target tone, a guard on "s" sounds, then the loudness and a limiter.
/// Same length as the original and in sync with it, sample for sample.
package enum VoiceSound {
    /// The taps of the EQ filter. Odd, so its delay is a whole number of samples and can be taken back out.
    static let taps = 4095
    /// The bands the EQ may move, and the bands a tone is set by.
    static let moved = 100.0...12500.0, middle = 300.0...3000.0
    /// The "s" band. A window is an "s" when this band carries more than half its power.
    private static let hiss = 4000.0...10000.0

    // MARK: The EQ

    /// The EQ for each band in `Sound.bands`, in dB: the gap from `tone` to the target, smoothed, held to ±6 dB and left at 0
    /// below 100 Hz and above 12.5 kHz, times the strength; then the adjust, held to ±12 dB. Only the adjust without a tone.
    package static func eq(_ sound: Sound, tone: [Double]?) -> [Double] {
        var g = [Double](repeating: 0, count: Sound.bands.count)
        if let tone, tone.count == g.count, sound.hasTone {
            let strength = sound.strength.isFinite ? min(max(sound.strength, 0), 1) : 1
            g = shape(zip(sound.target, tone).map { $0 - $1 }).map { $0 * strength }
        }
        let a = sound.adjust
        let regions: [(ClosedRange<Double>, Double)] = [
            (0...80, a.rumble), (125...250, a.body), (315...500, a.box), (630...1600, a.clarity), (2000...4000, a.presence), (5000...10000, a.air),
        ]
        for (i, f) in Sound.bands.enumerated() {
            for (range, value) in regions where range.contains(f) && value.isFinite { g[i] += value }
            g[i] = min(max(g[i], -12), 12)
        }
        return g
    }

    /// Each band the average of itself and its neighbours (the ends repeat), held to ±6 dB, 0 outside 100 Hz to 12.5 kHz.
    static func shape(_ d: [Double]) -> [Double] {
        let d = d.map { $0.isFinite ? $0 : 0 }
        return d.indices.map { i in
            guard moved.contains(Sound.bands[i]) else { return 0 }
            let smooth = (d[max(i - 1, 0)] + d[i] + d[min(i + 1, d.count - 1)]) / 3
            return min(max(smooth, -6), 6)
        }
    }

    /// A tone set so its 300 Hz to 3 kHz bands average 0, the way `VoiceTone.tone` measures.
    static func level(_ t: [Double]) -> [Double] {
        let mid = Sound.bands.indices.filter { middle.contains(Sound.bands[$0]) }
        let average = mid.map { t[$0] }.reduce(0, +) / Double(mid.count)
        return t.map { $0 - average }
    }

    // MARK: Processing

    /// Makes the voice with `sound` from the recording `source` into `target`.
    /// `stop` ends it at once, from any thread, and nothing is left behind: a newer change never waits for an older one.
    package static func render(_ source: URL, to target: URL, sound: Sound, tone: [Double]?, stop: Stop = Stop()) throws {
        try stop.check()
        var (x, rate) = try read(source, stop: stop)
        try stop.check()
        process(&x, rate: rate, sound: sound, tone: tone, stop: stop)
        try stop.check()
        guard let mono = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: rate, channels: 1, interleaved: false),
              let out = AVAudioPCMBuffer(pcmFormat: mono, frameCapacity: AVAudioFrameCount(x.count)),
              let data = out.floatChannelData?[0] else { throw CocoaError(.fileWriteUnknown) }
        out.frameLength = AVAudioFrameCount(x.count)
        x.withUnsafeBufferPointer { data.update(from: $0.baseAddress!, count: x.count) }
        let temp = target.deletingLastPathComponent().appendingPathComponent(UUID().uuidString + ".wav")
        do {
            // The pool lets the file go, which closes it and writes its last frames, before it is moved.
            try autoreleasepool {
                let file = try AVAudioFile(
                    forWriting: temp,
                    settings: [AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: rate, AVNumberOfChannelsKey: 1,
                               AVLinearPCMBitDepthKey: 24, AVLinearPCMIsFloatKey: false],
                    commonFormat: .pcmFormatFloat32, interleaved: false)
                try file.write(from: out)
            }
            try stop.check()  // a newer change came while it was written: it is not put in place
            try VoiceCleaner.place(temp, at: target)
        } catch {
            // Nothing half-made is left behind.
            try? FileManager.default.removeItem(at: temp)
            throw error
        }
    }

    /// `tone` is the take's own tone, as `VoiceTone.tone` measured it on the original.
    /// With `stop`, it gives up between its steps once stopped, and what is in `x` is then of no use.
    static func process(_ x: inout [Float], rate: Double, sound: Sound, tone: [Double]?, stop: Stop? = nil) {
        guard !x.isEmpty else { return }
        func stopped() -> Bool { stop?.isStopped == true || Task.isCancelled }
        let tone = tone?.count == Sound.bands.count && tone!.allSatisfy(\.isFinite) ? tone : nil

        // 1. Clean's rumble cut and room gate, so the compressor can't bring the room up.
        var rumble = VoiceCleaner.Biquad.highPass(80, rate)
        for i in x.indices { x[i] = rumble.run(x[i]) }
        VoiceCleaner.quietRoom(&x, rate)
        if stopped() { return }

        // 2. To -20 LUFS, but never more than 36 dB, as Clean does.
        var lift = 0.0
        if let l = VoiceCleaner.loudness(x, rate) { lift = min(36, -20 - l); scale(&x, by: lift) }
        let beforeEven = VoiceCleaner.loudness(x, rate)

        // 3. Evenness.
        let evenness = sound.evenness.isFinite ? min(max(sound.evenness, 0), 1) : 0
        if stopped() { return }
        if evenness > 0 { compress(&x, evenness: evenness, rate, stop: stop) } else { VoiceCleaner.compress(&x, rate, stop: stop) }
        let afterEven = VoiceCleaner.loudness(x, rate)
        if stopped() { return }

        // 4 to 6. The EQ, the guard on "s" sounds, then one correction.
        let gains = eq(sound, tone: tone)
        if gains.contains(where: { $0 != 0 }) {
            // Each "s" as it is just before the EQ: the guard holds it to that.
            let marks = hissMarks(x, rate, stop: stop)
            if stopped() { return }
            filter(&x, gains, rate, stop: stop)
            if stopped() { return }
            // Measured before the guard, so the correction doesn't raise the air to make up for the "s" sounds it held.
            let measured = tone.flatMap { _ in VoiceTone.tone(x, rate: rate) }
            var total = gains
            if let tone, let measured {
                let aim = level(zip(tone, gains).map(+))
                let remainder = zip(aim, measured).map { $0 - $1 }
                let off = Sound.bands.indices.contains { moved.contains(Sound.bands[$0]) && abs(remainder[$0]) > 1 }
                let fix = shape(remainder)
                if off, fix.contains(where: { $0 != 0 }) {
                    filter(&x, fix, rate, stop: stop)
                    if stopped() { return }
                    total = zip(gains, fix).map(+)
                }
            }
            if raisesHighs(total) { hold(&x, to: marks, rate, stop: stop) }
        }
        if stopped() { return }

        // 7. To the sound's loudness, then a limiter with a true peak under -1 dBTP.
        // The lift is held to 36 dB over the original, plus what the compressor took off, so silence stays silent.
        var gain = 0.0
        if let l = VoiceCleaner.loudness(x, rate) {
            let wanted = (sound.loudness.isFinite ? sound.loudness : -14) - l
            let taken = beforeEven.flatMap { b in afterEven.map { b - $0 } } ?? 0
            gain = min(wanted, 36 - lift + max(0, taken))
        }
        VoiceCleaner.limit(&x, gain: Float(pow(10, gain / 20)), ceiling: 0.85, rate)
        holdTruePeak(&x, ceiling: 0.87, rate)
    }

    /// Brings any peak between samples under `ceiling` (0.87 is -1.2 dBTP), read four times over with a windowed sinc.
    /// The limiter only sees the samples, and a peak between two of them can be up to about 1 dB higher.
    /// Where there is one, the gain dips over a few milliseconds, by a fraction of a dB; elsewhere nothing changes.
    static func holdTruePeak(_ x: inout [Float], ceiling: Float, _ rate: Double) {
        let reach = 24, ramp = max(1, Int(rate * 0.001))
        let phases: [[Float]] = [0.25, 0.5, 0.75].map { d in
            (-reach + 1...reach).map { k in
                let u = Double(k) - d
                return Float(sin(Double.pi * u) / (Double.pi * u) * (0.5 + 0.5 * cos(Double.pi * u / Double(reach))))
            }
        }
        for _ in 0..<4 {
            var wanted: [Float]?
            for i in reach..<max(reach, x.count - reach) where max(abs(x[i]), abs(x[i + 1])) > ceiling / 2 {
                var top = max(abs(x[i]), abs(x[i + 1]))
                for p in phases {
                    var v: Float = 0
                    for j in p.indices { v += p[j] * x[i - reach + 1 + j] }
                    top = max(top, abs(v))
                }
                guard top > ceiling else { continue }
                if wanted == nil { wanted = [Float](repeating: 1, count: x.count) }
                wanted![i] = min(wanted![i], ceiling / top)
                wanted![i + 1] = min(wanted![i + 1], ceiling / top)
            }
            guard let wanted else { return }
            // Every sample the interpolation reads gets at most that gain; it comes back over about 50 ms.
            var g = minimum(wanted, radius: reach + ramp)
            let release = Float(1 - exp(-1 / (0.05 * rate)))
            var level: Float = 1
            for i in g.indices { level = g[i] < level ? g[i] : level + (g[i] - level) * release; g[i] = level }
            g = average(g, radius: ramp)
            vDSP_vmul(x, 1, g, 1, &x, 1, vDSP_Length(x.count))
        }
    }

    /// For the long loops: once every 16384 samples, whether `stop` was stopped. Changes nothing in what they make.
    @inline(__always) static func halted(_ stop: Stop?, _ i: Int) -> Bool { i & 0x3FFF == 0 && stop?.isStopped == true }

    static func scale(_ x: inout [Float], by db: Double) {
        var g = Float(pow(10, db / 20))
        vDSP_vsmul(x, 1, &g, &x, 1, vDSP_Length(x.count))
    }

    /// True when any band from 2 kHz up is raised by more than 0.5 dB: presence or air, which can make "s" sounds harsh.
    static func raisesHighs(_ gains: [Double]) -> Bool {
        Sound.bands.indices.contains { Sound.bands[$0] >= 2000 && gains[$0] > 0.5 }
    }

    /// The compressor for evenness above 0: threshold -20 - 6 × evenness dBFS, ratio 2.5 + 1.5 × evenness, 5 ms attack,
    /// 120 ms release, a 4 dB soft knee, on the RMS level. No make-up gain: the loudness step after it sets the level.
    /// With `stop`, it gives up part way once stopped, and what is in `x` is then of no use.
    static func compress(_ x: inout [Float], evenness: Double, _ rate: Double, stop: Stop? = nil) {
        let threshold = -20 - 6 * evenness, ratio = 2.5 + 1.5 * evenness, knee = 4.0
        let attack = 1 - exp(-1 / (0.005 * rate)), release = 1 - exp(-1 / (0.12 * rate))
        let slope = 1 / ratio - 1
        var power = 0.0
        for i in x.indices {
            if halted(stop, i) { return }
            let p = Double(x[i]) * Double(x[i])
            power += (p - power) * (p > power ? attack : release)
            let over = 10 * log10(max(power, 1e-20)) - threshold
            let cut: Double
            if 2 * over <= -knee { cut = 0 }
            else if 2 * over < knee { cut = slope * (over + knee / 2) * (over + knee / 2) / (2 * knee) }
            else { cut = slope * over }
            if cut < 0 { x[i] *= Float(pow(10, cut / 20)) }
        }
    }

    // MARK: The guard on "s" sounds

    /// The 4 to 10 kHz band, by a linear-phase filter with its delay taken out, so `x - band` is the rest exactly.
    private static func hissBand(_ x: [Float], _ rate: Double, stop: Stop? = nil) -> [Float] {
        convolve(x, design(taps: 255, rate: rate) { hiss.contains($0) ? 1 : 0 }, stop: stop)
    }

    /// The level of each 10 ms window of `band`, centred on each sample.
    private static func levels(_ band: [Float], _ rate: Double) -> (rms: [Float], half: Int) {
        let half = max(1, Int(rate * 0.005)), n = band.count
        var sum = [Double](repeating: 0, count: n + 1)
        for i in 0..<n { sum[i + 1] = sum[i] + Double(band[i]) * Double(band[i]) }
        let rms = (0..<n).map { i -> Float in
            let lo = max(0, i - half), hi = min(n, i + half)
            return Float((max(0, sum[hi] - sum[lo]) / Double(2 * half)).squareRoot())
        }
        return (rms, half)
    }

    /// For each sample in a 10 ms window that is an "s" (the 4 to 10 kHz band carries more than half the power), that window's
    /// band level over the voice's loudness; infinity elsewhere. Nil when there is nothing to hear or no "s" at all.
    private static func hissMarks(_ x: [Float], _ rate: Double, stop: Stop?) -> [Float]? {
        guard let loudness = VoiceCleaner.loudness(x, rate) else { return nil }
        return hissMarks(x, rate, unit: Float(pow(10, loudness / 20)), stop: stop)
    }

    /// The same, over the voice's loudness given as `unit` (the whole take's, when `x` is only a stretch of it).
    static func hissMarks(_ x: [Float], _ rate: Double, unit: Float, stop: Stop? = nil) -> [Float]? {
        let band = levels(hissBand(x, rate, stop: stop), rate).rms, all = levels(x, rate).rms
        var found = false
        let marks = band.indices.map { i -> Float in
            guard band[i] > 0, band[i] * band[i] > 0.5 * all[i] * all[i] else { return .infinity }
            found = true
            return band[i] / unit
        }
        return found ? marks : nil
    }

    /// Turns the "s" band down in each "s" whose 10 ms level, over the voice's loudness, would go past its own level before the EQ.
    /// Air between the "s" sounds is left as the EQ made it.
    private static func hold(_ x: inout [Float], to marks: [Float]?, _ rate: Double, stop: Stop?) {
        guard let marks, marks.count == x.count, let loudness = VoiceCleaner.loudness(x, rate) else { return }
        hold(&x, to: marks, rate, unit: Float(pow(10, loudness / 20)), stop: stop)
    }

    /// The same, over the voice's loudness given as `unit`.
    static func hold(_ x: inout [Float], to marks: [Float]?, _ rate: Double, unit: Float, stop: Stop? = nil) {
        guard let marks, marks.count == x.count else { return }
        let band = hissBand(x, rate, stop: stop)
        if stop?.isStopped == true { return }
        let (rms, half) = levels(band, rate)
        var over = false
        let wanted = rms.indices.map { i -> Float in
            let ceiling = marks[i] * unit
            guard rms[i] > ceiling else { return 1 }
            over = true
            return ceiling / rms[i]
        }
        guard over else { return }
        // Every sample in a window gets at most that window's gain, so no window goes over. The gain falls over 5 ms
        // ahead of an "s" and comes back over about 40 ms, smooth enough not to be heard as a click.
        let ramp = half
        var g = minimum(wanted, radius: half + ramp)
        let release = Float(1 - exp(-1 / (0.04 * rate)))
        var level: Float = 1
        for i in g.indices { level = g[i] < level ? g[i] : level + (g[i] - level) * release; g[i] = level }
        g = average(g, radius: ramp)
        for i in x.indices { x[i] += (g[i] - 1) * band[i] }
    }

    /// The smallest value within `radius` of each sample, in one pass (van Herk and Gil-Werman). Beyond the ends counts as 1.
    static func minimum(_ r: [Float], radius: Int) -> [Float] {
        let w = 2 * radius + 1
        let padded = [Float](repeating: 1, count: radius) + r + [Float](repeating: 1, count: radius + w)
        var before = padded, after = padded
        for i in padded.indices where i % w != 0 { before[i] = min(before[i - 1], padded[i]) }
        for i in stride(from: padded.count - 2, through: 0, by: -1) where (i + 1) % w != 0 { after[i] = min(after[i + 1], padded[i]) }
        return r.indices.map { min(after[$0], before[$0 + w - 1]) }
    }

    /// The average within `radius` of each sample, over what there is at the ends.
    static func average(_ g: [Float], radius: Int) -> [Float] {
        var sum = [Double](repeating: 0, count: g.count + 1)
        for i in g.indices { sum[i + 1] = sum[i] + Double(g[i]) }
        return g.indices.map { i in
            let lo = max(0, i - radius), hi = min(g.count, i + radius + 1)
            return Float((sum[hi] - sum[lo]) / Double(hi - lo))
        }
    }

    // MARK: Filtering

    /// Runs `x` through the EQ for `gains` (dB for each band in `Sound.bands`, read on a log-frequency axis, held past the ends).
    static func filter(_ x: inout [Float], _ gains: [Double], _ rate: Double, stop: Stop? = nil) {
        x = convolve(x, kernel(gains, rate), stop: stop)
    }

    /// The EQ's filter for `gains`.
    static func kernel(_ gains: [Double], _ rate: Double) -> [Float] {
        let logs = Sound.bands.map { log2($0) }
        return design(taps: taps, rate: rate) { hz in
            let l = log2(max(hz, 1))
            let db: Double
            if l <= logs[0] { db = gains[0] }
            else if l >= logs[logs.count - 1] { db = gains[gains.count - 1] }
            else {
                let i = logs.lastIndex { $0 <= l }!
                let t = (l - logs[i]) / (logs[i + 1] - logs[i])
                db = gains[i] + (gains[i + 1] - gains[i]) * t
            }
            return pow(10, db / 20)
        }
    }

    /// A linear-phase filter of `taps` (odd) taps whose gain at each frequency is `gain(hz)`: the response sampled on a fine
    /// grid, turned into its impulse, and windowed (Hann).
    static func design(taps: Int, rate: Double, _ gain: (Double) -> Double) -> [Float] {
        var m = 1
        while m < 2 * taps { m *= 2 }
        let half = taps / 2, bins = m / 2
        let amp = (0...bins).map { gain(Double($0) * rate / Double(m)) }
        let inner = Array(amp[1..<bins])
        var h = [Float](repeating: 0, count: taps)
        var angles = [Double](repeating: 0, count: bins - 1), cosines = angles
        for n in 0...half {
            // h[n] = (A0 + A(m/2) (-1)^n + 2 sum A(k) cos(2 pi k n / m)) / m
            var start = 2 * Double.pi * Double(n) / Double(m), step = start
            vDSP_vrampD(&start, &step, &angles, 1, vDSP_Length(bins - 1))
            var count = Int32(bins - 1)
            vvcos(&cosines, angles, &count)
            var sum = 0.0
            vDSP_dotprD(inner, 1, cosines, 1, &sum, vDSP_Length(bins - 1))
            let value = (amp[0] + amp[bins] * (n % 2 == 0 ? 1 : -1) + 2 * sum) / Double(m)
            let window = 0.5 + 0.5 * cos(Double.pi * Double(n) / Double(half + 1))
            h[half + n] = Float(value * window)
            h[half - n] = h[half + n]
        }
        return h
    }

    /// `x` through a linear-phase `kernel` of odd length, by FFT overlap-add, with the kernel's delay taken back out:
    /// the same length as `x` and in sync with it.
    /// With `stop`, it gives up between blocks once stopped, and what it gives back is then of no use.
    static func convolve(_ x: [Float], _ kernel: [Float], stop: Stop? = nil) -> [Float] {
        let k = kernel.count, delay = k / 2
        var log2n = 13
        while (1 << log2n) < 4 * k { log2n += 1 }
        let n = 1 << log2n, half = n / 2, step = n - k + 1
        guard !x.isEmpty, let setup = vDSP_create_fftsetup(vDSP_Length(log2n), FFTRadix(kFFTRadix2)) else { return x }
        defer { vDSP_destroy_fftsetup(setup) }

        var kr = [Float](repeating: 0, count: half), ki = kr
        var block = [Float](repeating: 0, count: n)
        func forward(_ re: inout [Float], _ im: inout [Float]) {
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    var split = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                    block.withUnsafeBufferPointer { b in
                        b.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ctoz($0, 2, &split, 1, vDSP_Length(half)) }
                    }
                    vDSP_fft_zrip(setup, &split, 1, vDSP_Length(log2n), FFTDirection(kFFTDirection_Forward))
                }
            }
        }
        block.replaceSubrange(0..<k, with: kernel)
        forward(&kr, &ki)
        // Forward then inverse gives 2n times; the product of two forward transforms another 2.
        let scale = 1 / Float(4 * n)

        var out = [Float](repeating: 0, count: x.count + n)
        var re = [Float](repeating: 0, count: half), im = re
        for start in stride(from: 0, to: x.count, by: step) {
            if stop?.isStopped == true { return x }
            let end = min(start + step, x.count)
            for i in 0..<n { block[i] = 0 }
            x.withUnsafeBufferPointer { xs in block.withUnsafeMutableBufferPointer { $0.baseAddress!.update(from: xs.baseAddress! + start, count: end - start) } }
            forward(&re, &im)
            re.withUnsafeMutableBufferPointer { r in
                im.withUnsafeMutableBufferPointer { i in
                    kr.withUnsafeMutableBufferPointer { a in
                        ki.withUnsafeMutableBufferPointer { b in
                            // DC and Nyquist are packed in the first pair; the rest are complex.
                            let dc = r[0] * a[0], nyquist = i[0] * b[0]
                            var s = DSPSplitComplex(realp: r.baseAddress!, imagp: i.baseAddress!)
                            var f = DSPSplitComplex(realp: a.baseAddress!, imagp: b.baseAddress!)
                            vDSP_zvmul(&s, 1, &f, 1, &s, 1, vDSP_Length(half), 1)
                            r[0] = dc; i[0] = nyquist
                            vDSP_fft_zrip(setup, &s, 1, vDSP_Length(log2n), FFTDirection(kFFTDirection_Inverse))
                            block.withUnsafeMutableBufferPointer { b in
                                b.baseAddress!.withMemoryRebound(to: DSPComplex.self, capacity: half) { vDSP_ztoc(&s, 1, $0, 2, vDSP_Length(half)) }
                            }
                        }
                    }
                }
            }
            out.withUnsafeMutableBufferPointer { o in
                block.withUnsafeBufferPointer { b in
                    var sc = scale
                    vDSP_vsma(b.baseAddress!, 1, &sc, o.baseAddress! + start, 1, o.baseAddress! + start, 1, vDSP_Length(n))
                }
            }
        }
        return Array(out[delay..<(delay + x.count)])
    }
}
