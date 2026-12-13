import Foundation

/// The go-to folders of Save To: the last folders the person saved finished videos into, last used first.
package enum SaveLocations {
    package static let key = "saveLocations"
    /// The one folder kept before 1.48.
    package static let older = "mediaFolder"
    package static let most = 6

    /// Those that still exist. With none, Movies.
    package static func load(_ defaults: UserDefaults, home: URL = FileManager.default.homeDirectoryForCurrentUser) -> [URL] {
        var paths = defaults.stringArray(forKey: key) ?? []
        if paths.isEmpty, let one = defaults.string(forKey: older) { paths = [one] }
        let found = paths.map { URL(fileURLWithPath: $0) }.filter { var dir: ObjCBool = false; return FileManager.default.fileExists(atPath: $0.path, isDirectory: &dir) && dir.boolValue }
        return found.isEmpty ? [home.appendingPathComponent("Movies", isDirectory: true)] : found
    }

    /// Puts a folder first, once.
    package static func use(_ folder: URL, _ defaults: UserDefaults) {
        let path = folder.standardizedFileURL.path
        let paths = [path] + (defaults.stringArray(forKey: key) ?? defaults.string(forKey: older).map { [$0] } ?? []).filter { URL(fileURLWithPath: $0).standardizedFileURL.path != path }
        defaults.set(Array(paths.prefix(most)), forKey: key)
    }

    package static func forget(_ folder: URL, _ defaults: UserDefaults) {
        let path = folder.standardizedFileURL.path
        defaults.set((defaults.stringArray(forKey: key) ?? []).filter { URL(fileURLWithPath: $0).standardizedFileURL.path != path }, forKey: key)
    }

    package static func clear(_ defaults: UserDefaults) {
        defaults.removeObject(forKey: key)
        defaults.removeObject(forKey: older)
    }

    /// The names shown: the folder's name, and its parent's when two have the same name.
    package static func names(_ folders: [URL]) -> [String] {
        let plain = folders.map { FileManager.default.displayName(atPath: $0.path) }
        return zip(folders, plain).map { folder, name in
            plain.filter { $0 == name }.count > 1 ? "\(name) (\(folder.deletingLastPathComponent().lastPathComponent))" : name
        }
    }
}
