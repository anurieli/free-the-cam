import Agents
import Document
import Foundation
import Interop
import Jobs

// Started by an AI program on this Mac. Reads a message per line, and answers on a line. It ends when that program does.
setvbuf(stdout, nil, _IOLBF, 0)

// Inside the app, these are the app's own settings.
let settings = Bundle.main.bundleIdentifier == "local.recorder" ? UserDefaults.standard : UserDefaults(suiteName: "local.recorder") ?? .standard

func root() -> URL {
    if let test = ProcessInfo.processInfo.environment["FREE_THE_CAM_RECORDINGS"] { return URL(fileURLWithPath: test) }
    return settings.string(forKey: "recordingsFolder").map { URL(fileURLWithPath: $0) } ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Recordings/Recorder")
}

let notes = ProcessInfo.processInfo.environment["FREE_THE_CAM_NOTES"].map { URL(fileURLWithPath: $0) } ?? AgentNote.folder
let server = AgentServer(library: { AgentLibrary(root: root()) }, folder: notes, mayCut: { settings.object(forKey: "agentsCanCut") as? Bool ?? true }, mayRecord: { settings.bool(forKey: "agentsCanRecord") }, kit: { NoteKit.load(settings) },
                         desk: { JobDesk(store: JobStore(root: root()), isOn: { settings.bool(forKey: "agentsCanWork") }) }, footage: FootageRoom.searching)
while let line = readLine() {
    guard !line.allSatisfy(\.isWhitespace) else { continue }
    if let answer = await server.answer(line) { print(answer) }
}
