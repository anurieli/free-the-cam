import AppKit
import Assist
import Combine

/// What is connected, checked in one place for the whole app: Settings shows it, and every feature that asks an AI reads it.
/// Each program is asked and only yes or no is kept. Checked at launch and each time the app comes back to the front.
@MainActor
final class AIConnections: ObservableObject {
    static let shared = AIConnections()

    enum State: Equatable { case looking, ready, out, closed, missing }

    @Published private(set) var plan = State.looking
    @Published private(set) var chatgpt = State.looking
    @Published private(set) var ollama = State.looking
    @Published private(set) var claudeKey = false
    @Published private(set) var kieKey = false
    /// The models Ollama has, when it is open.
    @Published private(set) var ollamaModels: [String] = []
    /// The text AIs that can be used now. nil until the first check is done.
    @Published private(set) var connected: Set<AIEngine>?

    private var watching: AnyCancellable?
    private var checking = false

    /// `stubbed`: everything connected, for pictures and tests.
    init(stubbed: Bool = false) {
        if stubbed {
            (plan, chatgpt, ollama, claudeKey, kieKey, ollamaModels) = (.ready, .ready, .ready, true, true, ["llama3.2"])
            connected = [.plan, .chatgpt, .ollama, .claude]
            return
        }
        // Under tests nothing is asked: each test says what is connected.
        guard NSClassFromString("XCTestCase") == nil else { return }
        watching = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification).sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    /// Checks again unless a check is running.
    func refresh() {
        guard !checking else { return }
        checking = true
        Task { await check(); checking = false }
    }

    /// Once there is an answer. Checks first if there isn't.
    func ready() async {
        guard connected == nil, NSClassFromString("XCTestCase") == nil else { return }
        await check()
    }

    /// Keys again, at once, after one is saved or removed. The programs are asked by `check`.
    func keysChanged() {
        claudeKey = ClaudeKey.there
        kieKey = KIEKey.there
        publish()
    }

    func check() async {
        async let a = Self.signed(ClaudeCode.program, ["auth", "status"])
        async let b = Self.signed(Codex.program, ["login", "status"])
        async let c = Ollama.models()
        let (signedPlan, signedChatGPT, models) = await (a, b, c)
        plan = signedPlan
        chatgpt = signedChatGPT
        ollamaModels = models ?? []
        let there = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.electron.ollama") != nil
        ollama = models.map { $0.isEmpty ? .out : .ready } ?? (there ? .closed : .missing)
        keysChanged()
    }

    private func publish() {
        // Not before every program has answered once: until then a pick is trusted, and nothing else is guessed.
        guard ![plan, chatgpt, ollama].contains(.looking) else { return }
        var now: Set<AIEngine> = []
        if plan == .ready { now.insert(.plan) }
        if chatgpt == .ready { now.insert(.chatgpt) }
        if ollama == .ready { now.insert(.ollama) }
        if claudeKey { now.insert(.claude) }
        connected = now
    }

    /// Only whether it ended well. What it printed is thrown away.
    static func signed(_ program: URL?, _ arguments: [String]) async -> State {
        guard let program else { return .missing }
        return (try? await ClaudeCode.output(of: program, arguments, limit: 20))?.status == 0 ? .ready : .out
    }
}
