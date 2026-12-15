import Foundation

/// Saves so that a crash or a power cut leaves the old file or the new one.
/// The new one is first put in `<file>.journal`, and forced onto the disk.
package enum SafeFile {
    package static func journal(_ url: URL) -> URL { url.appendingPathExtension("journal") }

    package static func write(_ data: Data, to url: URL) throws {
        let journal = journal(url)
        try? FileManager.default.removeItem(at: journal)
        guard FileManager.default.createFile(atPath: journal.path, contents: nil) else { throw CocoaError(.fileWriteUnknown) }
        let file = try FileHandle(forWritingTo: journal)
        do {
            try file.write(contentsOf: data)
            if fcntl(file.fileDescriptor, F_FULLFSYNC) != 0 { try file.synchronize() }
            try file.close()
            try data.write(to: url, options: .atomic)
        } catch {
            try? file.close()
            // The change did not happen, so it must not come back later.
            try? FileManager.default.removeItem(at: journal)
            throw error
        }
        try? FileManager.default.removeItem(at: journal)
    }

    /// nil: there is no file. `works` says if something left in the journal is whole.
    package static func read(_ url: URL, works: (Data) -> Bool) throws -> Data? {
        let journal = journal(url)
        func date(_ u: URL) -> Date? { try? FileManager.default.attributesOfItem(atPath: u.path)[.modificationDate] as? Date }
        if let left = date(journal), let data = try? Data(contentsOf: journal), works(data) {
            let current = date(url)
            let broken = current == nil || (try? JSONSerialization.jsonObject(with: Data(contentsOf: url))) == nil
            if broken || left >= current! { return data }
        }
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try Data(contentsOf: url)
    }
}
