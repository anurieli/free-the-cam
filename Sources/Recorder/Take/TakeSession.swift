import Foundation

/// How Scrap finds the start of the sentence, in seconds.
struct ScrapRule: Equatable {
    /// How far back to look for a pause in speech.
    var window = 30.0
    /// How much to cut when there is none.
    var fallback = 10.0
    /// The shortest silence that counts.
    var gap = 0.5
}

/// A mark that can be adjusted: a finished one, or the cut that is still open.
enum MarkRef: Equatable { case mark(Int), open }

/// The part of a mark being moved.
enum MarkPart { case start, end, whole }

/// The take in progress: pauses, mutes, marks and script lines. Pure model, no clock of its own.
/// Every `at` / `now` is file-timeline seconds. Use from one thread.
final class TakeSession {
    /// Recording facts. Best guess while recording, replaced by the engine's measurements at the end.
    struct Info: Equatable {
        var startedAt: Date
        var movieFile: String, wavFile: String
        var width: Int, height: Int
        var fps: Double
        var codec: String
        var droppedFrames: Int
        var camera: String, mic: String
        var sampleRate: Int
    }

    static let silenceDB: Float = -45
    /// A gap followed by less sound than this is still "now": the click of the X key is not a sentence.
    static let minSpeech = 0.2

    var info: Info
    let script: Take.Script?
    private(set) var marks: [Mark] = []
    private(set) var lineTimes: [Take.LineTime] = []
    private(set) var cutIn: Double?

    private var segments: [Take.Segment] = []
    private var segmentStart: Double?
    private var segmentFirstLine: Int?
    private var mutes: [Take.Span] = []
    private var muteStart: Double?
    private var currentLine: Int?
    private var marksWhenCutOpened = 0
    private var levels: [(t: Double, db: Float)] = []

    init(info: Info, script: Take.Script?, line: Int = 0, muted: Bool = false) {
        self.info = info
        self.script = script
        currentLine = script == nil ? nil : line
        segmentStart = 0
        segmentFirstLine = currentLine
        if let currentLine { lineTimes.append(.init(line: currentLine, at: 0)) }
        if muted { muteStart = 0 }
    }

    // MARK: Transport

    func pause(at t: Double) {
        guard let start = segmentStart else { return }
        if t > start {
            segments.append(.init(start: start, end: t, firstLine: segmentFirstLine, lastLine: currentLine))
        }
        segmentStart = nil
    }

    func resume(at t: Double) {
        guard segmentStart == nil else { return }
        segmentStart = t
        segmentFirstLine = currentLine
        // Lines stepped through while paused were not said; only the one we resume on is.
        if let currentLine, lineTimes.last?.line != currentLine {
            lineTimes.append(.init(line: currentLine, at: t))
        }
    }

    func setMuted(_ muted: Bool, at t: Double) {
        if muted {
            if muteStart == nil { muteStart = t }
        } else if let start = muteStart {
            if t > start { mutes.append(.init(start: start, end: t)) }
            muteStart = nil
        }
    }

    // MARK: Script

    /// The prompter moved. Moves while paused only change which line the next segment starts on.
    func moved(to line: Int, at t: Double) {
        guard script != nil else { return }
        currentLine = line
        if segmentStart != nil { lineTimes.append(.init(line: line, at: t)) }
    }

    // MARK: Marks

    /// Mic level, fed only while the take is rolling.
    func addLevel(_ rmsDB: Float, at t: Double) {
        levels.append((t, rmsDB))
        if levels.count > 6000 { levels.removeFirst(3000) }  // 3000 left is about 150 s
    }

    @discardableResult
    func scrap(at now: Double, rule: ScrapRule = .init()) -> Bool {
        addCut(from: sentenceStart(before: now, rule), to: now, .scrap)
    }

    /// Pressing In again moves the in point.
    func markIn(at t: Double) {
        cutIn = t
        marksWhenCutOpened = marks.count
    }

    @discardableResult
    func markOut(at t: Double) -> Bool {
        guard let start = cutIn else { return false }
        cutIn = nil
        return addCut(from: start, to: t, .manual)
    }

    /// Going back to say `target` again: cuts everything since it was first said.
    @discardableResult
    func retake(from line: Int, to target: Int, at now: Double) -> Bool {
        guard target < line, let first = lineTimes.first(where: { $0.line == target }) else { return false }
        return addCut(from: first.at, to: now, .retake, lines: [target, line])
    }

    func keeper(at t: Double) { marks.append(.keeper(at: t)) }

    /// Everything undo can change.
    struct Marks: Equatable { var marks: [Mark], cutIn: Double?, count: Int }

    var saved: Marks {
        get { .init(marks: marks, cutIn: cutIn, count: marksWhenCutOpened) }
        set { marks = newValue.marks; cutIn = newValue.cutIn; marksWhenCutOpened = newValue.count }
    }

    /// Removes the latest mark, or cancels an open In if that came last.
    @discardableResult
    func undo() -> Bool {
        if cutIn != nil, marks.count <= marksWhenCutOpened {
            cutIn = nil
            return true
        }
        return marks.popLast() != nil
    }

    // MARK: Adjusting marks

    static let shortestCut = 0.1

    /// nil when there is no such mark. A star starts and ends at the same time.
    func span(of ref: MarkRef, now: Double) -> ClosedRange<Double>? {
        switch ref {
        case .open:
            return cutIn.map { $0...max($0, now) }
        case let .mark(i):
            guard marks.indices.contains(i) else { return nil }
            switch marks[i] {
            case let .cut(start, end, _, _): return start...max(start, end)
            case let .keeper(at): return at...at
            }
        }
    }

    /// Moves part of a mark to `time`. For `.whole` that is where it starts; its length stays the same.
    func move(_ ref: MarkRef, _ part: MarkPart, to time: Double, now: Double) {
        guard let span = span(of: ref, now: now) else { return }
        switch ref {
        case .open:
            if part != .end { cutIn = min(max(time, 0), now) }
        case let .mark(i):
            switch marks[i] {
            case .keeper:
                marks[i] = .keeper(at: min(max(time, 0), now))
            case let .cut(_, _, reason, lines):
                var start = span.lowerBound, end = span.upperBound
                switch part {
                case .start: start = max(0, min(time, end - Self.shortestCut))
                case .end: end = max(start + Self.shortestCut, min(time, now))
                case .whole:
                    let length = end - start
                    start = max(0, min(time, now - length))
                    end = start + length
                }
                marks[i] = .cut(start: start, end: end, reason: reason, lines: lines)
            }
        }
    }

    /// What is under the pointer. The selected mark wins, then the newest.
    func hit(at time: Double, tolerance: Double, selected: MarkRef?, now: Double) -> (ref: MarkRef, part: MarkPart)? {
        var refs: [MarkRef] = marks.indices.reversed().map { .mark($0) }
        refs.insert(.open, at: 0)
        if let selected { refs.insert(selected, at: 0) }
        for ref in refs {
            guard let span = span(of: ref, now: now),
                  time >= span.lowerBound - tolerance, time <= span.upperBound + tolerance else { continue }
            if span.upperBound - span.lowerBound < tolerance * 3 { return (ref, .whole) }
            if abs(time - span.lowerBound) <= tolerance { return (ref, .start) }
            if abs(time - span.upperBound) <= tolerance { return (ref, .end) }
            return (ref, .whole)
        }
        return nil
    }

    private func addCut(from start: Double, to end: Double, _ reason: Mark.Reason, lines: [Int]? = nil) -> Bool {
        guard end > start else { return false }
        marks.append(.cut(start: start, end: end, reason: reason, lines: lines))
        return true
    }

    /// End of the last finished silence, walking back from now.
    private func sentenceStart(before now: Double, _ rule: ScrapRule) -> Double {
        var i = levels.count - 1
        var next = now  // time of the sample after i
        var sound = 0.0  // seconds of sound since i
        while i >= 0, levels[i].t >= now - rule.window {
            if levels[i].db >= Self.silenceDB {
                sound += max(0, next - levels[i].t)
                next = levels[i].t
                i -= 1
                continue
            }
            var j = i
            while j > 0, levels[j - 1].db < Self.silenceDB { j -= 1 }
            if next - levels[j].t >= rule.gap - 1e-6, sound >= Self.minSpeech - 1e-6 { return levels[i].t }
            next = levels[j].t
            i = j - 1
        }
        return max(0, now - rule.fallback)
    }

    // MARK: Record

    /// The take as it stands at `now`, with everything still open closed there. Does not change the session.
    func take(at now: Double) -> Take {
        func r(_ t: Double) -> Double {  // whole milliseconds inside the file
            t.isFinite ? (min(max(t, 0), now) * 1000).rounded() / 1000 : 0
        }
        var segs = segments
        if let start = segmentStart {
            segs.append(.init(start: start, end: now, firstLine: segmentFirstLine, lastLine: currentLine))
        }
        var quiet = mutes
        if let start = muteStart { quiet.append(.init(start: start, end: now)) }
        var all = marks
        if let start = cutIn { all.append(.cut(start: start, end: now, reason: .manual, lines: nil)) }

        return Take(
            id: nil, startedAt: info.startedAt, duration: r(now),
            video: .init(
                file: info.movieFile, width: info.width, height: info.height,
                fps: info.fps.isFinite ? (info.fps * 1000).rounded() / 1000 : 0,
                codec: info.codec, droppedFrames: info.droppedFrames),
            audio: .init(file: info.wavFile, device: info.mic, sampleRate: info.sampleRate),
            camera: info.camera, script: script,
            segments: segs.map { .init(start: r($0.start), end: r($0.end), firstLine: $0.firstLine, lastLine: $0.lastLine) }
                .filter { $0.end > $0.start },
            mutes: quiet.map { .init(start: r($0.start), end: r($0.end)) }.filter { $0.end > $0.start },
            marks: all.compactMap { mark in
                switch mark {
                case let .cut(start, end, reason, lines):
                    return r(end) > r(start) ? .cut(start: r(start), end: r(end), reason: reason, lines: lines) : nil
                case let .keeper(at): return .keeper(at: r(at))
                }
            },
            lineTimes: lineTimes.map { .init(line: $0.line, at: r($0.at)) })
    }
}

/// Writes one take's JSON, atomically, over and over. Never replaces a file it did not create.
final class TakeFileWriter {
    private let wanted: URL
    private var owned: URL?
    private let queue = DispatchQueue(label: "recorder.take-json")

    private let movie: URL?

    init(url: URL) {
        wanted = url
        movie = nil
    }

    init(_ files: TakeFiles) {
        movie = Package.of(files.movie) == nil ? nil : files.movie
        // In a project the take's document is what counts. This copy is for other programs.
        wanted = Package.of(files.movie)?.appendingPathComponent("cache/\(files.baseName).take.json") ?? files.takeJSON
    }

    /// Autosave; a failure here is retried by the next one.
    func saveSoon(_ take: Take) {
        queue.async {
            if let movie = self.movie {
                try? TakeStore.update(movie) { $0.recording = take }
            } else {
                _ = try? self.write(take)
            }
        }
    }

    /// Waits for the write. Returns where it went.
    func save(_ take: Take) throws -> URL {
        try queue.sync {
            if let movie { try TakeStore.update(movie) { $0.recording = take } }
            return try write(take)
        }
    }

    private func write(_ take: Take) throws -> URL {
        let data = try take.jsonData()
        if let owned {
            try data.write(to: owned, options: .atomic)
            return owned
        }
        let temp = wanted.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        try data.write(to: temp)
        defer { try? FileManager.default.removeItem(at: temp) }
        let name = wanted.lastPathComponent.replacingOccurrences(of: ".take.json", with: "")
        for n in 1...100 {
            let url = n == 1 ? wanted
                : wanted.deletingLastPathComponent().appendingPathComponent("\(name)-\(n).take.json")
            // moveItem refuses an existing name, so this cannot overwrite.
            if FileManager.default.fileExists(atPath: url.path) { continue }
            do { try FileManager.default.moveItem(at: temp, to: url) } catch CocoaError.fileWriteFileExists { continue }
            owned = url
            return url
        }
        throw CocoaError(.fileWriteFileExists)
    }
}
