import Foundation

/// Two cameras. Camera 1 is the recording's own picture, or the one that replaced it. Camera 2 plays in `angleRanges`.
extension Timeline {
    package var hasSecondCamera: Bool { angles?.values.contains { !$0.isEmpty } == true }

    /// Which camera plays at this moment of a recording.
    package func camera(_ file: String, at t: Double) -> Int {
        angles?[file]?.isEmpty == false && angleRanges?[file]?.contains { $0.contains(t) } == true ? 2 : 1
    }

    /// The pictures that play in place of a recording's own, in order: the last one that covers a moment wins. Camera 2 comes last, and never brings its sound.
    package func playing(_ file: String) -> [Picture] {
        var out = pictures?[file] ?? []
        guard let two = angles?[file], let ranges = angleRanges?[file] else { return out }
        for r in ranges {
            for p in two {
                let a = max(r.start, p.start ?? r.start), b = min(r.end, p.end ?? r.end)
                guard b > a else { continue }
                var q = p
                q.sound = false
                q.start = a
                q.end = b
                out.append(q)
            }
        }
        return out
    }

    /// Camera `camera` plays all of `r`, in a recording's time.
    package mutating func setCamera(_ camera: Int, _ file: String, in r: Range, length: Double) {
        guard angles?[file]?.isEmpty == false else { return }
        let now = angleRanges?[file] ?? []
        let hole = Self.merged([r], in: length)
        let next = camera == 2 ? Self.merged(now + hole, in: length) : Self.subtract(hole, from: now)
        var all = angleRanges ?? [:]
        all[file] = next.filter { $0.length >= Self.shortest }
        if all[file]?.isEmpty == true { all[file] = nil }
        angleRanges = all.isEmpty ? nil : all
    }

    /// From `t` to the next switch, if camera `camera` isn't playing there already.
    package func switchRun(_ camera: Int, _ file: String, from t: Double, length: Double) -> Range? {
        guard angles?[file]?.isEmpty == false, self.camera(file, at: t) != camera else { return nil }
        let end = min((angleRanges?[file] ?? []).flatMap { [$0.start, $0.end] }.filter { $0 > t }.min() ?? length, length)
        return end - t >= Self.shortest ? .init(start: t, end: end) : nil
    }

    package mutating func removeSecondCamera() {
        angles = nil
        angleRanges = nil
    }
}
