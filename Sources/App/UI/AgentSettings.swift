import AppKit
import SwiftUI

/// How another AI program on this Mac is let in. In Settings.
struct AgentSettings: View {
    @AppStorage("agentsCanCut") private var canCut = false
    @State private var copied = ""

    /// The program it starts. It comes inside the app.
    static var program: String { Bundle.main.bundleURL.appendingPathComponent("Contents/MacOS/free-the-cam-mcp").path }

    static func command(_ program: String) -> String {
        "claude mcp add --scope user free-the-cam -- '\(program.replacingOccurrences(of: "'", with: "'\\''"))'"
    }

    static func config(_ program: String) -> String {
        let all = ["mcpServers": ["free-the-cam": ["command": program]]]
        return (try? JSONSerialization.data(withJSONObject: all, options: [.prettyPrinted, .withoutEscapingSlashes])).map { String(decoding: $0, as: UTF8.self) } ?? ""
    }

    var body: some View {
        LabeledContent("Agents") {
            VStack(alignment: .leading) {
                Button("Copy setup for Claude Code") { copy(Self.command(Self.program), "Copied. Paste it in Terminal and press Return.") }
                    .help(HelpCatalog.tip("Copy setup for Claude Code"))
                Button("Copy setup for the Claude app") { copy(Self.config(Self.program), "Copied. In Claude, open Settings, Developer, Edit Config, and add it to that file. Then restart Claude.") }
                    .help(HelpCatalog.tip("Copy setup for the Claude app"))
            }
        }
        .padding(.top, 12)
        Text(copied.isEmpty ? "Lets Claude list your takes, read their transcripts and suggest cuts. It never touches your recordings." : copied)
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Toggle("Let agents apply cuts directly", isOn: $canCut)
            .help(HelpCatalog.tip("Let agents apply cuts directly"))
    }

    private func copy(_ text: String, _ then: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        copied = then
    }
}
