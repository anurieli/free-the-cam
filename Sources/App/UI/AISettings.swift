import AppKit
import Assist
import SwiftUI
import Transcription

enum SettingsTab: String {
    case general, ai, notes

    static let key = "settingsTab"
    func pick() { UserDefaults.standard.set(rawValue, forKey: Self.key) }
}

/// Opens Settings at AI. Every place that uses AI has one.
struct AISettingsButton<Label: View>: View {
    @Environment(\.openSettings) private var open
    @ViewBuilder let label: () -> Label

    var body: some View {
        Button {
            SettingsTab.ai.pick()
            NSApp.activate(ignoringOtherApps: true)
            open()
        } label: { label() }
    }
}

extension AISettingsButton where Label == Image {
    /// Only a gear.
    static var gear: some View {
        AISettingsButton { Image(systemName: "gearshape") }
            .howTo("AI settings", "Opens the AI settings.").accessibilityLabel("AI settings")
    }
}

/// Everything about AI, in one place.
struct AISettings: View {
    @Environment(\.stubbed) private var stubbed
    /// Taller only for a picture of the whole tab.
    var height = 560.0
    var width = 640.0

    var body: some View {
        ScrollView {
            Form {
                heading("Clean up")
                CleanUpSettings()
                heading("Make it fit you").padding(.top, 14)
                AIYouSettings()
                heading("Scripts").padding(.top, 14)
                ScriptSettings()
                heading("What's ready on this Mac").padding(.top, 14)
                AIState()
                if stubbed != nil || Bark.works {
                    heading("Transcripts").padding(.top, 14)
                    TranscriptSettings()
                }
                heading("Words to get right").padding(.top, 14)
                WordsSettings(defaults: stubbed ?? WordsToGetRight.home)
                heading("Let Claude edit").padding(.top, 14)
                AgentSettings()
            }
            .padding(24)
        }
        .frame(width: width, height: height)
    }

    private func heading(_ title: String) -> some View { Text(title).font(.headline).accessibilityAddTraits(.isHeader) }
}

/// Which of the programs Clean up can ask are here, and signed in.
struct AIState: View {
    @Environment(\.stubbed) private var stubbed
    @State private var claude = Signed.looking
    @State private var chatgpt = Signed.looking
    @State private var ollama = Signed.looking

    enum Signed { case looking, ready, out, closed, missing }

    var body: some View {
        Group {
            row("Claude plan", claude, out: "Not signed in. In Terminal, type claude", missing: "Needs Claude Code")
            row("ChatGPT plan", chatgpt, out: "Not signed in. In Terminal, type codex login", missing: "Needs Codex")
            row("Ollama", ollama, out: "No models yet", missing: "Not on this Mac")
        }
        .task { if stubbed != nil { (claude, chatgpt, ollama) = (.ready, .ready, .ready) } else { await look() } }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in if stubbed == nil { Task { await look() } } }
    }

    private func row(_ name: String, _ state: Signed, out: String, missing: String) -> some View {
        LabeledContent(name) {
            switch state {
            case .looking: ProgressView().controlSize(.small)
            case .ready: SwiftUI.Label("Ready", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
            case .out: Text(out).foregroundStyle(.yellow)
            case .closed: Text("Not open").foregroundStyle(.secondary)
            case .missing: Text(missing).foregroundStyle(.secondary)
            }
        }
    }

    private func look() async {
        async let a = Self.signed(ClaudeCode.program, ["auth", "status"])
        async let b = Self.signed(Codex.program, ["login", "status"])
        async let c = Ollama.models()
        (claude, chatgpt) = await (a, b)
        let there = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") != nil
        ollama = await c.map { $0.isEmpty ? .out : .ready } ?? (there ? .closed : .missing)
    }

    /// Only whether it ended well. What it printed is thrown away.
    static func signed(_ program: URL?, _ arguments: [String]) async -> Signed {
        guard let program else { return .missing }
        return (try? await ClaudeCode.output(of: program, arguments, limit: 20))?.status == 0 ? .ready : .out
    }
}
