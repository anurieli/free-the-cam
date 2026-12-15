import Foundation

/// Who may render. One job at a time, and nobody while a take is recorded.
/// It isn't asked for: the app looks at what each job runs, and holds what renders until it's its turn. It goes on where it was.
package struct RenderTurn {
    /// Programs that make video, or draw the pages it's made from.
    static let programs: Set<String> = ["ffmpeg", "chrome-headless-shell", "Google Chrome for Testing", "Google Chrome", "Chromium", "headless_shell", "blender", "Blender", "melt", "HandBrakeCLI", "x264", "x265", "avconvert", "SvtAv1EncApp"]

    package struct Seen: Equatable {
        package var pid: pid_t
        package var name: String
        /// Cores it keeps busy.
        package var busy: Double
        package init(pid: pid_t, name: String, busy: Double = 0) {
            self.pid = pid
            self.name = name
            self.busy = busy
        }
        /// Something else that uses more than one core is as bad for a recording.
        var isRender: Bool { programs.contains(name) || name.hasPrefix("Google Chrome") || name.hasPrefix("ffmpeg") || busy > 1.2 }
    }

    /// Whose turn it is, and when it was last seen rendering.
    package private(set) var job: String?
    private var last = Date.distantPast
    package private(set) var held: [String: Set<pid_t>] = [:]
    /// Between drawing and putting together, a render has no process for a moment.
    static let gap = 3.0

    package init() {}

    package struct Moves: Equatable {
        package var hold: Set<pid_t> = [], go: Set<pid_t> = []
        /// Jobs that began or stopped waiting for their turn.
        package var waiting: Set<String> = [], going: Set<String> = []
    }

    /// `order`: the jobs, the one that started first before the others.
    package mutating func look(_ seen: [String: [Seen]], order: [String], recording: Bool, now: Date = Date()) -> Moves {
        var rendering: [String: Set<pid_t>] = [:]
        for (id, all) in seen {
            // What is held uses nothing, but is still a render.
            let r = all.filter { $0.isRender || held[id]?.contains($0.pid) == true }.map(\.pid)
            if !r.isEmpty { rendering[id] = Set(r) }
        }
        if let j = job {
            if rendering[j] != nil { last = now } else if now.timeIntervalSince(last) > Self.gap { job = nil }
        }
        if job == nil, !recording, let next = order.first(where: { rendering[$0] != nil }) {
            job = next
            last = now
        }
        var moves = Moves(), new: [String: Set<pid_t>] = [:]
        for (id, pids) in rendering where recording || id != job {
            new[id] = pids
            moves.hold.formUnion(pids.subtracting(held[id] ?? []))
        }
        for (id, pids) in held { moves.go.formUnion(pids.subtracting(new[id] ?? []).intersection((seen[id] ?? []).map(\.pid))) }
        moves.waiting = Set(new.keys).subtracting(held.keys)
        moves.going = Set(held.keys).subtracting(new.keys)
        held = new
        return moves
    }

    /// Looks at processes, and how busy they were since the last look.
    final class Watch {
        private var before: [pid_t: (time: UInt64, at: Date)] = [:]

        func look(_ jobs: [String: [pid_t]], now: Date = Date()) -> [String: [Seen]] {
            var after: [pid_t: (time: UInt64, at: Date)] = [:]
            let out = jobs.mapValues { pids in
                pids.map { pid -> Seen in
                    var name = [CChar](repeating: 0, count: 256), info = proc_taskinfo()
                    proc_name(pid, &name, 256)
                    let size = Int32(MemoryLayout<proc_taskinfo>.size)
                    var busy = 0.0
                    if proc_pidinfo(pid, PROC_PIDTASKINFO, 0, &info, size) == size {
                        let time = info.pti_total_user + info.pti_total_system
                        if let b = before[pid], now.timeIntervalSince(b.at) > 0.2, time >= b.time { busy = Double(time - b.time) * Self.tick / now.timeIntervalSince(b.at) }
                        after[pid] = (time, now)
                    }
                    return Seen(pid: pid, name: String(cString: name), busy: busy)
                }
            }
            before = after
            return out
        }

        /// Seconds in a tick of the processor's clock.
        private static let tick: Double = {
            var t = mach_timebase_info_data_t()
            mach_timebase_info(&t)
            return Double(t.numer) / Double(t.denom) / 1e9
        }()
    }
}
