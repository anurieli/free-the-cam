import Editing
import Foundation

/// Claude through Claude Code, the program, with the person's own Claude plan instead of a key. It gets text on its input, and may use no tools.
package enum ClaudeCode {
    /// Answers with JSON that fits the schema.
    package typealias Run = @Sendable (_ system: String, _ text: String, _ schema: String) async throws -> Data

    /// Where it's installed. Apps aren't told, so this looks in the usual places.
    package static var program: URL? {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        return ["\(home)/.local/bin/claude", "\(home)/.claude/local/claude", "/opt/homebrew/bin/claude", "/usr/local/bin/claude"]
            .first { FileManager.default.isExecutableFile(atPath: $0) }.map { URL(fileURLWithPath: $0) }
    }

    package static func arguments(system: String, schema: String) -> [String] {
        ["-p", "--safe-mode", "--tools", "", "--strict-mcp-config", "--no-session-persistence", "--model", "opus", "--output-format", "json", "--json-schema", schema, "--system-prompt", system]
    }

    package static func answer(_ data: Data) throws -> Data {
        guard let all = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw Trouble("Claude Code gave no answer. Open it in Terminal to check that it works.") }
        if all["is_error"] as? Bool == true {
            let why = all["result"] as? String ?? ""
            if why.localizedCaseInsensitiveContains("login") || why.localizedCaseInsensitiveContains("authenticat") { throw Trouble("Claude Code isn't signed in. Open Terminal, type claude, and sign in.") }
            throw Trouble("Claude Code said: " + (why.isEmpty ? "that didn't work." : String(why.prefix(200))))
        }
        guard let good = all["structured_output"], JSONSerialization.isValidJSONObject(good), let out = try? JSONSerialization.data(withJSONObject: good) else { throw Trouble("Claude's answer couldn't be read. Try again.") }
        return out
    }

    /// A key in the environment would be charged instead of the plan.
    package static func environment(_ now: [String: String]) -> [String: String] {
        var out = now.filter { !$0.key.hasPrefix("ANTHROPIC_") && !$0.key.hasPrefix("CLAUDE") && !$0.key.hasPrefix("OPENAI_") }
        out["PATH"] = "/usr/bin:/bin:/usr/sbin:/sbin:/usr/local/bin:/opt/homebrew/bin"
        return out
    }

    private final class Started: @unchecked Sendable {
        let process = Process()
        private let lock = NSLock()
        private var stopped = false
        func start() throws {
            try lock.withLock {
                if stopped { throw CancellationError() }
                try process.run()
            }
        }
        func stop() {
            lock.withLock {
                stopped = true
                if process.isRunning { process.terminate() }
            }
        }
    }

    /// What a program prints, and how it ended. It's stopped when the task is, or after some minutes.
    package static func output(of program: URL, _ arguments: [String], input: Data = Data(), limit: Double = 600) async throws -> (data: Data, status: Int32) {
        let fm = FileManager.default, dir = fm.temporaryDirectory.appendingPathComponent("ftc-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        defer { try? fm.removeItem(at: dir) }
        // Files, because a full pipe would stop it.
        let from = dir.appendingPathComponent("in"), to = dir.appendingPathComponent("out")
        try input.write(to: from)
        try Data().write(to: to)
        let started = Started(), p = started.process, work = dir.appendingPathComponent("empty")
        try fm.createDirectory(at: work, withIntermediateDirectories: true)
        p.executableURL = program
        p.arguments = arguments
        p.currentDirectoryURL = work
        p.environment = environment(ProcessInfo.processInfo.environment)
        p.standardInput = try FileHandle(forReadingFrom: from)
        p.standardOutput = try FileHandle(forWritingTo: to)
        p.standardError = FileHandle.nullDevice
        let late = Task {
            try await Task.sleep(for: .seconds(limit))
            started.stop()
        }
        defer { late.cancel() }
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (done: CheckedContinuation<Void, Error>) in
                p.terminationHandler = { _ in done.resume() }
                do { try started.start() } catch {
                    p.terminationHandler = nil
                    done.resume(throwing: error)
                }
            }
        } onCancel: { started.stop() }
        try Task.checkCancellation()
        return (try Data(contentsOf: to), p.terminationStatus)
    }

    package static let run: Run = { system, text, schema in
        guard let program else { throw Trouble("Claude Code isn't on this Mac. Install it, or pick something else in the AI settings.") }
        return try answer(await output(of: program, arguments(system: system, schema: schema), input: Data(text.utf8)).data)
    }

    // MARK: What it's asked

    private struct Cuts: Decodable { let cuts: [Tidy.Pick] }

    package static func find(_ wish: String, in lines: [Tidy.Line], limit: Int = 200_000, run: Run, progress: @Sendable (Double) async -> Void) async throws -> [Tidy.Pick] {
        var out: [Tidy.Pick] = []
        let chunks = Tidy.chunks(lines, limit: limit), schema = String(decoding: try JSONSerialization.data(withJSONObject: Claude.schema), as: UTF8.self)
        for (n, r) in chunks.enumerated() {
            let data = try await run(Claude.system(wish), Claude.text(lines, r, wish), schema)
            guard let all = try? JSONDecoder().decode(Cuts.self, from: data) else { throw Trouble("The answer couldn't be read. Try again.") }
            out += all.cuts.filter { r.contains($0.first) && r.contains($0.last) }
            await progress(Double(n + 1) / Double(chunks.count))
        }
        return out
    }
}
