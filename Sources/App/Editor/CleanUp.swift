import Assist
import Document
import Editing
import SwiftUI
import Transcription

/// Which model Clean up asks.
enum CleanUpWith: String, CaseIterable {
    case mac, claude

    var label: String { self == .mac ? "This Mac (free)" : "Claude" }

    static var picked: Self { Self(rawValue: UserDefaults.standard.string(forKey: "cleanUpWith") ?? "") ?? .mac }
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
                case .claude:
                    guard let key = source.key(), !key.isEmpty else { throw Trouble("Add your Anthropic API key in Settings, or pick This Mac there.") }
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
                self.finish((n == 0 ? "Nothing to cut was found." : "\(n) \(n == 1 ? "part" : "parts") to check. Nothing is cut yet.") + aside)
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
    @AppStorage("cleanUpWith") private var with = CleanUpWith.mac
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
                SettingsLink { Text("Uses \(with == .mac ? "this Mac" : "Claude")") }
                    .howTo("Pick who cleans up", "Opens Settings, where you pick this Mac or Claude.")
            }
            if let done = cleaner.done {
                // Claude takes one long think.
                if with == .mac { ProgressView(value: done) { Text("Reading what you said...").font(.system(size: 12)) } } else {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Claude is reading...").font(.system(size: 12)) }
                }
            }
            if !cleaner.note.isEmpty { Text(cleaner.note).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
            Text(with == .mac ? "Read by Apple's AI on this Mac. Nothing leaves it." : "Read by Claude. The transcript's text is sent to Anthropic, not your video or sound.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func go() { cleaner.start(request, with: with, for: edit) }
}

/// In Settings.
struct CleanUpSettings: View {
    @AppStorage("cleanUpWith") private var with = CleanUpWith.mac
    @State private var key = ""
    @State private var there = false
    @State private var problem = ""

    var body: some View {
        Picker("Clean up uses", selection: $with) { ForEach(CleanUpWith.allCases, id: \.self) { Text($0.label).tag($0) } }
            .help("Who reads your transcript and suggests cuts.")
            .padding(.top, 12)
        if with == .mac {
            Text(OnThisMac.problem ?? "Apple's AI. It finds repeats, slips and one subject you name. Nothing leaves this Mac.").font(.callout).foregroundStyle(.secondary)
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
                .font(.callout).foregroundStyle(.secondary)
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
