import Foundation

/// A job's process, in a group of its own, that gives way to everything else on the Mac.
package final class JobProcess: @unchecked Sendable {
    package let pid: pid_t
    private let lock = NSLock()
    private var ended: Int32?
    private let gone = DispatchSemaphore(value: 0)

    private init(pid: pid_t) { self.pid = pid }

    /// Starts `command`, the first word being the program's path. Only these three files are open in it.
    package static func start(_ command: [String], in folder: URL, environment: [String: String], input: Int32, output: Int32, errors: Int32) throws -> JobProcess {
        var files: posix_spawn_file_actions_t?, how: posix_spawnattr_t?
        posix_spawn_file_actions_init(&files)
        posix_spawnattr_init(&how)
        defer {
            posix_spawn_file_actions_destroy(&files)
            posix_spawnattr_destroy(&how)
        }
        posix_spawn_file_actions_adddup2(&files, input, 0)
        posix_spawn_file_actions_adddup2(&files, output, 1)
        posix_spawn_file_actions_adddup2(&files, errors, 2)
        posix_spawn_file_actions_addchdir_np(&files, folder.path)
        var none = sigset_t(), all = sigset_t()
        sigemptyset(&none)
        sigfillset(&all)
        posix_spawnattr_setsigmask(&how, &none)
        posix_spawnattr_setsigdefault(&how, &all)
        posix_spawnattr_setflags(&how, Int16(POSIX_SPAWN_SETPGROUP | POSIX_SPAWN_CLOEXEC_DEFAULT | POSIX_SPAWN_SETSIGMASK | POSIX_SPAWN_SETSIGDEF))
        posix_spawnattr_setpgroup(&how, 0)
        // Recording and playing go first.
        posix_spawnattr_set_qos_class_np(&how, QOS_CLASS_UTILITY)
        var words: [UnsafeMutablePointer<CChar>?] = command.map { strdup($0) } + [nil]
        var given: [UnsafeMutablePointer<CChar>?] = environment.sorted { $0.key < $1.key }.map { strdup("\($0.key)=\($0.value)") } + [nil]
        defer { for p in words + given { free(p) } }
        var pid: pid_t = 0
        let problem = posix_spawn(&pid, command[0], &files, &how, &words, &given)
        guard problem == 0 else { throw JobTrouble("It couldn't be started: \(String(cString: strerror(problem))).") }
        setpriority(PRIO_PROCESS, id_t(pid), 10)
        let out = JobProcess(pid: pid)
        Thread.detachNewThread {
            var status: Int32 = 0
            while waitpid(pid, &status, 0) < 0, errno == EINTR {}
            out.lock.withLock { out.ended = status & 0x7f == 0 ? (status >> 8) & 0xff : 128 + (status & 0x7f) }
            out.gone.signal()
        }
        return out
    }

    /// nil: still running.
    package var status: Int32? { lock.withLock { ended } }

    /// Waits. nil: it isn't done yet.
    @discardableResult package func wait(_ seconds: Double = .infinity) -> Int32? {
        if status == nil { _ = gone.wait(timeout: seconds.isFinite ? .now() + seconds : .distantFuture) }
        gone.signal()  // for the next one that waits
        return status
    }

    /// Runs something short. What it printed, errors too, up to `most` bytes.
    static func runAndWait(_ command: [String], in folder: URL, environment: [String: String], limit: Double, most: Int = 65_536) throws -> (Int32, Data) {
        let nothing = open("/dev/null", O_RDWR)
        var ends: [Int32] = [0, 0]
        guard nothing >= 0, pipe(&ends) == 0 else { throw JobTrouble("It couldn't be started.") }
        defer { close(nothing); close(ends[0]) }
        let p: JobProcess
        do { p = try start(command, in: folder, environment: environment, input: nothing, output: ends[1], errors: ends[1]) } catch {
            close(ends[1])
            throw error
        }
        close(ends[1])
        _ = fcntl(ends[0], F_SETFL, O_NONBLOCK)
        var out = Data()
        func drain() {
            var buffer = [UInt8](repeating: 0, count: 8192)
            while case let n = read(ends[0], &buffer, buffer.count), n > 0 { if out.count < most { out.append(contentsOf: buffer[0..<n]) } }
        }
        let until = Date().addingTimeInterval(limit)
        while p.wait(0.02) == nil, Date() < until { drain() }
        drain()
        guard let status = p.status else {
            kill(-p.pid, SIGKILL)
            p.wait()
            throw JobTrouble("It took too long.")
        }
        return (status, out)
    }

    /// Ends every process of this job, and nothing else: they are found by the sandbox they are in, so one that left its parent is found too, and no other process can be.
    /// Asks nicely first. Returns whether all are gone.
    @discardableResult package static func end(_ mark: String, grace: Double = 2) -> Bool {
        let until = Date().addingTimeInterval(grace)
        var told: Set<pid_t> = []
        while case let here = JobSandbox.processes(mark), !here.isEmpty {
            let late = Date() >= until
            for pid in here where late || told.insert(pid).inserted {
                kill(pid, late ? SIGKILL : SIGTERM)
                kill(pid, SIGCONT)  // one that is held can't end
            }
            if late, Date() > until.addingTimeInterval(5) { return false }
            usleep(30_000)
        }
        return true
    }
}
