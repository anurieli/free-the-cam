import Document
import FluidAudio
import Foundation

/// Underdog Bark 3.0, a speech model that keeps ums and words said twice. It runs on this Mac, through FluidAudio.
package enum Bark {
    package enum Step: Equatable, Sendable { case downloading(Double), preparing, listening }

    package static var works: Bool {
        #if arch(arm64)
        if #available(macOS 15, *) { return true }
        #endif
        return false
    }

    static var folder: URL { FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Free the Cam/Models/bark-3.0") }

    package static var isHere: Bool { works && AsrModels.modelsExist(at: folder, version: .bark3) }

    static func words(of wav: URL, step: @escaping @Sendable (Step) -> Void) async throws -> [Word] {
        guard works else { throw RecorderError("Bark needs macOS 15 and an Apple chip. Pick Apple's in the AI settings.") }
        if !isHere {
            step(.downloading(0))
            _ = try await AsrModels.download(to: folder, version: .bark3) { p in
                if case .downloading = p.phase { step(.downloading(p.fractionCompleted)) } else { step(.preparing) }
            }
        }
        try Task.checkCancellation()
        step(.preparing)
        // Nothing goes over the internet once it's here.
        let models = try AsrModels.loadLocal(from: folder, version: .bark3)
        let asr = AsrManager(config: .default)
        try await asr.loadModels(models)
        var state = TdtDecoderState.make(decoderLayers: await asr.decoderLayerCount)
        step(.listening)
        let found = try await asr.transcribe(wav, decoderState: &state)
        return apart(buildWordTimings(from: found.tokenTimings ?? []).map { Word(text: $0.word, start: $0.startTime, end: $0.endTime) })
    }

    /// No word runs into the next.
    static func apart(_ words: [Word]) -> [Word] {
        var out = words
        for i in out.indices.dropLast() where out[i].end > out[i + 1].start && out[i + 1].start > out[i].start { out[i].end = out[i + 1].start }
        return out
    }
}
