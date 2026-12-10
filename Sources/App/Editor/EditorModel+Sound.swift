import CoreGraphics
import Document
import Foundation
import Render

/// A sound to pick in the Sound tab, with what it does to this take's voice, for its tile.
struct SoundPreset: Equatable {
    var name: String
    var sound: Sound
    /// The person's own, which can be renamed and deleted.
    var mine: Bool
    var curve: [Double]
}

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

    /// Back to the preset it was picked from (see `linked`), under that preset's name. No changes on top when there is none.
    func resetSound() {
        guard var sound = timeline.sound else { return }
        if let preset = picked(sound) {
            sound = preset.sound
            sound.name = preset.name
        } else {
            sound.adjust = .init()
            sound.strength = 1
            sound.loudness = -14
        }
        change("Reset Sound") { $0.sound = sound }
    }

    /// A slider put back by a double-click: the adjust to 0, strength to full, evenness and loudness to the picked preset's own.
    func putBack(_ path: WritableKeyPath<Sound, Double>, _ title: String) {
        guard let sound = timeline.sound else { return }
        let from: Sound = path == \Sound.strength ? Sound() : picked(sound)?.sound ?? Sound()
        let rest: Double = from[keyPath: path]
        guard sound[keyPath: path] != rest else { return }
        change("Reset \(title)") { $0.sound?[keyPath: path] = rest }
    }

    /// The preset a take's sound came from. The one of its name; when that name is no preset any more (renamed, then the
    /// rename undone, or renamed in another window), the first one with the same target, the person's own before the
    /// built-in ones, since only those can lose their name. nil: none.
    nonisolated static func linked(_ sound: Sound, in list: [SoundPreset]) -> SoundPreset? {
        if let name = sound.name, let named = list.first(where: { $0.name == name }) { return named }
        guard sound.hasTone else { return nil }
        return (list.filter(\.mine) + list.filter { !$0.mine }).first { $0.sound.target == sound.target }
    }

    /// The preset the take's sound is linked to, for the check on its tile.
    var linkedPreset: SoundPreset? { timeline.sound.flatMap { Self.linked($0, in: presets) } }

    /// The same, read from the folder now, so Reset and a double-click follow a change made in another window.
    private func picked(_ sound: Sound) -> SoundPreset? {
        let fresh = Sound.builtIn.compactMap { s in s.name.map { SoundPreset(name: $0, sound: s, mine: false, curve: []) } }
            + Sounds.names.compactMap { name in Sounds.load(name).map { SoundPreset(name: name, sound: $0, mine: true, curve: []) } }
        return Self.linked(sound, in: fresh)
    }

    // MARK: Presets

    /// The presets to pick from: the built-in ones, then the person's own. None is not one of them.
    /// Read from the folder once and kept, with their curves, until a preset or the take's measured voice changes.
    var presets: [SoundPreset] {
        if let presetCache { return presetCache }
        let made = Sound.builtIn.compactMap { s in s.name.map { (name: $0, sound: s, mine: false) } }
            + Sounds.names.compactMap { name in Sounds.load(name).map { (name: name, sound: $0, mine: true) } }
        let list = made.map { SoundPreset(name: $0.name, sound: $0.sound, mine: $0.mine, curve: curve(for: $0.sound)) }
        presetCache = list
        return list
    }

    /// The presets are read again the next time they are shown.
    func refreshPresets() {
        objectWillChange.send()
        presetCache = nil
    }

    /// Keeps the sound on the take as a preset of its own. The take is not changed.
    @discardableResult func savePreset(named name: String) throws -> String {
        guard let sound = timeline.sound else { throw RecorderError("Pick a sound first.") }
        guard !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RecorderError("Give the preset a name.") }
        let saved = try Sounds.save(sound, named: name)
        refreshPresets()
        return saved
    }

    /// Measures the voice in a recording the person likes, keeps it as a preset named after the file, and uses it.
    func addPreset(from url: URL) async throws {
        let measured = try await Task.detached(priority: .userInitiated) { try Sounds.fromRecording(url) }.value
        var sound = measured
        sound.name = try Sounds.save(measured, named: measured.name ?? "Sound")
        refreshPresets()
        guard !closed else { return }
        choose(sound: sound)
    }

    private func mine(_ name: String) throws {
        guard !Sound.builtIn.contains(where: { $0.name == name }) else { throw RecorderError("The sounds that come with Free the Cam can't be changed.") }
    }

    /// Renames a preset of the person's own. The open take's sound follows the new name when it had the old one, as one undo step,
    /// so Reset still finds the preset. Its values stay as they are. Other takes keep their copy and the old name.
    @discardableResult func renamePreset(_ name: String, to new: String) throws -> String {
        try mine(name)
        guard !new.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw RecorderError("Give the preset a name.") }
        let renamed = try Sounds.rename(name, to: new)
        SoundDefaults.renamed(name, to: renamed)
        refreshPresets()
        if timeline.sound?.name == name, renamed != name { change("Rename Sound") { $0.sound?.name = renamed } }
        return renamed
    }

    /// Moves a preset of the person's own to the Trash. Takes that use it keep their sound. Undo puts it back while the tab is open.
    func deletePreset(_ name: String) throws {
        try mine(name)
        let wasDefault = SoundDefaults.name == name
        deletedBytes = try Sounds.delete(name)
        deletedPreset = name
        deletedWasDefault = wasDefault
        SoundDefaults.deleted(name)
        refreshPresets()
    }

    /// Puts the last deleted preset back. Only the last one, and only once.
    func undoDelete() throws {
        guard let name = deletedPreset, let bytes = deletedBytes else { throw RecorderError("There is no preset to put back.") }
        let restored = try Sounds.restore(bytes, named: name)
        if deletedWasDefault, restored == name { SoundDefaults.name = name }
        forgetDelete()
        refreshPresets()
    }

    /// The tab closed: a delete can't be undone from it any more.
    func forgetDelete() {
        deletedPreset = nil
        deletedBytes = nil
        deletedWasDefault = false
    }

    /// Whether new takes start with the sound this take is linked to. Off when it is linked to none.
    var useForNewTakes: Bool {
        get { linkedPreset.map { $0.name == SoundDefaults.name } ?? false }
        set {
            if newValue, let preset = linkedPreset { SoundDefaults.name = preset.name }
            else if !newValue, useForNewTakes { SoundDefaults.name = nil }
            objectWillChange.send()
        }
    }

    // MARK: The tab

    /// What a sound does to this take's voice, in dB for each band, for its tile. The target's own shape until the take is measured.
    func curve(for sound: Sound) -> [Double] {
        VoiceSound.eq(sound, tone: takeTone ?? Array(repeating: 0, count: Sound.bands.count))
    }

    /// Measures the take's voice once, off the main thread, for the curves.
    func measureTone() async {
        guard !toneMeasured, let wav = take.wav else { return }
        toneMeasured = true
        let bytes = Int64((try? wav.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        let tone = await Task.detached(priority: .utility) { Self.tone(of: wav, bytes: bytes) }.value
        if tone == nil { toneMeasured = false }  // it may read next time
        guard !closed else { return }
        takeTone = tone
        presetCache = nil  // the curves follow the measured voice
    }

    /// Starts making Clean's voice for every recording in the take, so holding the key to hear without the sound plays at once.
    /// It waits for a voice being made, and the next one waits for it, so no file is written twice at once.
    func prepareClean() {
        guard canSound, !closed, let media else { return }
        let wavs = ([media] + media.fills.keys.sorted().compactMap { media.fills[$0] } + media.more.compactMap(\.media))
            .filter(\.hasVoice).compactMap { EditMedia.wav(of: $0.movie) }
        let before = voicePrep, making = voiceWork
        voicePrep = Task.detached(priority: .utility) {
            await before?.value
            _ = try? await making?.value
            for wav in wavs where !Task.isCancelled { _ = try? Self.cleaned(wav, voice: .init(clean: true, sound: nil)) }
        }
    }

    /// For tests: waits until Clean's voice made ahead is done.
    func cleanPrepared() async { await voicePrep?.value }

    /// Hold the key to hear the voice without its sound. Like `peekSound`, and the key is kept to notice when it is let go elsewhere.
    func peekSound(_ on: Bool, key: UInt16?) {
        peekSound(on)
        soundPeekKey = soundPeeking ? key : nil
    }

    /// The key may have been let go where nobody heard.
    func checkSoundPeek() {
        if soundPeeking, let k = soundPeekKey, !CGEventSource.keyState(.combinedSessionState, key: CGKeyCode(k)) { peekSound(false, key: nil) }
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
