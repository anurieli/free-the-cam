import Editing
import Foundation

/// ChatGPT through Codex, OpenAI's program, with the person's own ChatGPT plan instead of a key. It gets text on its input, and its tools are off.
package enum Codex {
    package static var program: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["/opt/homebrew/bin/codex", "/usr/local/bin/codex", "\(home)/.local/bin/codex", "\(home)/.npm-global/bin/codex"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    package static func arguments(schema: URL) -> [String] {
        ["exec", "--ephemeral", "--ignore-user-config", "--ignore-rules", "--skip-git-repo-check", "--sandbox", "read-only", "--color", "never"]
            + ["shell_tool", "unified_exec", "apps", "plugins", "hooks", "memories", "multi_agent", "image_generation", "view_image", "skill_search"].flatMap { ["-c", "features.\($0)=false"] }
            + ["-c", "web_search=\"disabled\"", "--output-schema", schema.path, "-"]
    }

    package static func answer(_ data: Data, status: Int32) throws -> Data {
        guard status == 0 else { throw Trouble("ChatGPT didn't answer. Your plan's limit may be reached, or Codex isn't signed in. To sign in, open Terminal and type codex login.") }
        guard (try? JSONSerialization.jsonObject(with: data)) is [String: Any] else { throw Trouble("ChatGPT's answer couldn't be read. Try again.") }
        return data
    }

    package static let run: ClaudeCode.Run = { system, text, schema in
        guard let program else { throw Trouble("Codex isn't on this Mac. Install it, or pick something else in the AI settings.") }
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("ftc-\(UUID().uuidString).json")
        try Data(schema.utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let out = try await ClaudeCode.output(of: program, arguments(schema: file), input: Data((system + "\n\n" + text).utf8))
        return try answer(out.data, status: out.status)
    }
}
