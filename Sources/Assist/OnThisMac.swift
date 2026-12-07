import Document
import Editing
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Clean up, with Apple's model. It is small: it does well with one line and a yes or no question, and badly with a list to pick from.
package enum OnThisMac {
    package typealias Answer = @Sendable (_ rules: String, _ question: String) async throws -> Bool

    package struct Found: Sendable {
        package var picks: [Tidy.Pick] = []
        /// Lines it gave no answer about.
        package var missed = 0
        package var asked = 0
    }

    /// nil: it's ready. Otherwise, what to do about it.
    package static var problem: String? {
        #if canImport(FoundationModels)
        guard #available(macOS 26, *) else { return "Apple's AI needs macOS 26." }
        switch SystemLanguageModel.default.availability {
        case .available: return nil
        case .unavailable(.appleIntelligenceNotEnabled): return "Turn on Apple Intelligence in System Settings to use Apple's AI."
        case .unavailable(.modelNotReady): return "This Mac is still getting Apple's AI ready. Try again later."
        case .unavailable: return "This Mac can't run Apple's AI."
        }
        #else
        return "Apple's AI needs macOS 26."
        #endif
    }

    package static let ask: Answer = { rules, question in
        #if canImport(FoundationModels)
        if #available(macOS 26, *) {
            // Cleaning up what someone said, whatever it's about.
            let session = LanguageModelSession(model: SystemLanguageModel(guardrails: .permissiveContentTransformations), instructions: rules)
            let said = try await session.respond(to: question, options: .init(sampling: .greedy, maximumResponseTokens: 4)).content.lowercased()
            if said.hasPrefix("yes") { return true }
            if said.hasPrefix("no") { return false }
            throw Trouble("no answer")
        }
        #endif
        throw Trouble(problem ?? "Apple's AI isn't there.")
    }

    package static func find(_ wish: Tidy.Wish, in lines: [Tidy.Line], ask: Answer, progress: @Sendable (Double) async -> Void) async throws -> Found {
        var out = Found(), yes: [Int] = [], unknown: Set<Int> = []
        let rules: String, question: String
        switch wish {
        case .tidy:
            rules = "You decide whether a line from a spoken video is about the filming itself. Answer yes or no. Most lines are not."
            question = "Is the speaker talking about the camera, the filming, or an interruption in the room?"
        case let .cut(subject), let .keep(subject):
            rules = "You decide whether a line from a spoken video is about a subject. Answer yes or no. Most lines are not."
            question = "Does this line talk about \(subject.replacingOccurrences(of: "\\bmy\\b", with: "the speaker's", options: [.regularExpression, .caseInsensitive]))?"
        }
        for (i, line) in lines.enumerated() {
            try Task.checkCancellation()
            out.asked += 1
            do {
                if try await ask(rules, "Line: \"\(line.text)\"\n\n\(question) Answer yes or no.") { yes.append(i) }
            } catch is CancellationError { throw CancellationError() } catch {
                out.missed += 1
                unknown.insert(i)
            }
            await progress(Double(i + 1) / Double(lines.count))
        }
        if out.missed > 0, out.missed == out.asked { throw Trouble("Apple's AI gave no answers. Try again later, or use Claude.") }
        switch wish {
        case .tidy:
            let slips = Tidy.slips(lines), taken = Set(slips.map(\.first))
            out.picks = slips + Tidy.runs(yes.filter { !taken.contains($0) }, reason: "About the filming")
        case let .cut(subject): out.picks = Tidy.runs(yes, reason: "About \(subject)")
        case let .keep(subject):
            guard !yes.isEmpty else { throw Trouble("Nothing about \(subject) was found, so nothing is suggested.") }
            out.picks = Tidy.runs(lines.indices.filter { !yes.contains($0) && !unknown.contains($0) }, reason: "Not about \(subject)")
        }
        return out
    }
}

/// Something to tell the person, in their words.
package struct Trouble: LocalizedError, Equatable {
    package let errorDescription: String?
    package init(_ text: String) { errorDescription = text }
}
