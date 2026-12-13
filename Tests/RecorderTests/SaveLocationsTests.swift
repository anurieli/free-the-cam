import XCTest
@testable import Document

final class SaveLocationsTests: XCTestCase {
    private let fm = FileManager.default

    func testGoToFolders() throws {
        let suite = "save-locations-\(UUID().uuidString)"
        let d = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { d.removePersistentDomain(forName: suite) }
        let root = fm.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        func dir(_ p: String) throws -> URL { let u = root.appendingPathComponent(p, isDirectory: true); try fm.createDirectory(at: u, withIntermediateDirectories: true); return u }
        let home = try dir("home"), movies = try dir("home/Movies")
        func paths() -> [String] { SaveLocations.load(d, home: home).map { $0.resolvingSymlinksInPath().path } }

        XCTAssertEqual(paths(), [movies.resolvingSymlinksInPath().path], "Movies with none")
        // The one folder kept before carries over.
        let old = try dir("Old")
        d.set(old.path, forKey: SaveLocations.older)
        XCTAssertEqual(paths(), [old.resolvingSymlinksInPath().path])
        let a = try dir("A/Reels"), b = try dir("B/Reels")
        SaveLocations.use(a, d)
        SaveLocations.use(b, d)
        SaveLocations.use(a, d)
        XCTAssertEqual(paths(), [a, b, old].map { $0.resolvingSymlinksInPath().path }, "Last used first, once each")
        XCTAssertEqual(SaveLocations.names([a, b, old]), ["Reels (A)", "Reels (B)", "Old"], "Same names say their parent")
        // A folder that is gone isn't listed, and is forgotten.
        try fm.removeItem(at: b)
        XCTAssertEqual(paths().count, 2)
        SaveLocations.forget(b, d)
        XCTAssertEqual(d.stringArray(forKey: SaveLocations.key)?.count, 2)
        for i in 0..<10 { SaveLocations.use(try dir("n\(i)"), d) }
        XCTAssertEqual(paths().count, SaveLocations.most)
        SaveLocations.clear(d)
        XCTAssertEqual(paths(), [movies.resolvingSymlinksInPath().path])
    }
}
