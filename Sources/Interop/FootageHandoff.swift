import Foundation

/// Runs what comes after a take (`footage ingest`, unless the job says otherwise), one at a time, in the background.
/// Output goes to a log file, not a pipe: nothing to drain, and the import survives quitting the app.
@MainActor
package final class FootageHandoff {
    package struct Job {
        let id: String
        let movie: URL
        let wav: URL?
        let take: URL?
        /// What to run instead of Footage.
        var words: [String]?

        package init(id: String, movie: URL, wav: URL?, take: URL?, words: [String]? = nil) {
            self.id = id
            self.movie = movie
            self.wav = wav
            self.take = take
            self.words = words
        }
    }

    package enum Status: Equatable {
        case waiting, running, saved, failed(String)
        /// Footage is not installed, so the take stays where it was recorded.
        case local
    }

    package var onStatus: ((_ id: String, _ status: Status) -> Void)?

    private let tool: URL?
    private let logFolder: URL
    private var queue: [Job] = []
    private var running: Process?
    private var current: String?
    /// Stopped before they were done.
    private var cancelled: Set<String> = []

    package init(tool: URL? = FootageHandoff.findTool(), logFolder: URL = FootageHandoff.defaultLogFolder) {
        self.tool = tool
        self.logFolder = logFolder
    }

    package func enqueue(_ job: Job) {
        queue.append(job)
        onStatus?(job.id, .waiting)
        runNext()
    }

    /// The take is going away. What was already copied or sent stays.
    package func cancel(_ id: String) {
        queue.removeAll { $0.id == id }
        guard current == id, let running, running.isRunning else { return }
        cancelled.insert(id)
        running.interrupt()  // so it can tidy up
    }

    private func runNext() {
        guard running == nil, !queue.isEmpty else { return }
        let job = queue.removeFirst()
        guard let words = words(job) else {
            onStatus?(job.id, .local)
            return runNext()
        }
        let log = logURL(job)
        do {
            let out = try openLog(log)
            defer { try? out.close() }
            let process = makeProcess(URL(fileURLWithPath: words[0]), Array(words.dropFirst()), out)
            process.terminationHandler = { [weak self] p in
                let code = p.terminationStatus
                DispatchQueue.main.async {
                    MainActor.assumeIsolated { self?.ended(job, code: code, log: log) }
                }
            }
            try process.run()
            running = process
            current = job.id
            onStatus?(job.id, .running)
        } catch {
            onStatus?(job.id, .failed("Could not start: \(error.localizedDescription)"))
            runNext()
        }
    }

    private func ended(_ job: Job, code: Int32, log: URL) {
        running = nil
        current = nil
        if cancelled.remove(job.id) != nil { return runNext() }
        onStatus?(job.id, code == 0 ? .saved : .failed(Self.errorText(log: log, code: code)))
        runNext()
    }

    /// Call when quitting. The running import carries on by itself; this starts a shell that
    /// waits for it and then runs the ones still queued.
    package func detachPending() {
        guard !queue.isEmpty else { return }
        var script = ""
        if let running, running.isRunning {
            script += "while kill -0 \(running.processIdentifier) 2>/dev/null; do sleep 2; done\n"
        }
        for job in queue {
            guard let words = words(job) else { continue }
            script += words.map(Self.quoted).joined(separator: " ") + " >> \(Self.quoted(logURL(job).path)) 2>&1\n"
        }
        guard let out = try? openLog(logFolder.appendingPathComponent("queue.log")) else { return }
        let shell = makeProcess(URL(fileURLWithPath: "/bin/sh"), ["-c", script], out)
        if (try? shell.run()) != nil { queue.removeAll() }
    }

    // MARK: Pieces

    private func words(_ job: Job) -> [String]? { job.words ?? tool.map { [$0.path] + Self.arguments(job) } }

    private func makeProcess(_ executable: URL, _ arguments: [String], _ out: FileHandle) -> Process {
        let process = Process()
        process.executableURL = executable
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = Self.searchPath.joined(separator: ":")
        env["PYTHONUNBUFFERED"] = "1"
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = out
        process.qualityOfService = .utility  // do not compete with a recording
        return process
    }

    private func logURL(_ job: Job) -> URL { logFolder.appendingPathComponent(job.id + ".ingest.log") }

    private func openLog(_ url: URL) throws -> FileHandle {
        try FileManager.default.createDirectory(at: logFolder, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return try FileHandle(forWritingTo: url)
    }

    static func arguments(_ job: Job) -> [String] {
        var args = ["ingest", job.movie.path]
        if let wav = job.wav { args += ["--wav", wav.path] }
        if let take = job.take { args += ["--take", take.path] }
        return args
    }

    static func errorText(log: URL, code: Int32) -> String {
        let data = (try? Data(contentsOf: log)) ?? Data()
        let text = String(decoding: data.suffix(600), as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "It failed (exit \(code))." : text
    }

    static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }

    nonisolated static var defaultLogFolder: URL {
        FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Library/Logs/Recorder")
    }

    nonisolated static var searchPath: [String] {
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let path = (ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin").split(separator: ":").map(String.init)
        return path + ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin"].filter { !path.contains($0) }
    }

    /// Copies of a take that Footage has on this Mac, waiting for its drive. Footage's own: they are only ever looked at.
    package nonisolated static func copies(
        of name: String, in inbox: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".footage/inbox")
    ) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? [])
            .map { $0.appendingPathComponent(name + ".mov") }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Every take Footage has a copy of on this Mac.
    package nonisolated static func names(in inbox: URL = FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".footage/inbox")) -> Set<String> {
        let fm = FileManager.default
        let folders = (try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? []
        let files = folders.flatMap { (try? fm.contentsOfDirectory(at: $0, includingPropertiesForKeys: nil)) ?? [] }
        return Set(files.filter { $0.pathExtension == "mov" }.map { $0.deletingPathExtension().lastPathComponent })
    }

    package nonisolated static func findTool() -> URL? {
        searchPath.map { URL(fileURLWithPath: $0).appendingPathComponent("footage") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }
    }
}
