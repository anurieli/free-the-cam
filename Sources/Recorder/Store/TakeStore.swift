import CryptoKit
import Foundation

/// A project on disk: `<Name>.ftc`, a plain folder. See docs/FORMAT.md.
/// Takes recorded before projects had this shape sit in ordinary folders, and stay there.
enum Package {
    static let ext = "ftc"

    struct Info: Codable, Equatable {
        static let schemaName = "freethecam.project/1"
        var schema = schemaName
        var id = UUID()
        var name: String
        var createdAt = Date()
        enum CodingKeys: String, CodingKey { case schema, id, name, createdAt = "created_at" }
    }

    static func url(_ name: String, in root: URL) -> URL { root.appendingPathComponent("\(name).\(ext)", isDirectory: true) }

    /// The project this movie is in. nil: an ordinary folder.
    static func of(_ movie: URL) -> URL? {
        let media = movie.deletingLastPathComponent(), package = media.deletingLastPathComponent()
        return media.lastPathComponent == "media" && package.pathExtension == ext ? package : nil
    }

    static func create(_ package: URL) throws {
        for name in ["media", "takes", "exports", "cache"] {
            try FileManager.default.createDirectory(at: package.appendingPathComponent(name), withIntermediateDirectories: true)
        }
        let file = package.appendingPathComponent("project.json")
        guard !FileManager.default.fileExists(atPath: file.path) else { return }
        try write(Info(name: package.deletingPathExtension().lastPathComponent), to: file)
    }

    static func rename(_ package: URL, to name: String) throws {
        let file = package.appendingPathComponent("project.json")
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        var info = (try? decoder.decode(Info.self, from: Data(contentsOf: file))) ?? Info(name: name)
        info.name = name
        try write(info, to: file)
    }

    private static func write(_ info: Info, to file: URL) throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(info).write(to: file, options: .atomic)
    }
}

/// Everything known about a take in a project: `takes/<take>.json`. The only file that changes.
struct TakeDocument: Codable, Equatable {
    static let schemaName = "freethecam.take/1"

    struct Media: Codable, Equatable {
        enum Role: String, Codable, CaseIterable { case camera, mic, screen }
        var role: Role
        /// In the project's media folder.
        var file: String
        var bytes: Int64
        /// SHA-256 of the size, the first megabyte and the last.
        var fingerprint: String
    }

    var schema = schemaName
    var id: String
    var media: [Media]?
    var recording: Take?
    var edit: Edit?
    var scene: SceneFile?
}

struct NewerFile: LocalizedError {
    var errorDescription: String? { "This was saved by a newer version of Free the Cam." }
}

/// Reads and writes take documents. Any thread.
enum TakeStore {
    private static let lock = NSLock()

    /// nil: the take is in an ordinary folder, with its files beside it.
    static func url(for movie: URL) -> URL? {
        Package.of(movie)?.appendingPathComponent("takes/\(movie.deletingPathExtension().lastPathComponent).json")
    }

    /// Throws when the file is there but cannot be read, so it is never replaced by mistake.
    static func read(_ movie: URL) throws -> TakeDocument {
        guard let url = url(for: movie), FileManager.default.fileExists(atPath: url.path) else {
            return TakeDocument(id: movie.deletingPathExtension().lastPathComponent)
        }
        let data = try Data(contentsOf: url)
        struct Header: Decodable { let schema: String }
        guard try JSONDecoder().decode(Header.self, from: data).schema == TakeDocument.schemaName else { throw NewerFile() }
        return try JSONDecoder().decode(TakeDocument.self, from: data)
    }

    static func update(_ movie: URL, _ body: (inout TakeDocument) -> Void) throws {
        guard let url = url(for: movie) else { throw CocoaError(.fileNoSuchFile) }
        try lock.withLock {
            let old = try read(movie)
            var new = old
            body(&new)
            guard new != old || !FileManager.default.fileExists(atPath: url.path) else { return }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
            try encoder.encode(new).write(to: url, options: .atomic)
        }
    }

    /// Notes what was recorded, so a file that was swapped or damaged can be found out.
    static func register(_ movie: URL) throws {
        let name = movie.deletingPathExtension()
        let files: [(TakeDocument.Media.Role, URL)] = [(.camera, movie), (.mic, name.appendingPathExtension("WAV")), (.screen, SceneFile.screenURL(for: movie))]
        let media = try files.filter { FileManager.default.fileExists(atPath: $0.1.path) }.map { role, url -> TakeDocument.Media in
            let (bytes, print) = try fingerprint(url)
            return .init(role: role, file: url.lastPathComponent, bytes: bytes, fingerprint: print)
        }
        try update(movie) { $0.media = media }
    }

    static func fingerprint(_ url: URL) throws -> (Int64, String) {
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        let size = try file.seekToEnd(), block: UInt64 = 1 << 20
        var hash = SHA256()
        hash.update(data: Data("\(size)".utf8))
        for start in [0, size > block ? size - block : 0] {
            try file.seek(toOffset: start)
            hash.update(data: try file.read(upToCount: Int(block)) ?? Data())
        }
        return (Int64(size), hash.finalize().map { String(format: "%02x", $0) }.joined())
    }
}

extension Take {
    /// What was recorded, wherever it is kept.
    static func load(for movie: URL) -> Take? {
        if Package.of(movie) != nil { return (try? TakeStore.read(movie))?.recording }
        return try? JSONDecoder().decode(Take.self, from: Data(contentsOf: movie.deletingPathExtension().appendingPathExtension("take.json")))
    }
}
