import Document
import Foundation
import Render

/// Which voice plays and exports: as recorded, cleaned, or cleaned with a sound.
struct VoiceChoice: Equatable, Sendable {
    var clean: Bool
    var sound: Sound?
}

extension Timeline {
    /// A sound needs Remove noise, so without Clean there is none.
    var voiceChoice: VoiceChoice { .init(clean: clean, sound: clean ? sound : nil) }
}

extension EditorModel {
    // MARK: The voice files

    /// Where the made voices are kept.
    private nonisolated static var caches: URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("Recorder")
    }

    /// The voice for `wav` that `choice` asks for: the recording itself, Clean's, or one with the sound.
    /// Named by the recording, its size and the sound's fingerprint, so a change of sound is a new file and the same sound is found again.
    nonisolated static func voiceURL(for wav: URL, bytes: Int64, _ choice: VoiceChoice) -> URL {
        let stem = "\(wav.deletingPathExtension().lastPathComponent)-\(bytes)"
        if let sound = choice.sound { return caches.appendingPathComponent("\(stem)-sound1-\(sound.fingerprint).wav") }
        return choice.clean ? caches.appendingPathComponent("\(stem)-voice1.wav") : wav
    }

    /// The voice each recording in `media` would have with `choice`, in the order of `voiceFiles`.
    nonisolated static func voiceFiles(_ media: EditMedia, _ choice: VoiceChoice) -> [URL] {
        ([media] + media.fills.keys.sorted().compactMap { media.fills[$0] } + media.more.compactMap(\.media)).filter(\.hasVoice).map { m in
            guard let wav = EditMedia.wav(of: m.movie) else { return m.voiceURL }
            return voiceURL(for: wav, bytes: Int64((try? wav.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0), choice)
        }
    }

    /// The same files, however each path was spelled (a folder listing can give /private/var for /var).
    nonisolated static func same(_ a: [URL], _ b: [URL]) -> Bool {
        a.map { $0.resolvingSymlinksInPath().path } == b.map { $0.resolvingSymlinksInPath().path }
    }

    private struct Measured: Codable { var tone: [Double]? }

    /// The tone of the voice in `wav`, measured over its speech once and kept beside its made voices. nil: too little speech to tell.
    nonisolated static func tone(of wav: URL, bytes: Int64) -> [Double]? {
        let kept = caches.appendingPathComponent("\(wav.deletingPathExtension().lastPathComponent)-\(bytes)-tone1.json")
        if let data = try? Data(contentsOf: kept), let saved = try? JSONDecoder().decode(Measured.self, from: data) {
            return saved.tone.flatMap { $0.count == Sound.bands.count && $0.allSatisfy(\.isFinite) ? $0 : nil }
        }
        guard let samples = try? VoiceTone.read(wav) else { return nil }  // not kept: it may read next time
        let tone = VoiceTone.tone(samples, rate: 48000)
        try? FileManager.default.createDirectory(at: caches, withIntermediateDirectories: true)
        try? JSONEncoder().encode(Measured(tone: tone)).write(to: kept, options: .atomic)
        return tone
    }

    // MARK: Choosing a sound

    /// Only a take with its own mic file has a voice to give a sound to.
    var canSound: Bool { take.wav != nil && media?.hasVoice == true }

    /// Puts the sound on the take, a copy of its own. Picking one turns Remove noise on, since the sound needs it.
    func choose(sound: Sound?) {
        guard sound == nil || canSound else { return }
        let name = sound.map { ["Sound", $0.name].compactMap { $0 }.joined(separator: " ") } ?? "No Sound"
        change(name) { t in
            t.sound = sound
            if sound != nil { t.clean = true }
        }
    }

    /// Shows a change to the sound while a slider moves. The voice is made again only at `endSound`, as one undo.
    func dragSound(_ body: (inout Sound) -> Void) {
        guard timeline.sound != nil else { return }
        drag(pausing: false) { t in
            guard var sound = t.sound else { return }
            body(&sound)
            t.sound = sound
        }
    }

    func endSound(_ name: String) { endDrag(name) }

    /// Back to the preset as it was picked: the built-in or saved one of that name, or no changes on top when it can't be found.
    func resetSound() {
        guard var sound = timeline.sound else { return }
        if let name = sound.name, let preset = Sound.builtIn.first(where: { $0.name == name }) ?? Sounds.load(name) {
            sound = preset
            sound.name = name
        } else {
            sound.adjust = .init()
            sound.strength = 1
            sound.loudness = -14
        }
        change("Reset Sound") { $0.sound = sound }
    }

    /// Plays the voice without the sound while `on`, to hear the difference. Never saved, and nothing to export meanwhile.
    func peekSound(_ on: Bool) {
        guard soundPeeking != on, !on || (canSound && timeline.voiceChoice.sound != nil) else { return }
        soundPeeking = on
        switchVoice()
    }

    /// For tests: waits until no voice is being made.
    func voiceReady() async throws {
        for _ in 0..<1200 {
            if !cleaning { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw CocoaError(.userCancelled)
    }
}
