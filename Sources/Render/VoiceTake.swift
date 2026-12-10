import Accelerate
import AVFoundation
import Document

/// The voice with a sound, made from what is measured over the whole take, so any stretch of it can be made on its own
/// and come out the same as the whole voice there.
///
/// The chain is `process`'s, in three parts. What no sound changes (the rumble cut, the room gate, the lift to -20 LUFS) is made
/// once for each recording: the `Take`. What only the whole take can tell (its loudness after the compressor, the tone after the
/// EQ that sets the correction, the loudness before the "s" guard and after it, which set the last gain) is measured once for
/// each sound: the `Numbers`. Everything else only looks a few milliseconds around each sample, or settles within a few hundred
/// milliseconds of where it starts, so a stretch started a few seconds early comes out as the whole voice does there.
extension VoiceSound {
    /// Stops a voice being made, from any thread. Checked between the steps and before each piece, so a newer change never waits.
    package final class Stop: @unchecked Sendable {
        private let lock = NSLock()
        private var stopped = false
        package init() {}
        package func stop() {
            lock.lock()
            stopped = true
            lock.unlock()
        }

        package var isStopped: Bool {
            lock.lock()
            defer { lock.unlock() }
            return stopped
        }

        package func check() throws { if isStopped || Task.isCancelled { throw CancellationError() } }
    }

    /// What the sound's steps measured over the whole take.
    struct Numbers {
        var evenness: Double
        /// The EQ.
        var gains: [Double]
        /// The correction, when one was made.
        var fix: [Double]?
        /// The guard on "s" sounds runs.
        var guards = false
        /// The voice's loudness just before the EQ, and just before the guard, as linear levels. nil: nothing to hear.
        var marksUnit: Float?
        var holdUnit: Float?
        /// To the sound's loudness, in dB, before the limiter.
        var gain = 0.0
        var shapes: Bool { gains.contains { $0 != 0 } }
    }

    /// How far before and after a stretch it is made from: the compressor and the limiter settle in a few hundred milliseconds,
    /// the filters reach about 50 ms each way.
    static let lead = 3.0, tail = 0.25

    /// The samples of a recording, all of them: the first channel, at its own rate.
    package static func read(_ url: URL, stop: Stop? = nil) throws -> (samples: [Float], rate: Double) {
        let input = try AVAudioFile(forReading: url)
        let format = input.processingFormat
        // In pieces: one read of the whole file can stop a few hundred frames short, and the copy must be as long as the original.
        let piece: AVAudioFrameCount = 1 << 16
        guard input.length > 0, let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: piece) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        var x: [Float] = []
        x.reserveCapacity(Int(input.length))
        while input.framePosition < input.length {
            try stop?.check()
            try input.read(into: buffer, frameCount: min(piece, AVAudioFrameCount(input.length - input.framePosition)))
            guard buffer.frameLength > 0, let channel = buffer.floatChannelData?[0] else { break }
            x += UnsafeBufferPointer(start: channel, count: Int(buffer.frameLength))
        }
        guard x.count == Int(input.length) else { throw CocoaError(.fileReadCorruptFile) }
        return (x, format.sampleRate)
    }

    /// One recording, read and made ready for any sound: what every sound starts from, and what each sound measured.
    package final class Take: @unchecked Sendable {
        package let rate: Double
        /// After Clean's rumble cut and room gate, brought to -20 LUFS: `process`'s first two steps.
        let base: [Float]
        let lift: Double
        let beforeEven: Double?
        /// The loudest sample of `base`, which sets Clean's compressor.
        let peak: Float
        private let lock = NSLock()
        private var afterEven: [Double: Double?] = [:]
        private var measured: [String: Numbers] = [:]
        /// One measure at a time for each sound: a second asking for the same one waits for the first and uses what it found.
        private var gates: [String: NSLock] = [:]
        /// How many times the whole take was measured, for tests.
        package private(set) var measures = 0

        package var count: Int { base.count }

        package convenience init(reading url: URL, stop: Stop? = nil) throws {
            let (x, rate) = try VoiceSound.read(url, stop: stop)
            try stop?.check()
            self.init(x, rate: rate)
        }

        package init(_ samples: [Float], rate: Double) {
            self.rate = rate
            var x = samples
            if !x.isEmpty {
                var rumble = VoiceCleaner.Biquad.highPass(80, rate)
                for i in x.indices { x[i] = rumble.run(x[i]) }
                VoiceCleaner.quietRoom(&x, rate)
            }
            var lift = 0.0
            if let l = VoiceCleaner.loudness(x, rate) { lift = min(36, -20 - l); VoiceSound.scale(&x, by: lift) }
            self.lift = lift
            beforeEven = VoiceCleaner.loudness(x, rate)
            var top: Float = 0
            if !x.isEmpty { vDSP_maxmgv(x, 1, &top, vDSP_Length(x.count)) }
            peak = top
            base = x
        }

        // MARK: Pieces

        /// The pieces `0..<count` is worked in at once: whole seconds, so whole blocks of the loudness, two for each core.
        private var pieces: [Range<Int>] {
            let second = max(1, Int(rate.rounded()))
            let seconds = max(1, (count / second + 1) / (2 * ProcessInfo.processInfo.activeProcessorCount))
            return stride(from: 0, to: count, by: seconds * second).map { $0..<min($0 + seconds * second, count) }
        }

        /// Runs `body` on every piece at once, into a new array as long as the take.
        private func each(_ stop: Stop, _ body: (Range<Int>) -> [Float]) throws -> [Float] {
            try stop.check()
            var out = [Float](repeating: 0, count: count)
            let parts = pieces
            out.withUnsafeMutableBufferPointer { o in
                let o = o
                DispatchQueue.concurrentPerform(iterations: parts.count) { i in
                    guard !stop.isStopped else { return }
                    let made = body(parts[i])
                    made.withUnsafeBufferPointer { o.baseAddress!.advanced(by: parts[i].lowerBound).update(from: $0.baseAddress!, count: parts[i].count) }
                }
            }
            try stop.check()
            return out
        }

        /// `x[range]` made from a stretch around it, `before` and `after` samples wider where the take has them.
        private func around(_ x: [Float], _ range: Range<Int>, before: Int, after: Int, _ body: (inout [Float]) -> Void) -> [Float] {
            let a = max(0, range.lowerBound - before), b = min(x.count, range.upperBound + after)
            var z = Array(x[a..<b])
            body(&z)
            return Array(z[(range.lowerBound - a)..<(range.upperBound - a)])
        }

        /// Integrated loudness of `x`, as `VoiceCleaner.loudness` measures it, in pieces at once.
        func loudness(_ x: [Float], _ stop: Stop) throws -> Double? {
            try stop.check()
            let block = max(1, Int(rate * 0.1)), blocks = x.count / block
            var power = [Double](repeating: 0, count: blocks)
            let size = max(1, blocks / (2 * ProcessInfo.processInfo.activeProcessorCount) + 1)
            let parts = stride(from: 0, to: blocks, by: size).map { $0..<min($0 + size, blocks) }
            x.withUnsafeBufferPointer { xs in
                power.withUnsafeMutableBufferPointer { p in
                    let p = p
                    DispatchQueue.concurrentPerform(iterations: parts.count) { i in
                        let got = VoiceCleaner.powers(xs, blocks: parts[i], rate)
                        for (k, b) in parts[i].enumerated() { p[b] = got[k] }
                    }
                }
            }
            try stop.check()
            return VoiceCleaner.gated(power)
        }

        /// `x` through the filter `kernel`, in pieces at once.
        private func filtered(_ x: [Float], _ kernel: [Float], _ stop: Stop) throws -> [Float] {
            let reach = kernel.count / 2 + 1
            return try each(stop) { r in around(x, r, before: reach, after: reach) { $0 = VoiceSound.convolve($0, kernel, stop: stop) } }
        }

        // MARK: The steps

        private static func evenness(_ sound: Sound) -> Double { sound.evenness.isFinite ? min(max(sound.evenness, 0), 1) : 0 }

        /// `process`'s step 3, the compressor, on a stretch of `base`.
        private func even(_ z: inout [Float], _ evenness: Double, _ stop: Stop?) {
            if evenness > 0 { VoiceSound.compress(&z, evenness: evenness, rate, stop: stop) } else { VoiceCleaner.compress(&z, rate, peak: peak, stop: stop) }
        }

        /// The whole take after the compressor.
        func evened(_ evenness: Double, _ stop: Stop) throws -> [Float] {
            let lead = Int(rate * VoiceSound.lead)
            return try each(stop) { r in around(base, r, before: lead, after: 0) { even(&$0, evenness, stop) } }
        }

        /// The limiter and the hold on true peaks, `process`'s last step, on a stretch.
        func limit(_ z: inout [Float], _ numbers: Numbers) {
            VoiceCleaner.limit(&z, gain: Float(pow(10, numbers.gain / 20)), ceiling: 0.85, rate)
            VoiceSound.holdTruePeak(&z, ceiling: 0.87, rate)
        }

        /// What the whole take measures with `sound`.
        func measure(_ sound: Sound, tone: [Double]?, _ stop: Stop) throws -> Numbers {
            lock.lock()
            measures += 1
            lock.unlock()
            let evenness = Self.evenness(sound)
            let y = try evened(evenness, stop)
            lock.lock()
            let known = afterEven[evenness]
            lock.unlock()
            let after: Double?
            if let known { after = known } else {
                after = try loudness(y, stop)
                lock.lock()
                afterEven[evenness] = .some(after)
                lock.unlock()
            }
            var numbers = Numbers(evenness: evenness, gains: VoiceSound.eq(sound, tone: tone))
            numbers.marksUnit = after.map { Float(pow(10, $0 / 20)) }
            var level = after
            if numbers.shapes {
                var z = try filtered(y, VoiceSound.kernel(numbers.gains, rate), stop)
                try stop.check()
                // Measured before the guard, so the correction doesn't raise the air to make up for the "s" sounds it held.
                let heard = tone.flatMap { _ in VoiceTone.tone(z, rate: rate) }
                var total = numbers.gains
                if let tone, let heard {
                    let aim = VoiceSound.level(zip(tone, numbers.gains).map(+))
                    let remainder = zip(aim, heard).map { $0 - $1 }
                    let off = Sound.bands.indices.contains { VoiceSound.moved.contains(Sound.bands[$0]) && abs(remainder[$0]) > 1 }
                    let fix = VoiceSound.shape(remainder)
                    if off, fix.contains(where: { $0 != 0 }) {
                        z = try filtered(z, VoiceSound.kernel(fix, rate), stop)
                        numbers.fix = fix
                        total = zip(numbers.gains, fix).map(+)
                    }
                }
                if VoiceSound.raisesHighs(total) {
                    numbers.guards = true
                    numbers.holdUnit = try loudness(z, stop).map { Float(pow(10, $0 / 20)) }
                    if let marksUnit = numbers.marksUnit, let holdUnit = numbers.holdUnit {
                        let pre = y, reach = Int(rate * 1)
                        z = try each(stop) { r in
                            // Each "s" as it was just before the EQ, then the guard; it settles within a second.
                            let a = max(0, r.lowerBound - reach), b = min(count, r.upperBound + reach)
                            let marks = VoiceSound.hissMarks(Array(pre[a..<b]), rate, unit: marksUnit, stop: stop)
                            var w = Array(z[a..<b])
                            VoiceSound.hold(&w, to: marks, rate, unit: holdUnit, stop: stop)
                            return Array(w[(r.lowerBound - a)..<(r.upperBound - a)])
                        }
                    }
                }
                level = try loudness(z, stop)
            }
            // 7. To the sound's loudness. The lift is held to 36 dB over the original, plus what the compressor took off.
            if let level {
                let wanted = (sound.loudness.isFinite ? sound.loudness : -14) - level
                let taken = beforeEven.flatMap { b in after.map { b - $0 } } ?? 0
                numbers.gain = min(wanted, 36 - lift + max(0, taken))
            }
            lock.lock()
            measured[Self.key(sound, tone)] = numbers
            lock.unlock()
            return numbers
        }

        private static func key(_ sound: Sound, _ tone: [Double]?) -> String {
            sound.fingerprint + "-" + (tone.map { Sound(target: $0).fingerprint } ?? "none")
        }

        private static func valid(_ tone: [Double]?) -> [Double]? {
            tone?.count == Sound.bands.count && tone!.allSatisfy(\.isFinite) ? tone : nil
        }

        /// What the whole take measures with `sound`: measured once for each sound, then kept.
        func numbers(_ sound: Sound, tone: [Double]?, stop: Stop) throws -> Numbers {
            let tone = Self.valid(tone)
            let key = Self.key(sound, tone)
            lock.lock()
            if let known = measured[key] { lock.unlock(); return known }
            let gate = gates[key] ?? NSLock()
            gates[key] = gate
            lock.unlock()
            gate.lock()
            defer { gate.unlock() }
            lock.lock()
            let known = measured[key]
            lock.unlock()
            if let known { return known }
            try stop.check()
            return try measure(sound, tone: tone, stop)
        }

        /// Measures the whole take with `sound` now, so its first stretch takes only its own time.
        package func prepare(_ sound: Sound, tone: [Double]?, stop: Stop) throws { _ = try numbers(sound, tone: tone, stop: stop) }

        /// True when the numbers for `sound` are measured already, so a stretch of it takes only its own time.
        package func knows(_ sound: Sound, tone: [Double]?) -> Bool {
            lock.lock()
            defer { lock.unlock() }
            return measured[Self.key(sound, Self.valid(tone))] != nil
        }

        /// The voice with `sound` for `range` of the take, the same as the whole voice there: made from a few seconds before it
        /// and a little after, with the whole take's numbers.
        package func stretch(_ range: Range<Int>, sound: Sound, tone: [Double]?, stop: Stop) throws -> [Float] {
            let range = max(0, range.lowerBound)..<min(count, range.upperBound)
            guard !range.isEmpty else { return [] }
            let numbers = try numbers(sound, tone: tone, stop: stop)
            try stop.check()
            // In a few parts at once, each with its own lead.
            let parts = max(1, min(4, range.count / Int(rate * 2)))
            let size = (range.count + parts - 1) / parts
            let pieces = stride(from: range.lowerBound, to: range.upperBound, by: size).map { $0..<min($0 + size, range.upperBound) }
            var out = [Float](repeating: 0, count: range.count)
            let lead = Int(rate * VoiceSound.lead), tail = Int(rate * VoiceSound.tail)
            out.withUnsafeMutableBufferPointer { o in
                let o = o
                DispatchQueue.concurrentPerform(iterations: pieces.count) { i in
                    let r = pieces[i]
                    let made = around(base, r, before: lead, after: tail) { z in
                        even(&z, numbers.evenness, stop)
                        if numbers.shapes {
                            let marks = numbers.guards ? numbers.marksUnit.flatMap { VoiceSound.hissMarks(z, rate, unit: $0, stop: stop) } : nil
                            VoiceSound.filter(&z, numbers.gains, rate, stop: stop)
                            if let fix = numbers.fix { VoiceSound.filter(&z, fix, rate, stop: stop) }
                            if numbers.guards, let unit = numbers.holdUnit { VoiceSound.hold(&z, to: marks, rate, unit: unit, stop: stop) }
                        }
                        if stop.isStopped { return }
                        limit(&z, numbers)
                    }
                    made.withUnsafeBufferPointer { o.baseAddress!.advanced(by: r.lowerBound - range.lowerBound).update(from: $0.baseAddress!, count: r.count) }
                }
            }
            try stop.check()
            return out
        }
    }

    /// Each recording's `Take`, read the first time a sound needs it, for as long as the editor is open.
    package final class Takes: @unchecked Sendable {
        private let lock = NSLock()
        private var made: [String: Take] = [:]
        private var gates: [String: NSLock] = [:]
        /// Let go for good, when the editor closes: nothing is read or kept after.
        private var closed = false

        package init() {}

        private static func key(_ wav: URL) -> String {
            let bytes = (try? wav.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
            return "\(wav.resolvingSymlinksInPath().path)-\(bytes)"
        }

        /// The take for `wav`, read now if it isn't yet. Two asking at once read it once.
        package func take(_ wav: URL, stop: Stop = Stop()) throws -> Take {
            let key = Self.key(wav)
            lock.lock()
            if closed { lock.unlock(); throw CancellationError() }
            if let known = made[key] { lock.unlock(); return known }
            let gate = gates[key] ?? NSLock()
            gates[key] = gate
            lock.unlock()
            gate.lock()
            defer { gate.unlock() }
            lock.lock()
            if let known = made[key] { lock.unlock(); return known }
            lock.unlock()
            try stop.check()
            let take = try Take(reading: wav, stop: stop)
            lock.lock()
            defer { lock.unlock() }
            // Closed while it was read: it is not kept.
            if closed { throw CancellationError() }
            made[key] = take
            return take
        }

        /// The take for `wav` when it is read already.
        package func known(_ wav: URL) -> Take? {
            lock.lock()
            defer { lock.unlock() }
            return made[Self.key(wav)]
        }

        /// Lets every take go, for good: one being read is not kept, and none is read after.
        package func close() {
            lock.lock()
            made = [:]
            closed = true
            lock.unlock()
        }
    }
}
