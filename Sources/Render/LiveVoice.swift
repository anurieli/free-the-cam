import AVFoundation
import Darwin
import Document
import MediaToolbox

/// What the editor's playback does to the voice as it plays, so a change to the sound is heard at once:
/// a tone change and a gain on top of the voice that plays while a slider moves (the preview), and the voice made exactly
/// with the sound for stretches of the take, ahead of the playhead, played in place of the voice file until the whole voice is made.
/// Editor playback only: an export never has it.
///
/// The main thread publishes what to do; the audio thread reads it without waiting, and never allocates.
package final class LiveVoice: @unchecked Sendable {
    /// The composition's sample rate for the voice, and so the samples counted here.
    package static let rate = 48000.0

    /// A stretch of the composition's voice: `count` samples from `out` play the recording number `wav` from `source`.
    /// `wav` is -1 for a voice with no mic file of its own, which never gets the sound.
    package struct Segment: Equatable, Sendable {
        package var out: Int, count: Int, wav: Int, source: Int
        package init(out: Int, count: Int, wav: Int, source: Int) {
            self.out = out
            self.count = count
            self.wav = wav
            self.source = source
        }
    }

    /// The voice made exactly with the sound for `samples.count` samples of the recording number `wav`, from `start`.
    package final class Stretch: @unchecked Sendable {
        package let wav: Int, start: Int, samples: [Float]
        /// Where the stretches that follow on from this one without a gap end.
        fileprivate(set) var runEnd = 0
        package var end: Int { start + samples.count }
        package init(wav: Int, start: Int, samples: [Float]) {
            self.wav = wav
            self.start = start
            self.samples = samples
            runEnd = start + samples.count
        }
    }

    /// A tone change and a gain on top of the voice: the gain of each peaking band at `Sound.bands`, and the overall gain, in dB.
    package struct Delta: Equatable, Sendable {
        package var bands: [Double]
        package var gain: Double
        package static let none = Delta(bands: Array(repeating: 0, count: Sound.bands.count), gain: 0)
        package init(bands: [Double], gain: Double) {
            self.bands = bands
            self.gain = gain
        }
    }

    /// What the audio does now. Made once, never changed.
    final class Snapshot {
        let on: Bool
        let segments: [Segment]
        let stretches: [Stretch]
        /// On top of the stretches, and on top of the voice file. nil: nothing.
        let stretchDelta: Delta?, fileDelta: Delta?
        init(on: Bool, segments: [Segment], stretches: [Stretch], stretchDelta: Delta?, fileDelta: Delta?) {
            self.on = on
            self.segments = segments
            self.stretches = stretches
            self.stretchDelta = stretchDelta
            self.fileDelta = fileDelta
        }
    }

    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private var latest = Snapshot(on: false, segments: [], stretches: [], stretchDelta: nil, fileDelta: nil)
    /// Snapshots the audio thread may still be reading, kept for a while after they are replaced, so it never frees one.
    private var kept: [(snapshot: Snapshot, until: Date)] = []
    /// The last published, for tests and for the editor to read back.
    package private(set) var published: (on: Bool, segments: [Segment], stretches: [Stretch], stretchDelta: Delta?, fileDelta: Delta?) = (false, [], [], nil, nil)

    package init() {
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
    }

    deinit {
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    /// Says what the audio does from now on. Main thread only.
    package func publish(on: Bool, segments: [Segment], stretches: [Stretch], stretchDelta: Delta?, fileDelta: Delta?) {
        let sorted = stretches.sorted { ($0.wav, $0.start) < ($1.wav, $1.start) }
        // A run of stretches with no gap is one, for the crossfade.
        var end = 0
        for (i, s) in sorted.enumerated().reversed() {
            let next = i + 1 < sorted.count ? sorted[i + 1] : nil
            end = next.map { $0.wav == s.wav && $0.start <= s.end ? max(s.end, end) : s.end } ?? s.end
            s.runEnd = end
        }
        let new = Snapshot(on: on, segments: Self.joined(segments), stretches: sorted, stretchDelta: stretchDelta, fileDelta: fileDelta)
        os_unfair_lock_lock(lock)
        let old = latest
        latest = new
        os_unfair_lock_unlock(lock)
        let now = Date()
        kept = kept.filter { $0.until > now } + [(old, now.addingTimeInterval(2))]
        published = (on, segments, stretches, stretchDelta, fileDelta)
    }

    /// Next to each other in the composition and in the recording: one segment.
    static func joined(_ segments: [Segment]) -> [Segment] {
        var out: [Segment] = []
        for s in segments.sorted(by: { $0.out < $1.out }) where s.count > 0 {
            if var last = out.last, last.wav == s.wav, last.out + last.count == s.out, last.source + last.count == s.source {
                last.count += s.count
                out[out.count - 1] = last
            } else {
                out.append(s)
            }
        }
        return out
    }

    /// For the audio thread: the newest snapshot, or nil when the main thread holds the lock at this very moment.
    fileprivate func current() -> Snapshot? {
        guard os_unfair_lock_trylock(lock) else { return nil }
        let s = latest
        os_unfair_lock_unlock(lock)
        return s
    }

    // MARK: The preview

    /// The change to put on top of a voice made with `made` so it sounds like `asked`: the difference of their EQs,
    /// and of their loudness. Because a sound always brings the voice to its loudness, the gain also takes back what the
    /// tone change alone would add to it, judged on `tone`. nil: no difference.
    package static func delta(asked: Sound, made: Sound, tone: [Double]?) -> Delta? {
        let tone = tone?.count == Sound.bands.count && tone!.allSatisfy(\.isFinite) ? tone : nil
        let want = zip(VoiceSound.eq(asked, tone: tone), VoiceSound.eq(made, tone: tone)).map { $0 - $1 }
        func loud(_ s: Sound) -> Double { s.loudness.isFinite ? s.loudness : -14 }
        var gain = loud(asked) - loud(made)
        // Loudness weighs the bands as BS.1770 does; the voice there is its tone with the EQ it was made with.
        let weights = Sound.bands.map { kWeight(at: $0) }
        let made = VoiceSound.eq(made, tone: tone)
        let level = Sound.bands.indices.map { (tone?[$0] ?? 0) + made[$0] }
        let before = Sound.bands.indices.reduce(0.0) { $0 + weights[$1] * pow(10, level[$1] / 10) }
        let after = Sound.bands.indices.reduce(0.0) { $0 + weights[$1] * pow(10, (level[$1] + want[$1]) / 10) }
        if before > 0, after > 0 { gain -= min(max(10 * log10(after / before), -12), 12) }
        guard want.contains(where: { abs($0) > 0.01 }) || abs(gain) > 0.01 else { return nil }
        return Delta(bands: solve(want), gain: gain)
    }

    /// The K-weighting's power at `hz`.
    private static func kWeight(at hz: Double) -> Double {
        let shelf = Peak.Coefficients(highShelf: 1681.97, gain: 4, q: 0.7072, rate: rate)
        let low = Peak.Coefficients(highPass: 38.1, q: 0.5003, rate: rate)
        return pow(10, (shelf.db(at: hz, rate: rate) + low.db(at: hz, rate: rate)) / 10)
    }

    /// The peaking bands' gains whose sum is `want` at each band's own frequency.
    static func solve(_ want: [Double]) -> [Double] {
        var g = want
        for _ in 0..<24 {
            let filters = zip(Sound.bands, g).map { Peak.Coefficients(peak: $0, gain: $1, rate: rate) }
            let got = Sound.bands.map { hz in filters.reduce(0.0) { $0 + $1.db(at: hz, rate: rate) } }
            for i in g.indices { g[i] = min(max(g[i] + 0.7 * (want[i] - got[i]), -30), 30) }
        }
        return g
    }

    /// The response of `delta` at `hz`, in dB.
    package static func response(_ delta: Delta, at hz: Double) -> Double {
        zip(Sound.bands, delta.bands).reduce(delta.gain) { $0 + Peak.Coefficients(peak: $1.0, gain: $1.1, rate: rate).db(at: hz, rate: rate) }
    }

    /// One band of the preview: a peaking filter a third of an octave wide (RBJ's cookbook).
    struct Peak {
        static let q = pow(2, 1.0 / 6) / (pow(2, 1.0 / 3) - 1)

        struct Coefficients {
            var b0 = 1.0, b1 = 0.0, b2 = 0.0, a1 = 0.0, a2 = 0.0

            init(peak hz: Double, gain db: Double, rate: Double) {
                let a = pow(10, db / 40), w = 2 * Double.pi * min(hz, rate * 0.45) / rate, alpha = sin(w) / (2 * Peak.q)
                self.init(cos: cos(w), alpha: alpha, a: a)
            }

            init(cos c: Double, alpha: Double, a: Double) {
                let a0 = 1 + alpha / a
                b0 = (1 + alpha * a) / a0
                b1 = -2 * c / a0
                b2 = (1 - alpha * a) / a0
                a1 = -2 * c / a0
                a2 = (1 - alpha / a) / a0
            }

            init(highShelf hz: Double, gain: Double, q: Double, rate: Double) {
                let a = pow(10, gain / 40), w = 2 * Double.pi * hz / rate, c = cos(w), k = 2 * sqrt(a) * sin(w) / (2 * q)
                let a0 = (a + 1) - (a - 1) * c + k
                b0 = a * ((a + 1) + (a - 1) * c + k) / a0
                b1 = -2 * a * ((a - 1) + (a + 1) * c) / a0
                b2 = a * ((a + 1) + (a - 1) * c - k) / a0
                a1 = 2 * ((a - 1) - (a + 1) * c) / a0
                a2 = ((a + 1) - (a - 1) * c - k) / a0
            }

            init(highPass hz: Double, q: Double, rate: Double) {
                let w = 2 * Double.pi * hz / rate, c = cos(w), alpha = sin(w) / (2 * q), a0 = 1 + alpha
                b0 = (1 + c) / 2 / a0
                b1 = -(1 + c) / a0
                b2 = (1 + c) / 2 / a0
                a1 = -2 * c / a0
                a2 = (1 - alpha) / a0
            }

            func db(at hz: Double, rate: Double) -> Double {
                let w = 2 * Double.pi * hz / rate
                let (c1, s1, c2, s2) = (cos(w), sin(w), cos(2 * w), sin(2 * w))
                let nr = b0 + b1 * c1 + b2 * c2, ni = -(b1 * s1 + b2 * s2)
                let dr = 1 + a1 * c1 + a2 * c2, di = -(a1 * s1 + a2 * s2)
                return 10 * log10(max((nr * nr + ni * ni) / max(dr * dr + di * di, 1e-30), 1e-30))
            }
        }
    }

    /// The preview filter: one peaking band for each of `Sound.bands`, and a gain. Its values move toward what is asked by
    /// at most half a dB a millisecond, so nothing clicks. With nothing asked and nothing left to move it is bypassed, and
    /// the voice comes out exactly as it went in. Made once; `run` never allocates.
    package final class Filter {
        static let bands = Sound.bands.count, block = 32
        let rate: Double, channels: Int
        /// Per band: cos(w) and alpha, fixed by the band and the rate.
        private let cosw: UnsafeMutablePointer<Double>, alpha: UnsafeMutablePointer<Double>
        /// Per band: the gain now and the gain asked for, in dB, and the five coefficients.
        private let now: UnsafeMutablePointer<Double>, wanted: UnsafeMutablePointer<Double>, coef: UnsafeMutablePointer<Double>
        /// Per channel and band: x1, x2, y1, y2.
        private let state: UnsafeMutablePointer<Double>
        private var gainNow = 0.0, gainWanted = 0.0
        private var active = false
        /// Blocks since everything came back to 0. The bands ring on a little, so the filter stays in a while longer.
        private var quiet = 0
        private let rest: Int
        /// The most a value moves in one block, in dB.
        private let step: Double

        package init(rate: Double, channels: Int) {
            self.rate = rate
            self.channels = max(1, channels)
            let n = Self.bands
            cosw = .allocate(capacity: n)
            alpha = .allocate(capacity: n)
            now = .allocate(capacity: n)
            wanted = .allocate(capacity: n)
            coef = .allocate(capacity: 5 * n)
            state = .allocate(capacity: 4 * n * self.channels)
            for (i, hz) in Sound.bands.enumerated() {
                let w = 2 * Double.pi * min(hz, rate * 0.45) / rate
                cosw[i] = cos(w)
                alpha[i] = sin(w) / (2 * Peak.q)
            }
            now.initialize(repeating: 0, count: n)
            wanted.initialize(repeating: 0, count: n)
            coef.initialize(repeating: 0, count: 5 * n)
            state.initialize(repeating: 0, count: 4 * n * self.channels)
            step = 0.5 * Double(Self.block) / (rate / 1000)
            rest = Int(0.2 * rate) / Self.block
            for i in 0..<n { setCoefficients(i) }
        }

        deinit {
            cosw.deallocate()
            alpha.deallocate()
            now.deallocate()
            wanted.deallocate()
            coef.deallocate()
            state.deallocate()
        }

        /// What to move toward. nil: nothing.
        package func set(_ delta: Delta?) {
            for i in 0..<Self.bands { wanted[i] = delta.map { i < $0.bands.count && $0.bands[i].isFinite ? $0.bands[i] : 0 } ?? 0 }
            gainWanted = delta.map { $0.gain.isFinite ? $0.gain : 0 } ?? 0
        }

        /// What to have at once, with nothing heard from before: for a lane that starts afresh.
        package func jump(to delta: Delta?) {
            set(delta)
            for i in 0..<Self.bands {
                now[i] = wanted[i]
                setCoefficients(i)
            }
            gainNow = gainWanted
            state.update(repeating: 0, count: 4 * Self.bands * channels)
            active = !settled
            quiet = 0
        }

        private func setCoefficients(_ i: Int) {
            let c = Peak.Coefficients(cos: cosw[i], alpha: alpha[i], a: pow(10, now[i] / 40))
            coef[5 * i] = c.b0
            coef[5 * i + 1] = c.b1
            coef[5 * i + 2] = c.b2
            coef[5 * i + 3] = c.a1
            coef[5 * i + 4] = c.a2
        }

        private var settled: Bool {
            guard gainNow == 0, gainWanted == 0 else { return false }
            for i in 0..<Self.bands where now[i] != 0 || wanted[i] != 0 { return false }
            return true
        }

        /// Filters `frames` samples of each channel in place.
        package func run(_ channel: (Int) -> UnsafeMutablePointer<Float>?, frames: Int) {
            var at = 0
            while at < frames {
                let n = min(Self.block, frames - at)
                if !active, settled { at += n; continue }
                if !active {
                    active = true
                    quiet = 0
                    state.update(repeating: 0, count: 4 * Self.bands * channels)
                }
                // Move each value toward what is asked, by at most `step` in this block.
                for i in 0..<Self.bands where now[i] != wanted[i] {
                    now[i] += min(max(wanted[i] - now[i], -step), step)
                    setCoefficients(i)
                }
                let fromGain = gainNow
                gainNow += min(max(gainWanted - gainNow, -step), step)
                let g0 = pow(10, fromGain / 20), g1 = pow(10, gainNow / 20)
                for ch in 0..<channels {
                    guard let data = channel(ch) else { continue }
                    let st = state + 4 * Self.bands * ch
                    for k in at..<(at + n) {
                        var v = Double(data[k])
                        for i in 0..<Self.bands {
                            let c = coef + 5 * i, s = st + 4 * i
                            let y = c[0] * v + c[1] * s[0] + c[2] * s[1] - c[3] * s[2] - c[4] * s[3]
                            s[1] = s[0]; s[0] = v; s[3] = s[2]; s[2] = y
                            v = y
                        }
                        let t = Double(k - at + 1) / Double(n)
                        data[k] = Float(v * (g0 + (g1 - g0) * t))
                    }
                }
                at += n
                quiet = settled ? quiet + 1 : 0
                if quiet > rest { active = false }
            }
        }
    }

    // MARK: Playing

    /// What one set of stretches plays: the snapshot they came in, how much of them is heard, and their own preview filter.
    /// Two of them let a set that goes fade out while the next fades in.
    fileprivate final class Lane {
        var snap: Unmanaged<Snapshot>?
        /// How much of this lane is heard now, 0 to 1.
        var weight: Float = 0
        var segment = 0, stretch = 0
        /// No stretch covers recording `missWav` from `missFrom` up to `missTo`: no need to look again there.
        var missWav = -2, missFrom = 0, missTo = 0
        let filter: Filter
        /// For each frame of a buffer: this lane's sample, and how much of it is heard.
        let samples: UnsafeMutablePointer<Float>, weights: UnsafeMutablePointer<Float>

        init(rate: Double, capacity: Int) {
            filter = Filter(rate: rate, channels: 1)
            samples = .allocate(capacity: capacity)
            samples.initialize(repeating: 0, count: capacity)
            weights = .allocate(capacity: capacity)
            weights.initialize(repeating: 0, count: capacity)
        }

        deinit {
            samples.deallocate()
            weights.deallocate()
        }

        /// Takes `snap` in place: its stretches are read from now on, and its tone change is moved toward.
        func take(_ snap: Snapshot) {
            self.snap = Unmanaged.passUnretained(snap)
            missWav = -2
            filter.set(snap.on ? snap.stretchDelta : nil)
        }

        /// Starts afresh with `snap`, nothing of it heard yet, its tone change in place at once.
        func start(_ snap: Snapshot) {
            self.snap = Unmanaged.passUnretained(snap)
            weight = 0
            segment = 0
            stretch = 0
            missWav = -2
            filter.jump(to: snap.on ? snap.stretchDelta : nil)
        }

        func drop() {
            snap = nil
            weight = 0
            missWav = -2
        }

        /// The segment of `segments` that plays composition sample `o`, and whether `o` is its first sample.
        func find(_ segments: [Segment], _ o: Int) -> (index: Int, first: Bool) {
            if segment < segments.count, segments[segment].out <= o, o < segments[segment].out + segments[segment].count {
                return (segment, false)
            }
            var lo = 0, hi = segments.count
            while lo < hi {
                let m = (lo + hi) / 2
                if segments[m].out + segments[m].count <= o { lo = m + 1 } else { hi = m }
            }
            segment = lo
            return (lo, lo < segments.count && segments[lo].out == o)
        }

        /// The stretch that has recording `wav`'s sample `src`, or nil.
        func cover(_ wav: Int, _ src: Int, _ stretches: [Stretch]) -> Stretch? {
            guard wav >= 0 else { return nil }
            if wav == missWav, missFrom <= src, src < missTo { return nil }
            if stretch < stretches.count {
                let s = stretches[stretch]
                if s.wav == wav, s.start <= src, src < s.end { return s }
            }
            var next = Int.max
            for i in stretches.indices {
                let s = stretches[i]
                guard s.wav == wav else { continue }
                if s.start <= src, src < s.end { stretch = i; return s }
                if s.start > src { next = min(next, s.start) }
            }
            missWav = wav
            missFrom = src
            missTo = next
            return nil
        }
    }

    /// One tap's own state: the preview filter on the voice file, the two lanes of stretches, and where it is.
    fileprivate final class Player {
        let live: LiveVoice
        var file: Filter?
        var rate = 0.0, channels = 0
        var usable = false
        /// How far a crossfade moves in a sample: 10 ms for all of it.
        var ramp: Float = 1
        var next: Int?
        /// The lane heard now, and the one fading out.
        var lanes: [Lane] = []
        var current = 0
        var capacity = 0
        var cached: Unmanaged<Snapshot>?
        var cachedAt: UInt64 = 0
        var lastRun: UInt64 = 0
        let halfSecond: UInt64

        init(_ live: LiveVoice) {
            self.live = live
            var info = mach_timebase_info_data_t()
            mach_timebase_info(&info)
            halfSecond = UInt64(500_000_000) * UInt64(info.denom) / UInt64(max(info.numer, 1))
        }

        func prepare(_ format: AudioStreamBasicDescription, maxFrames: Int) {
            rate = format.mSampleRate
            channels = Int(format.mChannelsPerFrame)
            let float = format.mFormatFlags & kAudioFormatFlagIsFloat != 0, separate = format.mFormatFlags & kAudioFormatFlagIsNonInterleaved != 0
            usable = format.mFormatID == kAudioFormatLinearPCM && float && separate && format.mBitsPerChannel == 32 && channels > 0
            capacity = max(maxFrames, 1024)
            file = usable ? Filter(rate: rate, channels: channels) : nil
            lanes = usable ? [Lane(rate: rate, capacity: capacity), Lane(rate: rate, capacity: capacity)] : []
            current = 0
            ramp = Float(1 / (0.01 * max(rate, 1)))
        }

        func snapshot() -> Snapshot? {
            if let s = live.current() {
                cached = Unmanaged.passUnretained(s)
                cachedAt = mach_absolute_time()
                return s
            }
            guard let cached, mach_absolute_time() - cachedAt < halfSecond else { return nil }
            return cached.takeUnretainedValue()
        }

        /// Puts the stretches in place of the voice where they cover it, and the preview on top. `start` is the composition's
        /// sample at the first frame, nil when the player did not say.
        func process(_ list: UnsafeMutableAudioBufferListPointer, frames: Int, start: Int?) {
            guard usable, let file, frames > 0, lanes.count == 2 else { return }
            let start = start ?? next
            next = start.map { $0 + frames }
            // After a pause, what was heard before is gone: start afresh. Snapshots are only kept a little while after they go.
            let now = mach_absolute_time()
            if now &- lastRun > 2 * halfSecond { lanes[0].drop(); lanes[1].drop() }
            lastRun = now
            var at = 0
            while at < frames {
                let n = min(capacity, frames - at)
                run(list, offset: at, frames: n, start: start.map { $0 + at }, file)
                at += n
            }
        }

        private func run(_ list: UnsafeMutableAudioBufferListPointer, offset: Int, frames: Int, start: Int?, _ file: Filter) {
            let snap = snapshot()
            guard let start, abs(rate - LiveVoice.rate) < 1, let first = channel(list, 0) else {
                // Nothing to place the stretches by: the voice file only.
                lanes[0].drop()
                lanes[1].drop()
                file.set(nil)
                file.run({ self.channel(list, $0).map { $0 + offset } }, frames: frames)
                return
            }
            if let snap {
                adopt(snap)
                file.set(snap.on ? snap.fileDelta : nil)
            }
            let cur = lanes[current], old = lanes[1 - current]
            // The one fading out first: the one heard now never takes more than it leaves.
            fill(old, heard: false, old: old, first + offset, frames: frames, start: start)
            fill(cur, heard: true, old: old, first + offset, frames: frames, start: start)
            file.run({ self.channel(list, $0).map { $0 + offset } }, frames: frames)
            if old.snap != nil { old.filter.run({ $0 == 0 ? old.samples : nil }, frames: frames) }
            if cur.snap != nil { cur.filter.run({ $0 == 0 ? cur.samples : nil }, frames: frames) }
            for k in 0..<frames {
                let wo = old.weights[k], wc = cur.weights[k]
                guard wo > 0 || wc > 0 else { continue }
                let keep = max(0, 1 - wo - wc), value = old.samples[k] * wo + cur.samples[k] * wc
                for ch in 0..<min(channels, list.count) {
                    guard let data = channel(list, ch) else { continue }
                    data[offset + k] = data[offset + k] * keep + value
                }
            }
            if old.weight == 0 { old.drop() }
        }

        /// What `lane` plays for each frame, and how much of it is heard: the voice file's own sample where it has no stretch.
        private func fill(_ lane: Lane, heard: Bool, old: Lane, _ first: UnsafeMutablePointer<Float>, frames: Int, start: Int) {
            let window = Int(1 / ramp)
            guard let held = lane.snap?.takeUnretainedValue() else {
                for k in 0..<frames { lane.weights[k] = 0; lane.samples[k] = first[k] }
                return
            }
            let segments = held.segments, stretches = held.stretches, on = held.on
            var w = lane.weight
            for k in 0..<frames {
                let o = start + k, raw = first[k]
                let (i, cut) = lane.find(segments, o)
                var found: Stretch?, src = 0, full = false
                if i < segments.count, segments[i].out <= o {
                    let seg = segments[i]
                    src = seg.source + o - seg.out
                    found = lane.cover(seg.wav, src, stretches)
                    // Heard in full only when it goes on 10 ms more, or to the end of the segment (a cut, where the volume fades anyway).
                    if let s = found { full = src + window < s.runEnd || seg.source + seg.count <= s.runEnd }
                }
                lane.samples[k] = found.map { $0.samples[src - $0.start] } ?? raw
                if heard {
                    let target: Float = on && found != nil && full ? 1 : 0
                    if cut {
                        // A new segment after a cut: the volume is down there, so the crossfade jumps.
                        w = on && found != nil ? 1 : 0
                    } else if w < target {
                        // Never more than what the lane fading out leaves.
                        w = min(w + ramp, max(0, 1 - old.weights[k]))
                    } else if w > target {
                        w = max(0, w - ramp)
                    }
                } else {
                    w = cut ? 0 : max(0, w - ramp)
                }
                lane.weights[k] = w
            }
            lane.weight = w
        }

        /// Takes a newer snapshot. Where the stretch heard now is in it too, or nothing is heard from the stretches, in place;
        /// otherwise the lane heard now fades out, still reading its own stretches, while the new one fades in.
        /// One fading out at a time: a third waits the few milliseconds until it is done.
        private func adopt(_ snap: Snapshot) {
            let cur = lanes[current], old = lanes[1 - current]
            guard let held = cur.snap?.takeUnretainedValue() else { return cur.start(snap) }
            if held === snap { return }
            if cur.weight == 0 { return cur.take(snap) }
            if snap.on, cur.stretch < held.stretches.count {
                let heard = held.stretches[cur.stretch]
                if let i = snap.stretches.firstIndex(where: { $0 === heard }) {
                    cur.take(snap)
                    cur.stretch = i
                    return
                }
            }
            guard old.weight == 0 else { return }
            current = 1 - current
            old.start(snap)
        }

        private func channel(_ list: UnsafeMutableAudioBufferListPointer, _ ch: Int) -> UnsafeMutablePointer<Float>? {
            guard ch < list.count else { return nil }
            return list[ch].mData?.assumingMemoryBound(to: Float.self)
        }
    }

    /// For tests: runs `frames` of `channels` through what is published now, as a tap would, starting at composition sample `start`.
    package func play(_ buffers: [[Float]], start: Int?, rate: Double = LiveVoice.rate, state: AnyObject? = nil) -> (out: [[Float]], state: AnyObject) {
        let player = (state as? Player) ?? {
            let p = Player(self)
            let format = AudioStreamBasicDescription(mSampleRate: rate, mFormatID: kAudioFormatLinearPCM,
                                                     mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked | kAudioFormatFlagIsNonInterleaved,
                                                     mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: UInt32(buffers.count),
                                                     mBitsPerChannel: 32, mReserved: 0)
            p.prepare(format, maxFrames: buffers.first?.count ?? 0)
            return p
        }()
        var copies = buffers
        let frames = buffers.first?.count ?? 0
        let list = AudioBufferList.allocate(maximumBuffers: buffers.count)
        defer { free(list.unsafeMutablePointer) }
        var pointers: [UnsafeMutablePointer<Float>] = []
        for (i, b) in copies.enumerated() {
            let p = UnsafeMutablePointer<Float>.allocate(capacity: max(1, b.count))
            p.initialize(from: b, count: b.count)
            pointers.append(p)
            list[i] = AudioBuffer(mNumberChannels: 1, mDataByteSize: UInt32(b.count * 4), mData: p)
        }
        player.process(list, frames: frames, start: start)
        for (i, p) in pointers.enumerated() {
            copies[i] = Array(UnsafeBufferPointer(start: p, count: frames))
            p.deallocate()
        }
        return (copies, player)
    }

    /// A tap for the voice track's audio mix, before its volume (so the fades at the cuts still apply). nil: none could be made.
    package func makeTap() -> MTAudioProcessingTap? {
        var callbacks = MTAudioProcessingTapCallbacks(
            version: kMTAudioProcessingTapCallbacksVersion_0,
            clientInfo: Unmanaged.passRetained(Player(self)).toOpaque(),
            init: { _, info, storage in storage.pointee = info },
            finalize: { tap in Unmanaged<Player>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).release() },
            prepare: { tap, maxFrames, format in
                Unmanaged<Player>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue().prepare(format.pointee, maxFrames: Int(maxFrames))
            },
            unprepare: nil,
            process: { tap, frames, _, buffers, framesOut, flagsOut in
                var range = CMTimeRange()
                guard MTAudioProcessingTapGetSourceAudio(tap, frames, buffers, flagsOut, &range, framesOut) == noErr else { return }
                let player = Unmanaged<Player>.fromOpaque(MTAudioProcessingTapGetStorage(tap)).takeUnretainedValue()
                let start: Int? = range.start.isValid && range.start.isNumeric && range.start.timescale > 0
                    ? Int((Double(range.start.value) * LiveVoice.rate / Double(range.start.timescale)).rounded()) : nil
                player.process(UnsafeMutableAudioBufferListPointer(buffers), frames: Int(framesOut.pointee), start: start)
            })
        var tap: MTAudioProcessingTap?
        guard MTAudioProcessingTapCreate(kCFAllocatorDefault, &callbacks, kMTAudioProcessingTapCreationFlag_PreEffects, &tap) == noErr else {
            Unmanaged<Player>.fromOpaque(callbacks.clientInfo!).release()
            return nil
        }
        return tap
    }

    // MARK: Ahead of the playhead

    /// From composition sample `o`, the first sample, up to `limit`, that no stretch covers.
    package func covered(from o: Int, limit: Int) -> Int {
        let segments = Self.joined(published.segments), stretches = published.stretches
        var at = o
        while at < limit {
            guard let seg = segments.first(where: { $0.out <= at && at < $0.out + $0.count }), seg.wav >= 0 else { return at }
            let src = seg.source + at - seg.out
            guard let s = stretches.first(where: { $0.wav == seg.wav && $0.start <= src && src < $0.end }) else { return at }
            at += min(s.end - src, seg.out + seg.count - at)
        }
        return limit
    }

    /// What a stretch of the composition, `out` for `count` samples, plays from each recording: (wav, source range), joined.
    package static func sources(_ segments: [Segment], out: Int, count: Int) -> [(wav: Int, range: Range<Int>)] {
        var found: [(wav: Int, range: Range<Int>)] = []
        for s in joined(segments) where s.wav >= 0 {
            let a = max(out, s.out), b = min(out + count, s.out + s.count)
            if b > a { found.append((s.wav, (s.source + a - s.out)..<(s.source + b - s.out))) }
        }
        var parts: [(wav: Int, range: Range<Int>)] = []
        for f in found.sorted(by: { ($0.wav, $0.range.lowerBound) < ($1.wav, $1.range.lowerBound) }) {
            if let last = parts.last, last.wav == f.wav, f.range.lowerBound <= last.range.upperBound {
                parts[parts.count - 1].range = last.range.lowerBound..<max(last.range.upperBound, f.range.upperBound)
            } else {
                parts.append(f)
            }
        }
        return parts
    }
}
