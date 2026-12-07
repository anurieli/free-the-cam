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

    var name: String { self == .chatgpt ? "ChatGPT" : self == .ollama ? "Ollama" : "Claude" }

    /// What it uses until someone picks.
    static let first: Self = ClaudeCode.program == nil ? .mac : .plan

    var fine: String {
        switch self {
        case .mac: return "Read by Apple's AI on this Mac. Nothing leaves it."
        case .ollama: return "Read by your own model in Ollama, on this Mac. Nothing leaves it."
        case .chatgpt: return "Read by ChatGPT, through Codex and your ChatGPT plan. The transcript's text is sent to OpenAI, not your video or sound."
        case .plan: return "Read by Claude, through Claude Code and your Claude plan. The transcript's text is sent to Anthropic, not your video or sound."
        case .claude: return "Read by Claude, with your API key. The transcript's text is sent to Anthropic, not your video or sound."
        }
    }
}

/// Reads a take's transcript and suggests cuts. How far it is changes often, so it's apart from the editor.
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

        /// The one that was picked.
        func reader(_ with: CleanUpWith) throws -> ClaudeCode.Run {
            if with == .plan { return run }
            if with == .chatgpt { return chatgpt }
            if with == .ollama { return ollama }
            guard let key = key(), !key.isEmpty else { throw Trouble("Add your Anthropic API key in the AI settings, or pick something else there.") }
            return Claude.run(key: key, send: send)
        }
    }

    func stop() {
        task?.cancel()
        task = nil
        done = nil
        note = ""
    }

    func start(_ request: String, with: CleanUpWith, for edit: EditorModel, _ source: Source = .init()) {
        guard done == nil else { return }
        let request = request.trimmingCharacters(in: .whitespacesAndNewlines), wish = Tidy.Wish(request)
        let words = edit.said.filter { $0.cut == nil && !edit.timeline.isCut($0) }, lines = Tidy.lines(words)
        guard !lines.isEmpty else { return note = "There are no words left to read." }
        note = ""
        done = 0
        let progress: @Sendable (Double) async -> Void = { [weak self] p in await self?.reached(p) }
        task = Task { [weak self, weak edit] in
            var found: [Timeline.Suggestion] = [], aside = ""
            do {
                switch with {
                case .plan, .chatgpt, .ollama: found = Tidy.suggestions(try await ClaudeCode.find(request, in: lines, limit: with == .ollama ? Ollama.characters : 200_000, run: source.reader(with), progress: progress), of: lines)
                case .claude:
                    guard let key = source.key(), !key.isEmpty else { throw Trouble("Add your Anthropic API key in the AI settings, or pick something else there.") }
                    found = Tidy.suggestions(try await Claude.find(request, in: lines, key: key, send: source.send, progress: progress), of: lines)
                case .mac:
                    if let problem = source.problem() {
                        guard wish == .tidy else { throw Trouble(problem) }
                        found = Tidy.suggestions(Tidy.slips(lines), of: lines)
                        aside = " Only repeats and slips were looked for. " + problem
                    } else {
                        let all = try await OnThisMac.find(wish, in: lines, ask: source.ask, progress: progress)
                        found = Tidy.suggestions(all.picks, of: lines)
                        if all.missed > 0 { aside = " It couldn't read \(all.missed) of \(all.asked) lines." }
                    }
                    if wish == .tidy, let edit { found = Tidy.join(edit.timeline.repeats(in: edit.said, .init()), found) }
                }
                try Task.checkCancellation()
                guard let self, let edit else { return }
                let n = edit.suggest(found, why: ItemKind.suggested.why)
                self.finish((n == 0 ? "Nothing to cut was found." : "\(n) \(n == 1 ? "part" : "parts") to check. Nothing is cut yet.") + " Read by \(with.short)." + aside)
            } catch {
                guard !Task.isCancelled else { return }
                self?.finish((error as? Trouble)?.errorDescription ?? "That didn't work: \(error.localizedDescription)")
            }
        }
    }

    /// What was found the last time, so another strength needs no reading.
    private var last: (key: String, found: [Fillers.Found], sounds: [Timeline.Range], aside: String)?

    /// Suggests cutting fillers.
    func fillers(_ strength: Fillers.Strength, breaths: Bool, with: CleanUpWith, for edit: EditorModel, _ source: Source = .init()) {
        guard done == nil else { return }
        let words = edit.said.filter { $0.cut == nil && !edit.timeline.isCut($0) }
        guard !words.isEmpty else { return note = "There are no words left to read." }
        let key = with.rawValue + (UserDefaults.standard.string(forKey: "ollamaModel") ?? "") + words.map { "\($0.start)\($0.text)" }.joined()
        func put(_ found: [Fillers.Found], _ sounds: [Timeline.Range], _ aside: String) {
            let all = Fillers.suggestions(found, sounds: sounds, in: words, strength, breaths: breaths, peaks: edit.peaks, rate: EditMedia.peakRate)
            let n = edit.suggest(all, why: ItemKind.fillers.why)
            finish((n == 0 ? "No fillers were found." : "\(n) to check. Nothing is cut yet.") + aside)
        }
        if let last, last.key == key { return put(last.found, last.sounds, last.aside) }
        note = ""
        done = 0
        let progress: @Sendable (Double) async -> Void = { [weak self] p in await self?.reached(p) }
        task = Task { [weak self, weak edit] in
            do {
                let sounds = await edit?.hums() ?? []
                var found: [Fillers.Found], aside = " Read by \(with.short)."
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
                found = Fillers.join(found, Fillers.sure(words), in: words.count)
                try Task.checkCancellation()
                guard let self, edit != nil else { return }
                self.last = (key, found, sounds, aside)
                put(found, sounds, aside)
            } catch {
                guard !Task.isCancelled else { return }
                self?.finish((error as? Trouble)?.errorDescription ?? "That didn't work: \(error.localizedDescription)")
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

/// The Clean up button, and what to tell it.
struct CleanUpTools: View {
    @ObservedObject var edit: EditorModel
    @ObservedObject var cleaner: Cleaner
    @AppStorage("cleanUpWith") private var with = CleanUpWith.first
    @State private var request = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Tell it what to cut (optional)", text: $request, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4).font(.system(size: 13))
                .howTo("Tell it what to cut")
                .onSubmit(go)
            Flow {
                if cleaner.done != nil {
                    Button("Stop") { cleaner.stop() }.howTo("Clean up", "Stops reading. Nothing is suggested.")
                } else {
                    Button("Clean up", action: go).howTo("Clean up")
                }
                AISettingsButton { Text("Uses \(with.short)") }
                    .howTo("Pick who cleans up", "Opens the AI settings, where you pick Claude, ChatGPT, Ollama or Apple's AI.")
            }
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
            if !cleaner.note.isEmpty { Text(cleaner.note).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
            Text(with.fine)
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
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
            .pickerStyle(.segmented).labelsHidden().accessibilityLabel("How many fillers to find").howTo("How tight")
            Toggle("Keep breaths", isOn: $breaths).howTo("Keep breaths")
            Flow {
                if cleaner.done != nil {
                    Button("Stop") { cleaner.stop() }.howTo("Find fillers", "Stops reading. Nothing is suggested.")
                } else {
                    Button("Find fillers") { cleaner.fillers(.init(rawValue: strength) ?? .normal, breaths: breaths, with: with, for: edit) }.howTo("Find fillers")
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
    @State private var key = ""
    @State private var there = false
    @State private var problem = ""

    var body: some View {
        Picker("Clean up and fillers use", selection: $with) {
            ForEach(CleanUpWith.allCases.filter { $0 != .claude }, id: \.self) { Text($0.label).tag($0) }
            Divider()
            Text(CleanUpWith.claude.label).tag(CleanUpWith.claude)
        }
            .help("Who reads your transcript and suggests cuts.")
        if with == .mac {
            Text(OnThisMac.problem ?? "Apple's AI. It finds repeats, slips and one subject you name. Nothing leaves this Mac.").font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if with == .chatgpt {
            Text(Codex.program == nil ? "This needs Codex, OpenAI's program, on this Mac. In Terminal, type brew install codex, then codex login, and sign in with ChatGPT."
                 : "Uses Codex, which is on this Mac, and the ChatGPT plan it's signed in with. No key needed, and it counts toward your plan's limits. The transcript's text is sent to OpenAI, not your video or sound.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else if with == .ollama {
            OllamaSettings()
        } else if with == .plan {
            Text(ClaudeCode.program == nil ? "This needs Claude Code on this Mac. Install it from claude.com/claude-code and sign in."
                 : "Uses Claude Code, which is on this Mac, and the Claude plan it's signed in with. No key needed, and it counts toward your plan's limits. The transcript's text is sent to Anthropic, not your video or sound.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        } else {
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
            Text("Better with rambles, tangents and longer requests. The transcript's text is sent to Anthropic, not your video or sound, and Anthropic charges your key. Make one at platform.claude.com.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .onAppear { there = ClaudeKey.there }
        }
    }

    private func save() {
        guard !key.isEmpty else { return }
        there = ClaudeKey.save(key)
        problem = there ? "" : "The key couldn't be saved in your keychain."
        if there { key = "" }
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
