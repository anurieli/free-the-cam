import AVFoundation

/// The files behind an edit, opened once.
struct EditMedia {
    let movie: URL
    /// The separate mic file when there is one, otherwise the movie.
    let voiceURL: URL
    private let ownLength: Double
    /// What was recorded after it. nil media: the file is missing, and its time stays empty.
    var more: [(length: Double, media: EditMedia?)] = []
    var length: Double { more.reduce(ownLength) { $0 + $1.length } }
    fileprivate let video: AVAssetTrack?
    fileprivate let voice: AVAssetTrack?
    fileprivate let videoRange: CMTimeRange
    fileprivate let voiceRange: CMTimeRange
    fileprivate let transform: CGAffineTransform
    fileprivate let size: CGSize
    fileprivate let fps: Float
    fileprivate let scenes: SceneFile?
    fileprivate let screen: AVAssetTrack?
    fileprivate let screenRange: CMTimeRange
    fileprivate let screenSize: CGSize
    // Tracks do not keep their assets alive.
    private let assets: [AVAsset]
    /// The takes recorded over parts of this one, by movie file name.
    var fills: [String: EditMedia] = [:]

    func pieces(_ t: Timeline) -> [Timeline.Piece] { t.pieces(in: length, files: Set(fills.keys)) }

    /// A part can only be recorded over at the same picture size.
    func matches(_ other: EditMedia) -> Bool { hasPicture == other.hasPicture && size == other.size && transform == other.transform }

    /// Finds a take by file name: beside this one, or in another project if it was moved.
    static func find(_ file: String, near movie: URL) -> URL? {
        let fm = FileManager.default, folder = movie.deletingLastPathComponent()
        let root = (Package.of(movie) ?? folder).deletingLastPathComponent()
        let others = (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        return ([folder] + others.flatMap { [$0, $0.appendingPathComponent("media")] }).map { $0.appendingPathComponent(file) }.first { fm.fileExists(atPath: $0.path) }
    }

    static func wav(of movie: URL) -> URL? {
        let url = movie.deletingPathExtension().appendingPathExtension("WAV")
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    var hasPicture: Bool { video != nil }
    var hasVoice: Bool { voice != nil }

    static func open(movie: URL, wav: URL?, voice replacement: URL? = nil) async throws -> EditMedia {
        let asset = AVURLAsset(url: movie, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let video = try await asset.loadTracks(withMediaType: .video).first
        var sound: (URL, AVAsset, AVAssetTrack)?
        for url in [replacement, wav].compactMap({ $0 }) where sound == nil {
            let a = AVURLAsset(url: url, options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
            if let track = try? await a.loadTracks(withMediaType: .audio).first { sound = (url, a, track) }
        }
        if sound == nil, let track = try await asset.loadTracks(withMediaType: .audio).first { sound = (movie, asset, track) }
        let videoRange = try await video?.load(.timeRange) ?? .zero
        let voiceRange = try await sound?.2.load(.timeRange) ?? .zero
        let length = max(videoRange.end.seconds, video == nil ? voiceRange.end.seconds : 0)
        guard length > 0 else { throw CocoaError(.fileReadCorruptFile) }
        let screenAsset = AVURLAsset(url: SceneFile.screenURL(for: movie), options: [AVURLAssetPreferPreciseDurationAndTimingKey: true])
        let screen = FileManager.default.fileExists(atPath: screenAsset.url.path)
            ? try? await screenAsset.loadTracks(withMediaType: .video).first : nil
        return EditMedia(
            movie: movie, voiceURL: sound?.0 ?? movie, ownLength: length, video: video, voice: sound?.2,
            videoRange: videoRange, voiceRange: voiceRange, transform: try await video?.load(.preferredTransform) ?? .identity,
            size: try await video?.load(.naturalSize) ?? .zero,
            fps: try await video?.load(.nominalFrameRate) ?? 30, scenes: SceneFile.load(for: movie), screen: screen,
            screenRange: try await screen?.load(.timeRange) ?? .zero,
            screenSize: try await screen?.load(.naturalSize) ?? .zero,
            assets: [asset, screenAsset] + (sound.map { [$0.1] } ?? []))
    }

    /// Which file plays during `r`, in order. Times are in each file.
    func files(in r: Timeline.Range) -> [(media: EditMedia?, range: Timeline.Range)] {
        var out: [(EditMedia?, Timeline.Range)] = []
        var start = 0.0
        for (length, media) in [(ownLength, Optional(self))] + more.map({ ($0.length, $0.media) }) {
            let from = max(r.start, start), to = min(r.end, start + length)
            if to > from { out.append((media, .init(start: from - start, end: to - start))) }
            start += length
        }
        return out
    }

    /// The voice of everything, for the timeline.
    func allPeaks() throws -> [Float] {
        guard !more.isEmpty else { return hasVoice ? try Self.peaks(of: voiceURL) : [] }
        var out: [Float] = [], end = 0.0
        for (length, media) in [(ownLength, Optional(self))] + more.map({ ($0.length, $0.media) }) {
            if let media, media.hasVoice { out += try Self.peaks(of: media.voiceURL) }
            end += length
            let count = Int(end * Self.peakRate)
            out = Array(out.prefix(count)) + [Float](repeating: 0, count: max(0, count - out.count))
        }
        return out
    }

    /// Every recording, and how they are cut together.
    func raw(_ t: Timeline, name: String, title: String, words: [Word]?) -> RawPackage {
        // Parts that are switched off too.
        var all = [self] + more.compactMap(\.media), missing: [String] = []
        for file in Set(t.cuts.compactMap { $0.fill?.file }).sorted() {
            if let m = fills[file] { all.append(m) } else { missing.append(file) }
        }
        var seen: Set<URL> = []
        all = all.filter { seen.insert($0.movie).inserted }
        func source(_ url: URL, _ length: Double, _ size: CGSize = .zero, sound: Bool = false) -> RawPackage.Source {
            .init(file: url.lastPathComponent, url: url, length: length, width: Int(abs(size.width)), height: Int(abs(size.height)), hasSound: sound)
        }
        func audio(_ m: EditMedia) -> String? { Self.wav(of: m.movie)?.lastPathComponent }
        let pieces = pieces(t), audible = t.audible(pieces, in: length)
        var parts: [RawPackage.Part] = [], at = 0.0
        for piece in pieces {
            let from = piece.fill.flatMap { fills[$0.file] } ?? self
            for (m, r) in (piece.fill?.parts ?? [piece.span]).flatMap({ from.files(in: $0) }) {
                let shift = r.start - at
                parts.append(.init(
                    video: m?.movie.lastPathComponent ?? "", audio: m.flatMap(audio), screen: m?.screen == nil ? nil : m.map { SceneFile.screenURL(for: $0.movie).lastPathComponent },
                    start: r.start, end: r.end, at: at,
                    heard: audible.compactMap { h in
                        let a = max(h.start, at), b = min(h.end, at + r.length)
                        return b > a ? .init(start: a + shift, end: b + shift) : nil
                    }))
                at += r.length
            }
        }
        return RawPackage(
            name: name, title: title, fps: Double(fps), size: frameSize(t),
            videos: all.map { source($0.movie, $0.ownLength, $0.size.applying($0.transform), sound: $0.hasVoice) },
            audios: all.compactMap { m in Self.wav(of: m.movie).map { source($0, m.ownLength) } },
            screens: all.filter { $0.screen != nil }.map { source(SceneFile.screenURL(for: $0.movie), $0.screenRange.end.seconds, $0.screenSize) },
            parts: parts, edit: t, transcript: words.map { RawPackage.transcript($0, t, pieces) }, missing: missing)
    }

    struct Built {
        let asset: AVMutableComposition
        let mix: AVAudioMix?
        /// nil: the camera as it is.
        var video: AVVideoComposition?
    }

    /// The finished picture, in pixels.
    func frameSize(_ t: Timeline) -> CGSize {
        let turned = size.applying(transform)
        return frame(t).size(camera: CGSize(width: abs(turned.width), height: abs(turned.height)))
    }

    func frame(_ t: Timeline) -> FrameShape { t.frame ?? scenes?.frame ?? .native }

    /// The edited take, ready to play or export. `pieces` says what is in it.
    func build(_ t: Timeline, pieces: [Timeline.Piece], picture: Bool, voice wantsVoice: Bool) throws -> Built {
        let out = AVMutableComposition()
        let videoOut = picture && video != nil ? out.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
        let voiceOut = wantsVoice && voice != nil ? out.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
        videoOut?.preferredTransform = transform
        let shape = frame(t)
        let everything = [self] + Array(fills.values) + more.compactMap(\.media)
        let hasScreen = everything.contains { $0.screen != nil }
        let screenOut = videoOut != nil && hasScreen ? out.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) : nil
        var scenes: [SceneFile.Change] = []
        // Placed by running total, so picture and voice cannot drift apart.
        var total = 0.0
        for piece in pieces {
            let from = piece.fill.flatMap { fills[$0.file] } ?? self
            for (from, r) in (piece.fill?.parts ?? [piece.span]).flatMap({ from.files(in: $0) }) {
                let at = Self.time(total)
                let range = CMTimeRange(start: Self.time(r.start), end: Self.time(r.end))
                for (track, source, has) in from.map({ [(videoOut, $0.video, $0.videoRange), (voiceOut, $0.voice, $0.voiceRange),
                                                          (screenOut, $0.screen, $0.screenRange)] }) ?? [] {
                    guard let track, let source else { continue }
                    let part = range.intersection(has)
                    guard part.isValid, !part.isEmpty else { continue }
                    try track.insertTimeRange(part, of: source, at: at + (part.start - range.start))
                }
                let plan = from?.scenes ?? SceneFile()
                scenes.append(.init(at: total, scene: plan.scene(at: r.start)))
                for c in plan.changes where c.at > r.start && c.at < r.end { scenes.append(.init(at: total + c.at - r.start, scene: c.scene)) }
                total += r.length
            }
        }
        var video: AVMutableVideoComposition?
        if let videoOut, hasScreen || shape != .native || !t.hidden.isEmpty {
            let v = AVMutableVideoComposition()
            v.customVideoCompositorClass = SceneCompositor.self
            v.renderSize = frameSize(t)
            v.frameDuration = CMTime(value: 1, timescale: CMTimeScale(min(max(fps.rounded(), 24), 60)))
            v.instructions = [SceneInstruction(
                CMTimeRange(start: .zero, end: max(out.duration, Self.time(total))), camera: videoOut.trackID, screen: screenOut?.trackID,
                transform: transform, scenes: scenes, blurs: t.hidden, pieces: pieces)]
            video = v
        }
        guard let voiceOut else { return Built(asset: out, mix: nil, video: video) }

        let volume = Float(t.volume)
        let fade = Self.time(0.008)
        let input = AVMutableAudioMixInputParameters(track: voiceOut)
        let heard = t.audible(pieces, in: length).filter { $0.length > 0.03 }
        if heard.first.map({ $0.start > 0 }) ?? true { input.setVolume(0, at: .zero) }
        for r in heard {  // short fades, so a cut does not click
            let start = Self.time(r.start), end = Self.time(r.end)
            input.setVolumeRamp(fromStartVolume: 0, toEndVolume: volume, timeRange: CMTimeRange(start: start, duration: fade))
            input.setVolumeRamp(fromStartVolume: volume, toEndVolume: 0, timeRange: CMTimeRange(start: end - fade, duration: fade))
        }
        let mix = AVMutableAudioMix()
        mix.inputParameters = [input]
        return Built(asset: out, mix: mix, video: video)
    }

    static func time(_ seconds: Double) -> CMTime { CMTime(seconds: seconds, preferredTimescale: 48000) }

    static let peakRate = 100.0

    /// The loudest sample in every hundredth of a second, 0 to 1.
    static func peaks(of url: URL) throws -> [Float] {
        let asset = AVURLAsset(url: url)
        guard let track = asset.tracks(withMediaType: .audio).first else { return [] }
        let reader = try AVAssetReader(asset: asset)
        let output = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false,
            AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false, AVNumberOfChannelsKey: 1, AVSampleRateKey: 48000,
        ])
        reader.add(output)
        guard reader.startReading() else { throw reader.error ?? CocoaError(.fileReadUnknown) }
        let block = Int(48000 / peakRate)
        var out: [Float] = [], count = 0, top = 0
        while let sample = output.copyNextSampleBuffer() {
            guard let data = CMSampleBufferGetDataBuffer(sample) else { continue }
            var values = [Int16](repeating: 0, count: CMBlockBufferGetDataLength(data) / 2)
            values.withUnsafeMutableBytes { bytes in
                _ = CMBlockBufferCopyDataBytes(data, atOffset: 0, dataLength: bytes.count, destination: bytes.baseAddress!)
            }
            for v in values {
                top = max(top, abs(Int(v)))
                count += 1
                if count == block { out.append(Float(top) / 32768); count = 0; top = 0 }
            }
        }
        return out
    }
}

enum ExportKind: CaseIterable {
    case mp4, hevc, voice

    var label: String {
        switch self {
        case .mp4: return "Video for posting (MP4)"
        case .hevc: return "Best quality video (MOV)"
        case .voice: return "Voice only (M4A)"
        }
    }

    var preset: String {
        switch self {
        case .mp4: return AVAssetExportPresetHighestQuality
        case .hevc: return AVAssetExportPresetHEVCHighestQuality
        case .voice: return AVAssetExportPresetAppleM4A
        }
    }

    var type: AVFileType {
        switch self {
        case .mp4: return .mp4
        case .hevc: return .mov
        case .voice: return .m4a
        }
    }

    var suffix: String {
        switch self {
        case .mp4: return "mp4"
        case .hevc: return "mov"
        case .voice: return "m4a"
        }
    }

    /// In the project's exports, or beside the take. The next number nobody has used.
    func target(for movie: URL) -> URL {
        let base = (Package.of(movie)?.appendingPathComponent("exports/\(movie.lastPathComponent)") ?? movie).deletingPathExtension()
        var n = 1
        while true {
            let name = "\(base.lastPathComponent)_edit_v\(n)"
            let taken = ExportKind.allCases.contains {
                FileManager.default.fileExists(atPath: base.deletingLastPathComponent().appendingPathComponent("\(name).\($0.suffix)").path)
            }
            if !taken { return base.deletingLastPathComponent().appendingPathComponent("\(name).\(suffix)") }
            n += 1
        }
    }

    func session(_ media: EditMedia, _ t: Timeline) throws -> AVAssetExportSession {
        let pieces = media.pieces(t)
        let built = try media.build(t, pieces: pieces, picture: self != .voice && t.pictureOn, voice: self == .voice || t.voiceOn)
        guard !pieces.isEmpty, !built.asset.tracks.isEmpty, let session = AVAssetExportSession(asset: built.asset, presetName: preset) else {
            throw CocoaError(.fileWriteUnknown, userInfo: [NSLocalizedDescriptionKey: "There is nothing left to export."])
        }
        session.audioMix = built.mix
        session.videoComposition = built.video
        session.outputURL = target(for: media.movie)
        session.outputFileType = type
        return session
    }
}
