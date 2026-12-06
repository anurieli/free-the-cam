import AVFoundation
import SwiftUI

/// One recording on disk.
struct TakeItem: Identifiable, Equatable {
    var id: String { movie.path }
    let name: String  // REC_...
    let movie: URL
    let wav: URL?
    /// nil is the Inbox.
    let project: String?
    let title: String
    let date: Date
    let length: Double
    let bytes: Int64
    let width: Int, height: Int
    let marks: [Mark]
    /// Cuts and stars, after editing.
    let cuts: Int, stars: Int
    /// Movies recorded into it.
    var parts: Set<String> = []

    var folder: URL { movie.deletingLastPathComponent() }
}

/// Every take under the recordings folder. Projects are folders in it; date folders are the Inbox.
@MainActor
final class TakeLibrary: ObservableObject {
    nonisolated static let inbox = "Inbox"

    @Published private(set) var takes: [TakeItem] = []
    @Published private(set) var projects: [String] = []
    /// Where new takes go, and which takes are listed. nil is the Inbox.
    @Published var current: String? = UserDefaults.standard.string(forKey: "project") {
        didSet { UserDefaults.standard.set(current, forKey: "project") }
    }
    @Published private(set) var pictures: [String: NSImage] = [:]

    @Published private(set) var root: URL
    private var asked: Set<String> = []
    private var reloads = 0

    init(root: URL = TakeLibrary.savedRoot) { self.root = root }

    nonisolated static var savedRoot: URL {
        UserDefaults.standard.string(forKey: "recordingsFolder").map { URL(fileURLWithPath: $0) }
            ?? FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent("Recordings/Recorder")
    }

    /// Where takes go when `chosen` is picked. A folder with other things in it gets a folder of ours inside,
    /// so nothing else in it is mistaken for a take.
    nonisolated static func root(in chosen: URL, names: Set<String> = ["Free the Cam", "Recorder"]) -> URL {
        let inside = (try? FileManager.default.contentsOfDirectory(at: chosen, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return names.contains(chosen.lastPathComponent) || inside.isEmpty ? chosen : chosen.appendingPathComponent("Free the Cam")
    }

    func use(_ new: URL) {
        root = new
        UserDefaults.standard.set(new.path, forKey: "recordingsFolder")
        current = nil
        takes = []
        projects = []
        reload()
    }

    /// The take being recorded, which has its own row.
    var live: String?

    /// Parts recorded into another take belong to that take.
    var shown: [TakeItem] {
        let parts = Set(takes.flatMap(\.parts))
        return takes.filter { $0.project == current && $0.name != live && !parts.contains($0.movie.lastPathComponent) }
    }
    var bytes: Int64 { takes.filter { $0.project == current && $0.name != live }.reduce(0) { $0 + $1.bytes } }
    /// nil puts takes in today's date folder.
    var folder: URL? { current.map { root.appendingPathComponent($0) } }

    func reload() {
        reloads += 1
        let mine = reloads, root = root
        Task {
            let (takes, projects) = await Task.detached { await Self.scan(root) }.value
            guard mine == reloads else { return }
            self.takes = takes
            self.projects = projects
            if let current, !projects.contains(current) { self.current = nil }
            loadPictures()
        }
    }

    nonisolated static func isDate(_ name: String) -> Bool {
        name.range(of: #"^\d{4}-\d\d-\d\d$"#, options: .regularExpression) != nil
    }

    nonisolated static func scan(_ root: URL) async -> ([TakeItem], [String]) {
        let fm = FileManager.default
        var takes: [TakeItem] = [], projects: [String] = []
        for folder in (try? fm.contentsOfDirectory(at: root, includingPropertiesForKeys: [.isDirectoryKey], options: .skipsHiddenFiles)) ?? [] {
            guard (try? folder.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true,
                  folder.lastPathComponent != "Scripts" else { continue }
            let project = isDate(folder.lastPathComponent) ? nil : folder.lastPathComponent
            if let project { projects.append(project) }
            let files = (try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.fileSizeKey, .creationDateKey])) ?? []
            for movie in files where movie.pathExtension == "mov" && !movie.lastPathComponent.contains("_edit_v")
                && !movie.lastPathComponent.hasSuffix(".screen.mov") {
                takes.append(await read(movie, files, project))
            }
        }
        return (takes.sorted { $0.date > $1.date }, projects.sorted { $0.localizedStandardCompare($1) == .orderedAscending })
    }

    nonisolated static func item(_ movie: URL) async -> TakeItem {
        let folder = movie.deletingLastPathComponent(), name = folder.lastPathComponent
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []
        return await read(movie, files, isDate(name) ? nil : name)
    }

    private nonisolated static func read(_ movie: URL, _ files: [URL], _ project: String?) async -> TakeItem {
        let name = movie.deletingPathExtension().lastPathComponent
        let wav = files.first { $0.lastPathComponent == name + ".WAV" }
        let json = movie.deletingPathExtension().appendingPathExtension("take.json")
        let take = try? JSONDecoder().decode(Take.self, from: Data(contentsOf: json))
        let edit = try? Edit.load(for: movie)
        let bytes = [movie, wav, SceneFile.screenURL(for: movie)].compactMap { $0 }.reduce(Int64(0)) {
            $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        }
        var length = take?.duration ?? 0
        if length <= 0 { length = (try? await AVURLAsset(url: movie).load(.duration).seconds) ?? 0 }
        length += (edit?.more ?? []).reduce(0) { $0 + $1.length }
        let date = take?.startedAt ?? (try? movie.resourceValues(forKeys: [.creationDateKey]).creationDate) ?? .distantPast
        let timeline = edit?.timeline ?? Timeline(marks: take?.marks ?? [])
        return TakeItem(
            name: name, movie: movie, wav: wav, project: project,
            title: edit?.title ?? date.formatted(date: .abbreviated, time: .shortened),
            date: date, length: length.isFinite ? length : 0, bytes: bytes,
            width: take?.video.width ?? 0, height: take?.video.height ?? 0, marks: take?.marks ?? [],
            cuts: timeline.cuts.filter(\.on).count, stars: timeline.stars.count,
            parts: Set((edit?.more ?? []).map(\.file) + timeline.cuts.compactMap { $0.fill?.file }).subtracting([movie.lastPathComponent]))
    }

    private func loadPictures() {
        for take in takes where asked.insert(take.id).inserted {
            Task {
                let maker = AVAssetImageGenerator(asset: AVURLAsset(url: take.movie))
                maker.appliesPreferredTrackTransform = true
                maker.maximumSize = CGSize(width: 320, height: 320)
                maker.requestedTimeToleranceBefore = .positiveInfinity
                maker.requestedTimeToleranceAfter = .positiveInfinity
                if let image = try? await maker.image(at: CMTime(seconds: min(1, take.length / 2), preferredTimescale: 600)).image {
                    pictures[take.id] = NSImage(cgImage: image, size: .zero)
                } else {
                    asked.remove(take.id)
                }
            }
        }
    }

    // MARK: Changes. All throw a message for people.

    struct Problem: LocalizedError {
        let errorDescription: String?
        init(_ text: String) { errorDescription = text }
    }

    static func checkName(_ raw: String, in root: URL) throws -> String {
        let name = ScriptFile.fileName(raw)
        guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { throw Problem("Type a name first.") }
        guard ![inbox, "scripts"].map({ $0.lowercased() }).contains(name.lowercased()), !isDate(name) else {
            throw Problem("\(name) is taken. Pick another name.")
        }
        guard !FileManager.default.fileExists(atPath: root.appendingPathComponent(name).path) else {
            throw Problem("There is already a project called \(name).")
        }
        return name
    }

    func addProject(_ raw: String) throws {
        let name = try Self.checkName(raw, in: root)
        try FileManager.default.createDirectory(at: root.appendingPathComponent(name), withIntermediateDirectories: true)
        projects = (projects + [name]).sorted { $0.localizedStandardCompare($1) == .orderedAscending }
        current = name
        reload()
    }

    func renameProject(_ old: String, to raw: String) throws {
        let name = try Self.checkName(raw, in: root)
        try FileManager.default.moveItem(at: root.appendingPathComponent(old), to: root.appendingPathComponent(name))
        projects = projects.map { $0 == old ? name : $0 }
        if current == old { current = name }
        reload()
    }

    func rename(_ take: TakeItem, to raw: String) throws {
        var edit = try Edit.load(for: take.movie)
        let title = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        edit.title = title.isEmpty ? nil : title
        try edit.save(for: take.movie)
        reload()
    }

    /// The video and everything made from it.
    nonisolated static func files(of take: TakeItem) throws -> [URL] {
        try FileManager.default.contentsOfDirectory(at: take.folder, includingPropertiesForKeys: nil).filter {
            $0.lastPathComponent.hasPrefix(take.name + ".") || $0.lastPathComponent.hasPrefix(take.name + "_edit_v")
        }
    }

    nonisolated static func day(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: date)
    }

    func move(_ take: TakeItem, to project: String?) throws {
        let target = root.appendingPathComponent(project ?? Self.day(take.date))
        guard target.path != take.folder.path else { return }
        try FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        let files = try Self.files(of: take)
        for file in files where FileManager.default.fileExists(atPath: target.appendingPathComponent(file.lastPathComponent).path) {
            throw Problem("\(file.lastPathComponent) is already in that project.")
        }
        var moved: [URL] = []
        do {
            for file in files {
                try FileManager.default.moveItem(at: file, to: target.appendingPathComponent(file.lastPathComponent))
                moved.append(file)
            }
        } catch {  // all or nothing
            for file in moved { try? FileManager.default.moveItem(at: target.appendingPathComponent(file.lastPathComponent), to: file) }
            throw error
        }
        reload()
    }

    func trash(_ take: TakeItem) throws {
        for file in try Self.files(of: take) { try FileManager.default.trashItem(at: file, resultingItemURL: nil) }
        reload()
    }
}
