import AVFoundation
import Document
import Speech

/// Turns speech into words, on this Mac.
package enum Transcriber {
    package enum Ready { case yes, needsDownload, no }

    package static func ready() async -> Ready {
        guard #available(macOS 26, *), SpeechTranscriber.isAvailable, let module = await module() else { return .no }
        switch await AssetInventory.status(forModules: [module]) {
        case .installed: return .yes
        case .unsupported: return .no
        default: return .needsDownload
        }
    }

    @available(macOS 26, *)
    private static func module() async -> SpeechTranscriber? {
        guard let locale = await SpeechTranscriber.supportedLocale(equivalentTo: Locale(identifier: "en-US")) else { return nil }
        return SpeechTranscriber(locale: locale, transcriptionOptions: [], reportingOptions: [], attributeOptions: [.audioTimeRange])
    }

    /// Downloads Apple's speech model first if it is not on this Mac.
    package static func words(of wav: URL) async throws -> [Word] {
        guard #available(macOS 26, *), let module = await module() else { throw RecorderError("Transcripts need macOS 26.") }
        if let request = try await AssetInventory.assetInstallationRequest(supporting: [module]) { try await request.downloadAndInstall() }
        let file = try AVAudioFile(forReading: wav)
        let analyzer = SpeechAnalyzer(modules: [module])
        let heard = Task {
            var out: [Word] = []
            for try await result in module.results where result.isFinal {
                for run in result.text.runs {
                    guard let time = run.audioTimeRange else { continue }
                    out += Transcript.split(String(result.text[run.range].characters), start: time.start.seconds, end: time.end.seconds)
                }
            }
            return out
        }
        do {
            if let last = try await analyzer.analyzeSequence(from: file) {
                try await analyzer.finalizeAndFinish(through: last)
            } else {
                await analyzer.cancelAndFinishNow()
            }
        } catch {
            heard.cancel()
            await analyzer.cancelAndFinishNow()
            throw error
        }
        let words = Transcript.tidy(try await heard.value)
        return (try? Loudness(of: wav).tighten(words)) ?? words
    }
}
