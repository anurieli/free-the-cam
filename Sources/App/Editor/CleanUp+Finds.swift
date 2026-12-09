import Assist
import Document
import Editing
import Foundation
import Render
import Transcription

/// Looking for what to cut without cutting it. What is found goes in the lists, and the person cuts it, or Clean up does.
extension Cleaner {
    /// What the model found, apart from the pauses, which are found in the sound.
    func general(_ request: String, wish: Tidy.Wish, lines: [Tidy.Line], with: CleanUpWith, _ source: Source, progress: @escaping @Sendable (Double) async -> Void) async throws -> ([Timeline.Suggestion], String) {
        var found: [Timeline.Suggestion] = [], aside = ""
        switch with {
        case .plan, .chatgpt, .ollama: found = Tidy.suggestions(try await ClaudeCode.find(request, in: lines, limit: with == .ollama ? Ollama.characters : 200_000, run: source.reader(with), guide: source.guide, progress: progress), of: lines)
        case .claude:
            guard let key = source.key(), !key.isEmpty else { throw Trouble("Add your Anthropic API key in the AI settings, or pick something else there.") }
            found = Tidy.suggestions(try await Claude.find(request, in: lines, key: key, send: source.send, guide: source.guide, progress: progress), of: lines)
        case .mac:
            if let problem = source.problem() {
                guard wish == .tidy else { throw Trouble(problem) }
                found = Tidy.suggestions(Tidy.slips(lines), of: lines)
                aside = " Only repeats, slips, pauses and sure fillers were looked for. " + problem
            } else {
                let all = try await OnThisMac.find(wish, in: lines, ask: source.ask, progress: progress)
                found = Tidy.suggestions(all.picks, of: lines)
                if all.missed > 0 { aside = " It couldn't read \(all.missed) of \(all.asked) lines." }
            }
        }
        return (found, aside)
    }

    // MARK: Who may read by itself

    /// Which model is picked, or the one used until someone picks.
    static func picked(_ defaults: UserDefaults) -> CleanUpWith { defaults.string(forKey: "cleanUpWith").flatMap(CleanUpWith.init(rawValue:)) ?? .first }

    /// Is the switch in Settings on. It starts on.
    static func automatic(_ defaults: UserDefaults) -> Bool { defaults.object(forKey: "findRepeatsAuto") as? Bool ?? true }

    private static let usedKey = "cleanUpUsed"

    /// Clean up or a find has been run with this model, so the person has used it.
    static func markUsed(_ with: CleanUpWith, _ source: Source) {
        var used = source.defaults.stringArray(forKey: usedKey) ?? []
        if !used.contains(with.rawValue) {
            used.append(with.rawValue)
            source.defaults.set(used, forKey: usedKey)
        }
    }

    /// A model that sends the text off this Mac only reads by itself with the switch on, and after the person picked it or used it once.
    static func mayReadByItself(_ with: CleanUpWith, _ source: Source) -> Bool {
        guard with.sendsText else { return true }
        let d = source.defaults
        return automatic(d) && (d.object(forKey: "cleanUpWith") != nil || (d.stringArray(forKey: usedKey) ?? []).contains(with.rawValue))
    }

    // MARK: Looking

    enum Look: Equatable {
        /// Once a take has words: what is missing, and allowed.
        case auto
        /// One kind, the way the person asked.
        case again(ItemKind)
    }

    /// Finds, one at a time. Nothing is cut. When it was not asked for, it is quiet: a failure shows nothing.
    func look(_ what: Look, for edit: EditorModel, _ source: Source = .init()) {
        guard done == nil else { return }
        let with = Self.picked(source.defaults), all = edit.said
        let words = all.filter { $0.cut == nil && !edit.timeline.isCut($0) }, lines = Tidy.lines(words)
        let mark = Edit.Finds.fingerprint(all.map(\.text)), before = edit.finds, explicit = what != .auto
        var kinds: Set<ItemKind> = [], ask = false
        switch what {
        case .auto:
            let local = before?.local != mark
            ask = Self.mayReadByItself(with, source) && before?.ai != mark && failed != mark + with.rawValue
            if local { kinds.insert(.fillers) }
            if ask || (local && before?.ai != mark) { kinds.formUnion([.repeats, .slips]) }
            guard !kinds.isEmpty, !lines.isEmpty else { return }
        case let .again(kind):
            kinds = [kind]
            ask = kind != .fillers
            guard !lines.isEmpty else { return note = "There are no words left to read." }
        }
        note = ""
        done = 0
        if explicit { Self.markUsed(with, source) }
        let slots = Slots(2), first = progress(slots, 0), second = progress(slots, 1), began = Date()
        task = Task { [weak self, weak edit] in
            guard let self, let edit else { return }
            var made: [ItemKind: Int] = [:]
            do {
                var finds = edit.finds ?? Edit.Finds()
                let rate = EditMedia.peakRate, peaks = edit.peaks
                // On this Mac: the rules, and the fillers that are sure.
                if !explicit {
                    var parts: [Timeline.Suggestion]?
                    if kinds.contains(.repeats), before?.ai != mark {
                        parts = Tidy.join(edit.timeline.repeats(in: all, Self.rule(source.defaults)), Tidy.suggestions(Tidy.slips(lines), of: lines))
                    }
                    var fillers: [Timeline.Suggestion]?
                    if kinds.contains(.fillers) {
                        let sounds = await edit.hums()
                        fillers = Fillers.suggestions(Fillers.join([], Fillers.sure(words), in: words.count), sounds: sounds, in: words, Self.strength(source.defaults), breaths: Self.breaths(source.defaults), peaks: peaks, rate: rate)
                    }
                    try Task.checkCancellation()
                    finds.local = mark
                    made = edit.put(repeats: parts?.filter(EditorModel.isRepeat), slips: parts?.filter { !EditorModel.isRepeat($0) }, fillers: fillers, finds: finds)
                }
                // By the model that was picked.
                if ask {
                    let wantRepeats = kinds.contains(.repeats), wantSlips = kinds.contains(.slips)
                    let rules = wantRepeats ? edit.timeline.repeats(in: all, Self.rule(source.defaults)) : []
                    var twiceFound: [Timeline.Suggestion] = [], worked = with == .mac, aside = ""
                    if wantRepeats, with != .mac {
                        let (twice, problem) = try await self.retakes(words, with: with, for: edit, source, progress: first)
                        twiceFound = twice.map { RetakeReader.suggestions($0.found, in: words, peaks: peaks, rate: rate) } ?? []
                        worked = twice != nil
                        aside = problem ?? ""
                    }
                    var general: [Timeline.Suggestion] = []
                    if wantSlips || (wantRepeats && !explicit) {
                        general = try await self.general("", wish: .tidy, lines: lines, with: with, source, progress: second).0
                        if !wantRepeats { worked = true }
                    }
                    try Task.checkCancellation()
                    let parts = Tidy.join(Tidy.join(rules, twiceFound), general)
                    if worked {
                        finds.ai = mark
                        finds.by = with.engine
                    } else if !explicit { failed = mark + with.rawValue }
                    made.merge(edit.put(repeats: wantRepeats ? parts.filter(EditorModel.isRepeat) : nil, slips: wantSlips ? parts.filter { !EditorModel.isRepeat($0) } : nil, fillers: nil, finds: finds)) { $1 }
                    if explicit, !aside.isEmpty { return finish("The pass for what was said twice didn't work: \(aside) Only the repeats found by the words were used.") }
                }
                if explicit, kinds == [.fillers] {
                    if let heard = try await self.read(words, with: with, for: edit, source, progress: first) {
                        try Task.checkCancellation()
                        last = heard
                        let found = Fillers.suggestions(heard.found, sounds: heard.sounds, in: words, Self.strength(source.defaults), breaths: Self.breaths(source.defaults), peaks: peaks, rate: rate)
                        made = edit.put(repeats: nil, slips: nil, fillers: found, finds: nil)
                    }
                }
                let info = source.info(with)
                CleanUpLog.append(CleanUpLog.entry(take: edit.take.name, what: explicit ? "Check again" : "Find by itself", engine: with.engine, model: info.model, effort: info.effort, words: words.count,
                                                   seconds: Date().timeIntervalSince(began), cuts: [], error: nil, notes: made.sorted { $0.key.rawValue < $1.key.rawValue }.map { "\($0.key.rawValue): \($0.value) found" } + (with == .mac ? [] : [source.guide.logNote(Self.actions(for: kinds, ask: ask, explicit: explicit))].compactMap { $0 })), to: source.log)
                finish(explicit ? Self.said(made) + readBy(with, source) : "")
            } catch {
                guard !Task.isCancelled else { return }
                if !explicit { failed = mark + with.rawValue }
                finish(explicit ? ((error as? Trouble)?.errorDescription ?? "That didn't work: \(error.localizedDescription)") : "")
            }
        }
    }

    /// Which of the AI's instructions a look used.
    static func actions(for kinds: Set<ItemKind>, ask: Bool, explicit: Bool) -> [AIAction] {
        (explicit && kinds == [.fillers] ? [.fillers] : []) + (ask && kinds.contains(.repeats) ? [.repeats] : []) + (ask && (kinds.contains(.slips) || kinds.contains(.repeats) && !explicit) ? [.cleanUp] : [])
    }

    private static func said(_ n: [ItemKind: Int]) -> String {
        let count = n.values.reduce(0, +)
        return count == 0 ? "Nothing new was found." : "Found \(count) to look at."
    }

    static func rule(_ d: UserDefaults) -> Repeats.Rule { .init(within: d.object(forKey: "repeatWithin") as? Double ?? 60, alike: d.object(forKey: "repeatAlike") as? Double ?? 0.7) }
    static func strength(_ d: UserDefaults) -> Fillers.Strength { Fillers.Strength(rawValue: d.object(forKey: "fillerStrength") as? Int ?? Fillers.Strength.normal.rawValue) ?? .normal }
    static func breaths(_ d: UserDefaults) -> Bool { d.object(forKey: "keepBreaths") as? Bool ?? true }
}

extension CleanUpWith {
    /// The text of the transcript, and of the script, goes to a company's servers.
    var sendsText: Bool { self == .plan || self == .chatgpt || self == .claude }
}
