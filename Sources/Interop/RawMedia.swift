import AVFoundation
import Document
import Render

extension EditMedia {
    /// Every recording, and how they are cut together.
    package func raw(_ t: Timeline, name: String, title: String, fileTitle: String? = nil, words: [Word]?, kit: NoteKit = .standard) -> RawPackage {
        // Parts that are switched off too.
        var all = [self] + more.compactMap(\.media), missing: [String] = []
        for file in Set(t.files).sorted() {
            if let m = fills[file] { all.append(m) } else { missing.append(t.cuts.first { $0.fill?.file == file && $0.fill?.isFootage == true }?.why ?? file) }
        }
        var seen: Set<URL> = []
        all = all.filter { seen.insert($0.movie).inserted }
        // Two cameras can call their clips the same. Each needs a name of its own in the folder.
        var names: [URL: String] = [:], taken: Set<String> = []
        for m in all.filter({ !$0.isFootage }) + all.filter(\.isFootage) {
            var name = m.movie.lastPathComponent, n = 2
            while m.isFootage, taken.contains(name.lowercased()) {
                name = "\(m.movie.deletingPathExtension().lastPathComponent)-\(n).\(m.movie.pathExtension)"
                n += 1
            }
            taken.insert(name.lowercased())
            names[m.movie] = name
        }
        func source(_ url: URL, _ length: Double, _ size: CGSize = .zero, sound: Bool = false) -> RawPackage.Source {
            .init(file: url.lastPathComponent, url: url, length: length, width: Int(abs(size.width)), height: Int(abs(size.height)), hasSound: sound)
        }
        func audio(_ m: EditMedia) -> String? { m.wav?.lastPathComponent }
        let pieces = self.pieces(t), audible = t.audible(pieces, in: length)
        var parts: [RawPackage.Part] = [], at = 0.0
        for piece in pieces {
            let from = piece.fill.flatMap { fills[$0.file] } ?? self
            for (m, r) in (piece.fill?.parts ?? [piece.span]).flatMap({ from.files(in: $0) }) {
                let layouts = m?.layouts(t).sources(in: r) ?? [(0, r)]
                let runs = layouts.flatMap { source, r -> [(Int, Timeline.Range, Shot?)] in m.map { shots(t, of: $0, in: r).map { (source, $0.range, $0) } } ?? [(source, r, nil)] }
                for (source, r, shot) in runs {
                    let shift = r.start - at
                    let screen = m.flatMap { $0.screens.indices.contains(source) ? $0.screens[source] : nil }
                    let heard = audible.compactMap { h -> Timeline.Range? in
                        let a = max(h.start, at), b = min(h.end, at + r.length)
                        return b > a ? .init(start: a + shift, end: b + shift) : nil
                    }
                    let voice: EditMedia? = shot?.sound == true ? shot?.media : m
                    var part = RawPackage.Part(
                        video: shot.flatMap { names[$0.media.movie] } ?? "", audio: voice.flatMap(audio), screen: screen?.url.lastPathComponent,
                        start: r.start, end: r.end, at: at, heard: heard)
                    if let shot, shot.shift != 0 {
                        part.videoShift = shot.shift
                        if shot.sound { part.audioShift = shot.shift }
                    }
                    parts.append(part)
                    at += r.length
                }
            }
        }
        return RawPackage(
            // The camera's frame, as without a room: the recordings go as they are, and the room is a folder beside them.
            name: name, title: title, fps: Double(base(t).fps), size: frameSize(t, room: false),
            videos: all.map { m in
                var one = source(m.movie, m.ownLength, m.size.applying(m.transform), sound: m.hasVoice)
                one.file = names[m.movie] ?? one.file
                return one
            },
            audios: all.compactMap { m in m.wav.map { source($0, m.ownLength) } },
            screens: all.flatMap { $0.screens.compactMap { $0 } }.map { source($0.url, $0.range.end.seconds, $0.size) },
            parts: parts, edit: t, transcript: words.map { RawPackage.transcript($0, t, pieces) }, missing: missing,
            notes: t.placedNotes(in: length, files: Set(fills.keys), minimum: kit.minimumNoteLength), general: kit.exportedGeneral(t), kit: kit, fileTitle: fileTitle)
    }
}
