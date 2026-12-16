import SwiftUI

/// How another AI program on this Mac is let in. In Settings.
struct AgentSettings: View {
    @AppStorage("agentsCanCut") private var canCut = true
    @AppStorage("agentsCanRecord") private var canRecord = false
    @State private var connected: [AgentClient: String] = [:]
    @State private var busy: AgentClient?
    @State private var said = ""
    @Environment(\.stubbed) private var stubbed

    /// The program it starts. It comes inside the app.
    static var program: String { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/free-the-cam-mcp").path }

    var body: some View {
        ForEach(AgentClient.allCases, id: \.self) { client in
            LabeledContent(client.label) {
                HStack(spacing: 8) {
                    if busy == client { ProgressView().controlSize(.small) } else if stubbed == nil, !client.isInstalled {
                        Text("Not on this Mac").foregroundStyle(.quiet)
                    } else if stubbed != nil || connected[client] == Self.program {
                        Label("Connected", systemImage: "checkmark.circle.fill").foregroundStyle(Kit.green)
                        Button("Disconnect") { set(client, nil) }.help("Takes Free the Cam out of \(client.label)'s settings.").accessibilityLabel("Disconnect \(client.label)")
                    } else {
                        Button(connected[client] == nil ? "Connect" : "Connect again") { set(client, Self.program) }.help(HelpCatalog.tip("Connect Claude")).accessibilityLabel("Connect \(client.label)")
                    }
                }
                .disabled(busy != nil)
            }
        }
        .onAppear(perform: look)
        Text(said.isEmpty ? "Lets Claude list your takes, read their transcripts and edit. It never touches your recordings." : said)
            .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        Toggle("Let agents edit directly", isOn: $canCut)
            .help(HelpCatalog.tip("Let agents edit directly"))
        Toggle("Let agents start recordings", isOn: $canRecord)
            .help(HelpCatalog.tip("Let agents start recordings"))
        WorkSettings(jobs: AppModel.shared.jobs)
    }

    private func look() { if stubbed != nil { return }; connected = AgentClient.allCases.reduce(into: [:]) { $0[$1] = $1.connected } }

    private func set(_ client: AgentClient, _ program: String?) {
        busy = client
        Task {
            do {
                try await client.set(program)
                said = program == nil ? "\(client.label) is disconnected."
                    : "Added \u{201C}\(AgentClient.entry)\u{201D} to \(client.file.lastPathComponent). \(client == .app ? "Quit Claude and open it again. The file as it was is beside it." : "Start a new Claude Code session to use it.")"
            } catch {
                said = error.localizedDescription
            }
            busy = nil
            look()
        }
    }
}
