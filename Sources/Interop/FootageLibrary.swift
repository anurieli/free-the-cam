import Foundation
import SQLite3

/// A look at Footage's library. Nothing in it is ever changed.
package struct FootageClip: Identifiable, Equatable {
    package let id: String, name: String
    package let filmed: Date?, imported: Date?
    package let length: Double
    package let camera: String
    /// nil: the drive it's on isn't plugged in.
    package let file: URL?
    /// Which drive that is.
    package let drive: String?
    package let picture: URL?
    /// A small copy on this Mac that plays with the drive unplugged. nil: Footage has not made one yet.
    package let preview: URL?
    /// OpenCam's own name for it, when it started as a take here.
    package let take: String?
    /// On the archive drive.
    package let archived: Bool

    package init(id: String, name: String, filmed: Date?, imported: Date?, length: Double, camera: String, file: URL?, drive: String?, picture: URL?, preview: URL? = nil, take: String? = nil, archived: Bool = false) {
        self.id = id
        self.name = name
        self.filmed = filmed
        self.imported = imported
        self.length = length
        self.camera = camera
        self.file = file
        self.drive = drive
        self.picture = picture
        self.preview = preview
        self.take = take
        self.archived = archived
    }
}

package enum FootageLibrary {
    package static var home: URL { FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".footage") }

    /// Newest first. Footage's own list (`footage clips --json`) when it has one, so nothing here depends on
    /// how Footage keeps its files. An older Footage has no list, and its files are read the old way.
    package static func clips(tool: URL? = FootageHandoff.findTool()) -> [FootageClip] {
        if let tool, let data = run(tool, ["clips", "--json"]), let listed = listed(data) { return listed }
        return clips(in: home)
    }

    /// What `footage clips --json` printed. nil: not a list this app knows how to read.
    package static func listed(_ data: Data) -> [FootageClip]? {
        struct List: Decodable { let schema: String; let clips: [Row] }
        struct Row: Decodable {
            let id: String, name: String
            let take: String?, file: String?, drive: String?, captured_at: String?, imported_at: String?
            let duration: Double?, camera: String?, thumbnail: String?, preview: String?, `where`: String?
        }
        guard let list = try? JSONDecoder().decode(List.self, from: data), list.schema.hasPrefix("footage.clips/1") else { return nil }
        func url(_ path: String?) -> URL? { path.map { URL(fileURLWithPath: $0) } }
        return list.clips.filter { isVideo($0.name) }.map {
            .init(id: $0.id, name: $0.name, filmed: date($0.captured_at), imported: date($0.imported_at), length: $0.duration ?? 0, camera: $0.camera ?? "",
                  file: url($0.file), drive: $0.drive, picture: url($0.thumbnail), preview: url($0.preview), take: $0.take, archived: $0.where == "archive")
        }
    }

    private static func run(_ tool: URL, _ arguments: [String]) -> Data? {
        let process = Process(), out = Pipe()
        process.executableURL = tool
        process.arguments = arguments
        var env = ProcessInfo.processInfo.environment
        env["PATH"] = FootageHandoff.searchPath.joined(separator: ":")
        process.environment = env
        process.standardInput = FileHandle.nullDevice
        process.standardOutput = out
        process.standardError = FileHandle.nullDevice
        guard (try? process.run()) != nil else { return nil }
        let data = out.fileHandleForReading.readDataToEndOfFile()  // read before waiting: a long list fills the pipe
        process.waitUntilExit()
        return process.terminationStatus == 0 ? data : nil
    }

    private static func date(_ s: String?) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ss"
        return s.flatMap { f.date(from: String($0.prefix(19))) }
    }

    /// The old way, straight from Footage's files. Newest first.
    package static func clips(in home: URL, volumes: URL = URL(fileURLWithPath: "/Volumes")) -> [FootageClip] {
        let fm = FileManager.default, config = (try? String(contentsOf: home.appendingPathComponent("config.toml"), encoding: .utf8)) ?? ""
        func setting(_ key: String, in text: String) -> String? {
            text.range(of: "(?m)^\(key)\\s*=\\s*\"[^\"]*\"", options: .regularExpression).map { String(text[$0].split(separator: "\"", omittingEmptySubsequences: false)[1]) }
        }
        func camera(_ device: String) -> String {
            guard let start = config.range(of: "[cameras.\(device)]") else { return device }
            return setting("label", in: String(config[start.upperBound...].components(separatedBy: "\n[")[0])) ?? device
        }
        func picture(_ id: String) -> URL? {
            let url = home.appendingPathComponent("thumbs/\(id).jpg")
            return fm.fileExists(atPath: url.path) ? url : nil
        }
        var out: [FootageClip] = []
        // Waiting on this Mac.
        struct Waiting: Decodable { let id: String, name: String; let duration: Double?, captured_at: String?, device: String?, pulled_at: String? }
        let inbox = home.appendingPathComponent("inbox")
        for folder in (try? fm.contentsOfDirectory(at: inbox, includingPropertiesForKeys: nil)) ?? [] {
            guard let data = try? Data(contentsOf: folder.appendingPathComponent("clip.json")), let c = try? JSONDecoder().decode(Waiting.self, from: data) else { continue }
            let file = folder.appendingPathComponent(c.name)
            guard isVideo(c.name), !c.name.contains("/"), fm.fileExists(atPath: file.path) else { continue }
            out.append(.init(id: c.id, name: c.name, filmed: date(c.captured_at), imported: date(c.pulled_at), length: c.duration ?? 0,
                             camera: camera(c.device ?? ""), file: file, drive: nil, picture: picture(c.id)))
        }
        // In its library.
        for row in rows(home.appendingPathComponent("library.db")) {
            guard let id = row["id"], let path = row["rel_path"], !out.contains(where: { $0.id == id }), isVideo(path), !path.contains("..") else { continue }
            let drive = setting(row["location"] == "archive" ? "archive_volume_name" : "library_volume_name", in: config) ?? "Footage's drive"
            // `location` says which drive.
            let found = ["Footage Library", "Footage Archive", "Footage", ""].map { volumes.appendingPathComponent(drive).appendingPathComponent($0).appendingPathComponent(path) }
                .first { fm.fileExists(atPath: $0.path) }
            out.append(.init(id: id, name: row["original_name"] ?? (path as NSString).lastPathComponent, filmed: date(row["captured_at"]), imported: date(row["imported_at"]),
                             length: Double(row["duration"] ?? "") ?? 0, camera: camera(row["device"] ?? ""), file: found, drive: drive, picture: picture(id), archived: row["location"] == "archive"))
        }
        return out.sorted { ($0.filmed ?? .distantPast) > ($1.filmed ?? .distantPast) }
    }

    private static func isVideo(_ name: String) -> Bool { ["mov", "mp4", "m4v"].contains((name as NSString).pathExtension.lowercased()) }

    private static func rows(_ file: URL) -> [[String: String]] {
        var db: OpaquePointer?
        defer { sqlite3_close(db) }
        guard FileManager.default.fileExists(atPath: file.path), sqlite3_open_v2(file.path, &db, SQLITE_OPEN_READONLY, nil) == SQLITE_OK else { return [] }
        sqlite3_busy_timeout(db, 1000)
        var query: OpaquePointer?
        defer { sqlite3_finalize(query) }
        guard sqlite3_prepare_v2(db, "SELECT id, rel_path, original_name, captured_at, imported_at, duration, device, location FROM clips", -1, &query, nil) == SQLITE_OK else { return [] }
        var out: [[String: String]] = []
        while sqlite3_step(query) == SQLITE_ROW {
            var row: [String: String] = [:]
            for i in 0..<sqlite3_column_count(query) {
                if let name = sqlite3_column_name(query, i), let text = sqlite3_column_text(query, i) { row[String(cString: name)] = String(cString: text) }
            }
            out.append(row)
        }
        return out
    }
}
