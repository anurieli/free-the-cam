import Assist
import Document
import Editing
import Render
import SwiftUI
import Transcription

/// Which model Clean up asks.
enum CleanUpWith: String, CaseIterable {
    case plan, chatgpt, ollama, mac, claude

    var label: String {
        switch self {
        case .plan: return "Claude, with your Claude plan"
        case .chatgpt: return "ChatGPT, with your ChatGPT plan"
        case .ollama: return "Ollama (free, on this Mac)"
        case .claude: return "Claude, with an API key"
        case .mac: return "Apple's AI (free, on this Mac)"
        }
    }

    var short: String {
        switch self {
        case .plan: return "your Claude plan"
        case .chatgpt: return "your ChatGPT plan"
        case .ollama: return "Ollama"
        case .mac: return "Apple's AI"
        case .claude: return "your Claude key"
        }
    }

    var name: String { self == .chatgpt ? "ChatGPT" : self == .ollama ? "Ollama" : self == .mac ? "Apple's AI" : "Claude" }

    /// For the log.
    var engine: String {
        switch self {
        case .plan: return "Claude plan"
        case .chatgpt: return "ChatGPT plan"
        case .ollama: return "Ollama"
        case .mac: return "Apple's AI"
        case .claude: return "Claude key"
        }
    }

    /// What it uses until someone picks.
    static let first: Self = ClaudeCode.program == nil ? .mac : .plan

    var fine: String {
        switch self {
        case .mac: return "Read by Apple's AI on this Mac. Nothing leaves it."
        case .ollama: return "Read by your own model in Ollama, on this Mac. Nothing leaves it."
        case .chatgpt: return "Read by ChatGPT, through Codex and your ChatGPT plan. The text of the transcript, and of your script if you had one, is sent to OpenAI, not your video or sound."
        case .plan: return "Read by Claude, through Claude Code and your Claude plan. The text of the transcript, and of your script if you had one, is sent to Anthropic, not your video or sound."
        case .claude: return "Read by Claude, with your API key. The text of the transcript, and of your script if you had one, is sent to Anthropic, not your video or sound."
        }
    }
}

/// Reads a take's transcript and cuts what it finds. How far it is changes often, so it's apart from the editor.
@MainActor
final class Cleaner: ObservableObject {
    /// From 0 to 1. nil: it isn't running.
    @Published private(set) var done: Double?
    @Published private(set) var note = ""
    private var task: Task<Void, Never>?

    /// Where the answers come from. Tests answer themselves.
    struct Source {
        var ask = OnThisMac.ask
        var problem: () -> String? = { OnThisMac.problem }
        var send = Claude.send
        var key: () -> String? = { ClaudeKey.read() }
        var run = ClaudeCode.run
        var chatgpt = Codex.run
        var ollama = Ollama.run(model: UserDefaults.standard.string(forKey: "ollamaModel") ?? "")
        /// Where the run log goes.
        var log = CleanUpLog.url
        /// The lines of the take's prompter script, if it had one.
        var script: (URL) -> [String]? = { Take.load(for: $0)?.script?.lines }
        /// Which model read, if it's known.
        var info: (CleanUpWith) -> (model: String?, effort: String?) = Source.known
        /// Something to tell the person once, like a model that was swapped.
        var notice: () -> String? = { Codex.Memory.shared.notice() }

        /// The one that was picked. `deep` is for reading all of it for what was said twice.
        func reader(_ with: CleanUpWith, deep: Bool = false) throws -> ClaudeCode.Run {
            if with == .plan { return run }
            if with == .chatgpt { return chatgpt }
            if with == .ollama { return ollama }
            guard let key = key(), !key.isEmpty else { throw Trouble("Add your Anthropic API key in the AI settings, or pick something else there.") }
            return Claude.run(key: key, send: send, effort: deep ? "high" : "medium")
        }

        static func known(_ with: CleanUpWith) -> (model: String?, effort: String?) {
            switch with {
            case .chatgpt: return (Codex.Memory.shared.last?.model, Codex.Memory.shared.last?.effort)
            case .plan: return (ClaudeCode.last?.model, ClaudeCode.last?.effort)
            case .claude: return (Claude.last?.model, Claude.last?.effort)
            case .ollama: return ((UserDefaults.standard.string(forKey: "ollamaModel") ?? "").isEmpty ? nil : UserDefaults.standard.string(forKey: "ollamaModel"), nil)
            case .mac: return (nil, nil)
            }
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        done = nil
        note = ""
    }

    /// How far each of the readings that run together is.
    private final class Slots: @unchecked Sendable {
        private let lock = NSLock()
        private var values: [Double]
        init(_ count: Int) { values = Array(repeating: 0, count: count) }
        func set(_ i: Int, _ p: Double) -> Double { lock.withLock { values[i] = p; return values.reduce(0, +) / Double(values.count) } }
    }

    private func progress(_ slots: Slots, _ i: Int) -> @Sendable (Double) async -> Void { { [weak self] p in await self?.reached(slots.set(i, p)) } }

    /// "Read by ChatGPT (gpt-x, high)."
    private func readBy(_ with: CleanUpWith, _ source: Source) -> String {
        let i = source.info(with), extra = [i.model, i.effort].compactMap { $0 }.joined(separator: ", ")
        return " Read by \(with.name)" + (with == .mac || extra.isEmpty ? "" : " (\(extra))") + "." + (source.notice().map { " " + $0 } ?? "")
    }

    private func record(_ what: String, _ with: CleanUpWith, _ edit: EditorModel, _ source: Source, words: [Word], began: Date, parts: [Timeline.Suggestion] = [], fillers: [Timeline.Suggestion] = [], error: String? = nil, notes: [String] = []) {
        let i = source.info(with)
        func cut(_ s: Timeline.Suggestion, _ kind: String) -> CleanUpLog.Cut {
            .init(start: s.range.start, end: s.range.end, kind: kind, reason: s.hint.reason, words: CleanUpLog.said(words, from: s.range.start, to: s.range.end))
        }
        let cuts = (parts.map { cut($0, EditorModel.isRepeat($0) ? "repeat" : "slip") } + fillers.map { cut($0, "filler") }).sorted { $0.start < $1.start }
        CleanUpLog.append(CleanUpLog.entry(take: edit.take.name, what: what, engine: with.engine, model: i.model, effort: i.effort, words: words.count,
                                           seconds: Date().timeIntervalSince(began), cuts: cuts, error: error, notes: notes), to: source.log)
    }

    /// What was said twice, read by the model, and why it didn't work if it didn't. Never throws except when stopped.
    private func retakes(_ words: [Word], with: CleanUpWith, for edit: EditorModel, _ source: Source, progress: @escaping @Sendable (Double) async -> Void) async throws -> (RetakeReader.Result?, String?) {
        guard with != .mac else { return (nil, nil) }
        do {
            let result = try await RetakeReader.read(words, script: source.script(edit.take.movie), run: source.reader(with, deep: true), size: with == .ollama ? Ollama.words : RetakeReader.words,
                                                      check: with != .ollama, progress: progress)
            return (result, nil)
        } catch is CancellationError { throw CancellationError() } catch {
            return (nil, (error as? Trouble)?.errorDescription ?? error.localizedDescription)
        }
    }

    private func retakeNotes(_ r: RetakeReader.Result?, _ problem: String?) -> (aside: String, notes: [String]) {
        if let problem { return (" The pass for what was said twice didn't work: \(problem) Only the repeats found by the words were used.", ["said twice: error: \(problem)"]) }
        guard let r else { return ("", []) }
        return (r.checked ? "" : " The cuts weren't checked a second time.", ["said twice: \(r.found.count) found, " + (r.checked ? "checked" : "not checked")])
    }

    func start(_ request: String, with: CleanUpWith, for edit: EditorModel, _ source: Source = .init()) {
        guard done == nil else { return }
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines), wish = Tidy.Wish(request)
        let words = edit.said.filter { $0.cut == nil && !edit.timeline.isCut($0) }, lines = Tidy.lines(words)
        guard !lines.isEmpty else { return note = "There are no words left to read." }
        note = ""
        done = 0
        let whole = request.isEmpty, slots = Slots(whole ? 3 : 1), began = Date()
        let progress = progress(slots, 0), fillerProgress = self.progress(slots, 1), retakeProgress = self.progress(slots, 2)
        task = Task { [weak self, weak edit] in
            do {
                guard let self, let edit else { return }
                async let also = whole ? self.read(words, with: with, for: edit, source, progress: fillerProgress) : nil
                async let twiceRead = whole ? self.retakes(words, with: with, for: edit, source, progress: retakeProgress) : (nil, nil)
                var found: [Timeline.Suggestion] = [], aside = ""
                switch with {
                case .plan, .chatgpt, .ollama: found = Tidy.suggestions(try await ClaudeCode.find(request, in: lines, limit: with == .ollama ? Ollama.characters : 200_000, run: source.reader(with), progress: progress), of: lines)
                case .claude:
                    guard let key = source.key(), !key.isEmpty else { throw Trouble("Add your Anthropic API key in the AI settings, or pick something else there.") }
                    found = Tidy.suggestions(try await Claude.find(request, in: lines, key: key, send: source.send, progress: progress), of: lines)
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
                let defaults = UserDefaults.standard
                var out = EditorModel.Found(parts: found), notes: [String] = []
                if whole {
                    let rules = edit.timeline.repeats(in: edit.said, .init(within: defaults.object(forKey: "repeatWithin") as? Double ?? 60, alike: defaults.object(forKey: "repeatAlike") as? Double ?? 0.7))
                    let (twice, problem) = try await twiceRead
                    let extra = self.retakeNotes(twice, problem)
                    aside += extra.aside
                    notes += extra.notes
                    let ai = twice.map { RetakeReader.suggestions($0.found, in: words, peaks: edit.peaks, rate: EditMedia.peakRate) } ?? []
                    out.parts = Tidy.join(Tidy.join(rules, ai), found)
                    out.pause = PauseRule(defaults)
                    if let heard = try await also {
                        self.last = heard
                        aside += heard.aside
                        let strength = Fillers.Strength(rawValue: defaults.object(forKey: "fillerStrength") as? Int ?? Fillers.Strength.normal.rawValue) ?? .normal
                        out.fillers = Fillers.suggestions(heard.found, sounds: heard.sounds, in: words, strength, breaths: defaults.object(forKey: "keepBreaths") as? Bool ?? true, peaks: edit.peaks, rate: EditMedia.peakRate)
                    }
                }
                try Task.checkCancellation()
                let n = edit.cut(out, "Clean Up")
                let said = [(ItemKind.repeats, "repeat", "repeats"), (.pauses, "pause", "pauses"), (.fillers, "filler", "fillers"), (.slips, "slip", "slips")].compactMap { kind, one, many in
                    (n[kind] ?? 0) == 0 ? nil : "\(n[kind] ?? 0) \(n[kind] == 1 ? one : many)"
                }
                if (n[edit.kind] ?? 0) == 0, let first = ItemKind.cutting.first(where: { (n[$0] ?? 0) > 0 }) { edit.show(first) }
                self.record("Clean Up", with, edit, source, words: words, began: began, parts: out.parts, fillers: out.fillers, notes: notes)
                self.finish((said.isEmpty ? "Nothing to cut was found." : "Cut \(said.formatted(.list(type: .and).locale(.init(identifier: "en_US")))). Cmd Z brings it all back.") + self.readBy(with, source) + aside)
            } catch {
                guard !Task.isCancelled else { return }
                let why = (error as? Trouble)?.errorDescription ?? "That didn't work: \(error.localizedDescription)"
                if let self, let edit { self.record("Clean Up", with, edit, source, words: words, began: began, error: why) }
                self?.finish(why)
            }
        }
    }

    /// Cuts what was said twice, with the rules and, if a model that reads is picked, with it.
    func repeats(_ rule: Repeats.Rule, with: CleanUpWith, for edit: EditorModel, _ source: Source = .init()) {
        guard done == nil else { return }
        let words = edit.said.filter { $0.cut == nil && !edit.timeline.isCut($0) }
        guard !words.isEmpty else { return note = "There are no words left to read." }
        note = ""
        let rules = edit.timeline.repeats(in: edit.said, rule), began = Date()
        func cutAll(_ ai: [Timeline.Suggestion], _ extra: (aside: String, notes: [String]), _ me: Cleaner) {
            let parts = Tidy.join(rules, ai), n = edit.cut(.init(parts: parts), "Cut Repeats")[.repeats] ?? 0
            me.record("Cut Repeats", with, edit, source, words: words, began: began, parts: parts, notes: extra.notes)
            me.finish((n == 0 ? "Nothing said twice was found." : "Cut \(n) \(n == 1 ? "repeat" : "repeats"). Cmd Z brings \(n == 1 ? "it" : "them") back.") + (with == .mac ? "" : me.readBy(with, source)) + extra.aside)
        }
        guard with != .mac else { return cutAll([], ("", []), self) }
        done = 0
        let slots = Slots(1), progress = progress(slots, 0)
        task = Task { [weak self, weak edit] in
            do {
                guard let self, let edit else { return }
                let (twice, problem) = try await self.retakes(words, with: with, for: edit, source, progress: progress)
                try Task.checkCancellation()
                cutAll(twice.map { RetakeReader.suggestions($0.found, in: words, peaks: edit.peaks, rate: EditMedia.peakRate) } ?? [], self.retakeNotes(twice, problem), self)
            } catch {
                guard !Task.isCancelled else { return }
                let why = (error as? Trouble)?.errorDescription ?? "That didn't work: \(error.localizedDescription)"
                if let self, let edit { self.record("Cut Repeats", with, edit, source, words: words, began: began, error: why) }
                self?.finish(why)
            }
        }
    }

    private typealias Heard = (key: String, found: [Fillers.Found], sounds: [Timeline.Range], aside: String)
    /// What was found the last time, so another strength needs no reading.
    private var last: Heard?

    private func key(_ words: [Word], _ with: CleanUpWith) -> String {
        with.rawValue + (UserDefaults.standard.string(forKey: "ollamaModel") ?? "") + words.map { "\($0.start)\($0.text)" }.joined()
    }

    private func read(_ words: [Word], with: CleanUpWith, for edit: EditorModel, _ source: Source, progress: (@Sendable (Double) async -> Void)?) async throws -> Heard? {
        let progress = progress ?? { _ in }
        let sounds = await edit.hums()
        var found: [Fillers.Found], aside = ""
        if with == .mac {
            if let problem = source.problem() {
                found = Fillers.maybe(words).map { .init(first: $0.lowerBound, last: $0.upperBound - 1, reason: "May mean something, so listen first", level: 3) }
                aside = " Only a list of words was used. " + problem
            } else {
                found = try await FillerReader.mac(words, ask: source.ask, progress: progress)
            }
        } else {
            found = try await FillerReader.read(words, run: source.reader(with), size: with == .ollama ? Ollama.words : 1500, progress: progress)
        }
        return (key(words, with), Fillers.join(found, Fillers.sure(words), in: words.count), sounds, aside)
    }

    /// Cuts fillers.
    func fillers(_ strength: Fillers.Strength, breaths: Bool, with: CleanUpWith, for edit: EditorModel, _ source: Source = .init()) {
        guard done == nil else { return }
        let words = edit.said.filter { $0.cut == nil && !edit.timeline.isCut($0) }, began = Date()
        guard !words.isEmpty else { return note = "There are no words left to read." }
        func put(_ heard: Heard) {
            last = heard
            let all = Fillers.suggestions(heard.found, sounds: heard.sounds, in: words, strength, breaths: breaths, peaks: edit.peaks, rate: EditMedia.peakRate)
            let n = edit.cut(.init(fillers: all), "Cut Fillers")[.fillers] ?? 0
            record("Cut Fillers", with, edit, source, words: words, began: began, fillers: all)
            finish((n == 0 ? "No fillers were found." : "Cut \(n) \(n == 1 ? "filler" : "fillers"). Cmd Z brings \(n == 1 ? "it" : "them") back.") + readBy(with, source) + heard.aside)
        }
        if let last, last.key == key(words, with) { return put(last) }
        note = ""
        done = 0
        let progress = progress(Slots(1), 0)
        task = Task { [weak self] in
            do {
                guard let self, let heard = try await self.read(words, with: with, for: edit, source, progress: progress) else { return }
                try Task.checkCancellation()
                put(heard)
            } catch {
                guard !Task.isCancelled else { return }
                let why = (error as? Trouble)?.errorDescription ?? "That didn't work: \(error.localizedDescription)"
                if let self { self.record("Cut Fillers", with, edit, source, words: words, began: began, error: why) }
                self?.finish(why)
            }
        }
    }

    private func reached(_ p: Double) { if done != nil { done = p } }

    private func finish(_ text: String) {
        done = nil
        task = nil
        note = text
    }
}

extension PauseRule {
    /// What was picked under Pauses.
    init(_ defaults: UserDefaults) {
        self.init(atLeast: defaults.object(forKey: "pauseLength") as? Double ?? 0.7,
                  leave: defaults.bool(forKey: "pauseRemove") ? Self.remove : defaults.object(forKey: "pauseLeave") as? Double ?? 0.2)
    }
}

/// Under Pauses.
struct PauseTools: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel
    @AppStorage("pauseLength") private var length = 0.7
    @AppStorage("pauseLeave") private var leave = 0.2
    @AppStorage("pauseRemove") private var remove = false
    /// While the slider moves.
    @State private var sliding: Double?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Pauses this long or longer").font(.system(size: 12))
            HStack(spacing: 8) {
                // The low end is where it matters.
                Slider(value: Binding(get: { log(sliding ?? length) }, set: { sliding = (exp($0) * 20).rounded() / 20 }), in: log(0.2)...log(5)) { if !$0, let new = sliding { length = new; sliding = nil } }
                    .controlSize(.small).howTo("Cut long pauses", "How long a silence has to be.").accessibilityLabel("How long a pause has to be")
                seconds(Binding(get: { sliding ?? length }, set: { length = min(max($0, PauseRule.shortest), 60) }), "How long a pause has to be, in seconds")
            }
            HStack(spacing: 8) {
                Picker("", selection: $remove) {
                    Text("Shorten to").tag(false)
                    Text("Remove").tag(true)
                }
                .pickerStyle(.segmented).labelsHidden().fixedSize().accessibilityLabel("What happens to a pause")
                .howTo("Shorten or remove")
                if !remove { seconds(Binding(get: { leave }, set: { leave = min(max($0, PauseRule.remove), 5) }), "How much of a pause stays, in seconds") }
            }
            let rule = PauseRule(atLeast: length, leave: remove ? PauseRule.remove : leave), found = edit.pauses(rule), saved = found.reduce(0) { $0 + $1.length }
            Button(found.isEmpty ? "No pauses that long" : "Cut \(found.count) \(found.count == 1 ? "pause" : "pauses") (\(String(format: "%.1f s", saved)))") {
                let n = edit.cutPauses(rule)
                model.say("Cut \(n) \(n == 1 ? "pause" : "pauses"), \(String(format: "%.1f", saved)) seconds")
            }
            .disabled(found.isEmpty).howTo("Cut long pauses")
        }
        .focusable(false)
    }

    private func seconds(_ value: Binding<Double>, _ name: String) -> some View {
        HStack(spacing: 4) {
            TextField("", value: value, format: .number.precision(.fractionLength(0...2)))
                .textFieldStyle(.roundedBorder).frame(width: 48).multilineTextAlignment(.trailing).monospacedDigit()
                .help(name + ".").accessibilityLabel(name)
            Text("s").foregroundStyle(.secondary)
        }
        .font(.system(size: 12))
    }
}

/// The Clean up button, and what to tell it.
struct CleanUpTools: View {
    @ObservedObject var edit: EditorModel
    @ObservedObject var cleaner: Cleaner
    @AppStorage("cleanUpWith") private var with = CleanUpWith.first
    @State private var request = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Flow {
                if cleaner.done != nil {
                    Button("Stop") { cleaner.stop() }.howTo("Clean up", "Stops reading. Nothing is cut.")
                } else {
                    Button("Clean up", action: go).buttonStyle(.borderedProminent).howTo("Clean up")
                }
                AISettingsButton { Text("Uses \(with.short)") }
                    .howTo("Pick who cleans up", "Opens the AI settings, where you pick Claude, ChatGPT, Ollama or Apple's AI.")
            }
            TextField("Or say what to cut", text: $request, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4).font(.system(size: 13))
                .howTo("Tell it what to cut")
                .onSubmit(go)
            ReaderState(cleaner: cleaner, with: with)
        }
    }

    private func go() { cleaner.start(request, with: with, for: edit) }
}

/// How far it is, what came of it, and who reads.
struct ReaderState: View {
    @ObservedObject var cleaner: Cleaner
    let with: CleanUpWith

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let done = cleaner.done {
                // The others take one long think.
                if with == .mac || with == .ollama { ProgressView(value: done) { Text("Reading what you said...").font(.system(size: 12)) } } else {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("\(with.name) is reading...").font(.system(size: 12)) }
                }
            }
            if !cleaner.note.isEmpty {
                Text(cleaner.note).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                if with != .mac { ShowLog().controlSize(.small) }
            }
            Text(with.fine)
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// Under Repeats.
struct RepeatTools: View {
    @ObservedObject var edit: EditorModel
    @ObservedObject var cleaner: Cleaner
    @AppStorage("cleanUpWith") private var with = CleanUpWith.first
    @AppStorage("repeatWithin") private var within = 60.0
    @AppStorage("repeatAlike") private var alike = 0.7
    @State private var rules = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Flow {
                if cleaner.done != nil {
                    Button("Stop") { cleaner.stop() }.howTo("Cut repeats", "Stops reading. Nothing is cut.")
                } else {
                    Button("Cut repeats") { cleaner.repeats(.init(within: within, alike: alike), with: with, for: edit) }.howTo("Cut repeats")
                }
                Button { rules = true } label: { Image(systemName: "gearshape") }
                    .howTo("Cut repeats", "How close together, and how alike, two tries have to be.").accessibilityLabel("Repeat settings")
                    .popover(isPresented: $rules, arrowEdge: .leading) {
                        VStack(alignment: .leading, spacing: 12) {
                            Stepper("Within \(Int(within)) seconds", value: $within, in: 10...300, step: 10)
                            Stepper("\(Int((alike * 100).rounded()))% the same words", value: $alike, in: 0.5...1, step: 0.05)
                            AISettingsButton { Text("AI settings...") }
                        }
                        .padding(16)
                    }
            }
            ReaderState(cleaner: cleaner, with: with)
        }
    }
}

/// Under Fillers.
struct FillerTools: View {
    @ObservedObject var edit: EditorModel
    @ObservedObject var cleaner: Cleaner
    @AppStorage("cleanUpWith") private var with = CleanUpWith.first
    @AppStorage("fillerStrength") private var strength = Fillers.Strength.normal.rawValue
    @AppStorage("keepBreaths") private var breaths = true

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Picker("", selection: $strength) {
                Text("Light").tag(Fillers.Strength.light.rawValue)
                Text("Normal").tag(Fillers.Strength.normal.rawValue)
                Text("Tight").tag(Fillers.Strength.tight.rawValue)
            }
            .pickerStyle(.segmented).labelsHidden().accessibilityLabel("How many fillers to cut").howTo("How tight")
            Toggle("Keep breaths", isOn: $breaths).howTo("Keep breaths")
            Flow {
                if cleaner.done != nil {
                    Button("Stop") { cleaner.stop() }.howTo("Cut fillers", "Stops reading. Nothing is cut.")
                } else {
                    Button("Cut fillers") { cleaner.fillers(.init(rawValue: strength) ?? .normal, breaths: breaths, with: with, for: edit) }.howTo("Cut fillers")
                }
                AISettingsButton { Text("Uses \(with.short)") }
                    .howTo("Pick who cleans up", "Opens the AI settings, where you pick Claude, ChatGPT, Ollama or Apple's AI.")
            }
            ReaderState(cleaner: cleaner, with: with)
        }
    }
}

/// In Settings.
struct CleanUpSettings: View {
    @AppStorage("cleanUpWith") private var with = CleanUpWith.first
    @AppStorage("claudeModel") private var claudeModel = "opus"
    @AppStorage("claudeKeyModel") private var keyModel = Claude.keyModels[0].id
    @State private var key = ""
    @State private var there = false
    @State private var problem = ""

    var body: some View {
        Picker("Clean up and fillers use", selection: $with) {
            ForEach(CleanUpWith.allCases.filter { $0 != .claude }, id: \.self) { Text($0.label).tag($0) }
            Divider()
            Text(CleanUpWith.claude.label).tag(CleanUpWith.claude)
        }
            .help("Who reads your transcript and finds what to cut.")
        if with == .mac {
            Text(OnThisMac.problem ?? "Apple's AI. It finds repeats, slips and one subject you name. Nothing leaves this Mac.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if with == .chatgpt {
            Text(Codex.program == nil ? "This needs Codex, OpenAI's program, on this Mac. In Terminal, type brew install codex, then codex login, and sign in with ChatGPT."
                 : "Uses Codex, which is on this Mac, and the ChatGPT plan it's signed in with. No key needed, and it counts toward your plan's limits. The text of the transcript, and of your script if you had one, is sent to OpenAI, not your video or sound.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if Codex.program != nil { CodexModelPicker() }
        } else if with == .ollama {
            OllamaSettings()
        } else if with == .plan {
            Text(ClaudeCode.program == nil ? "This needs Claude Code on this Mac. Install it from claude.com/claude-code and sign in."
                 : "Uses Claude Code, which is on this Mac, and the Claude plan it's signed in with. No key needed, and it counts toward your plan's limits. The text of the transcript, and of your script if you had one, is sent to Anthropic, not your video or sound.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if ClaudeCode.program != nil {
                Picker("Claude model", selection: $claudeModel) {
                    ForEach(ClaudeCode.models, id: \.self) { Text($0.capitalized).tag($0) }
                }
                .help("Which Claude reads your transcript. Opus finds the most.")
            }
        } else {
            Picker("Claude model", selection: $keyModel) {
                ForEach(Claude.keyModels, id: \.id) { Text($0.name).tag($0.id) }
            }
            .help("Which Claude reads your transcript. Opus finds the most.")
            LabeledContent("Anthropic API key") {
                HStack {
                    if there { Text("Saved in your keychain").foregroundStyle(.secondary) } else {
                        SecureField("", text: $key).labelsHidden().frame(width: 220).onSubmit(save).help("Paste your key from the Claude Console here.").accessibilityLabel("Anthropic API key")
                    }
                    if there {
                        Button("Remove") { ClaudeKey.save(""); there = false }.help("Takes the key out of your keychain.")
                    } else {
                        Button("Save", action: save).disabled(key.isEmpty).help("Keeps the key in your keychain.")
                    }
                }
            }
            if !problem.isEmpty { Text(problem).font(.callout).foregroundStyle(.yellow) }
            Text("Better with rambles, tangents and longer requests. The text of the transcript, and of your script if you had one, is sent to Anthropic, not your video or sound, and Anthropic charges your key. Make one at platform.claude.com.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .onAppear { there = ClaudeKey.there }
        }
        LabeledContent("Run log") { ShowLog() }
        Text("Every Clean Up, Cut Fillers and Cut Repeats adds what it found and which model read it. It stays on this Mac.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func save() {
        guard !key.isEmpty else { return }
        there = ClaudeKey.save(key)
        problem = there ? "" : "The key couldn't be saved in your keychain."
        if there { key = "" }
    }
}

/// The models Codex offers.
struct CodexModelPicker: View {
    @AppStorage("codexModel") private var model = Codex.best
    @State private var models: [Codex.Model] = []

    var body: some View {
        Picker("ChatGPT model", selection: $model) {
            Text(Codex.best).tag(Codex.best)
            ForEach(models.map(\.slug), id: \.self) { Text($0).tag($0) }
            if model != Codex.best, !models.contains(where: { $0.slug == model }) { Text(model).tag(model) }
        }
        .help("Which model Codex uses. Best available uses the one in your Codex settings, or the best one it offers.")
        .task { models = await Codex.listed() }
    }
}

/// Shows the run log in Finder.
struct ShowLog: View {
    var body: some View {
        Button("Show log") {
            if FileManager.default.fileExists(atPath: CleanUpLog.url.path) { NSWorkspace.shared.activateFileViewerSelecting([CleanUpLog.url]) } else {
                try? FileManager.default.createDirectory(at: CleanUpLog.url.deletingLastPathComponent(), withIntermediateDirectories: true)
                NSWorkspace.shared.open(CleanUpLog.url.deletingLastPathComponent())
            }
        }
        .howTo("Show the run log")
    }
}

struct OllamaSettings: View {
    @AppStorage("ollamaModel") private var model = ""
    @State private var models: [String]?
    @State private var looked = false

    var body: some View {
        Group {
            if let models, !models.isEmpty {
                Picker("Ollama model", selection: $model) {
                    ForEach(models, id: \.self) { Text($0).tag($0) }
                }
                .help("Which of your Ollama models reads the transcript.")
            }
            Text(!looked ? "Looking for Ollama..." : models == nil ? "Ollama isn't open. Open it, then come back here." : models == [] ? "Ollama has no models yet. Get one in Ollama first."
                 : "Free, and nothing leaves this Mac. It needs no training, but it's slower and misses more than Claude or ChatGPT.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .task { await look() }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in Task { await look() } }
    }

    private func look() async {
        models = await Ollama.models()
        looked = true
        if let models, !models.isEmpty, !models.contains(model) { model = models[0] }
    }
}
