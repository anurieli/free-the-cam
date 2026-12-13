import XCTest
@testable import Document
@testable import Recorder

final class ExportsTests: XCTestCase {
    private let fm = FileManager.default
    private var dir = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        dir = fm.temporaryDirectory.appendingPathComponent("exports-\(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? fm.removeItem(at: dir) }

    func testNames() {
        func p(_ s: String) -> String? { Exports.parse(s, take: "REC_1").map { "\($0.kind)|\($0.version)|\($0.title ?? "-")" } }
        XCTAssertEqual(p("REC_1_reel_v1"), "reel|1|-")
        XCTAssertEqual(p("REC_1_for-claude_v12 - cyber baby"), "for-claude|12|cyber baby")
        XCTAssertEqual(p("REC_1_edit_v3 - My Title.mp4"), "edit|3|My Title")
        XCTAssertEqual(p("REC_1_edit_v3.m4a"), "edit|3|-")
        XCTAssertEqual(p("REC_1_long_form_cut_v2"), "long_form_cut|2|-", "A kind may hold _")
        XCTAssertEqual(p("REC_1_reel_v2 - v1.5 notes"), "reel|2|v1.5 notes", "A dot in a title isn't an extension")
        XCTAssertEqual(p("REC_1_reel_v2 - Take 2.mov"), "reel|2|Take 2")
        XCTAssertNil(p("REC_12_reel_v1"), "REC_1 never matches REC_12")
        XCTAssertNil(p("REC_1.mov"))
        XCTAssertNil(p("REC_1_reel"))
        XCTAssertNil(p("REC_1_reel_vx"))
        XCTAssertNil(p("REC_1_reel_v1junk"))
        XCTAssertNil(p("REC_1__v1"))
    }

    func testList() throws {
        let package = dir.appendingPathComponent("P.ftc")
        try Package.create(package)
        let movie = package.appendingPathComponent("media/REC_1.mov")
        try Data().write(to: movie)
        let exports = package.appendingPathComponent("exports")
        XCTAssertEqual(Exports.folder(of: movie), exports)
        func folder(_ name: String, _ files: [String], age: Double) throws -> URL {
            let url = exports.appendingPathComponent(name)
            try fm.createDirectory(at: url, withIntermediateDirectories: true)
            for f in files { try Data("x".utf8).write(to: url.appendingPathComponent(f)) }
            try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -age)], ofItemAtPath: url.path)
            return url
        }
        try folder("REC_1_raw_v2", ["README.txt"], age: 300)
        let reel = try folder("REC_1_reel_v1", ["02 B.mp4", "01 A.mp4", "04 Caption.md", "notes.md"], age: 10)
        try folder("REC_12_reel_v1", ["a.mp4"], age: 0)
        let video = exports.appendingPathComponent("REC_1_edit_v1 - Hi.mp4")
        try Data().write(to: video)
        try fm.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -100)], ofItemAtPath: video.path)
        try Data().write(to: exports.appendingPathComponent("REC_1_edit_v9.txt"))

        let all = Exports.of(movie)
        XCTAssertEqual(all.map(\.label), ["Reel v1", "Video v1 - Hi", "Raw package v2"], "Newest first, only this take's")
        XCTAssertEqual(all[0].videos.map(\.lastPathComponent), ["01 A.mp4", "02 B.mp4"])
        XCTAssertEqual(all[0].caption?.lastPathComponent, "04 Caption.md")
        XCTAssertEqual(all[0].url.resolvingSymlinksInPath().path, reel.resolvingSymlinksInPath().path)
        XCTAssertEqual(all[1].videos.map { $0.resolvingSymlinksInPath().path }, [video.resolvingSymlinksInPath().path])
        XCTAssertTrue(all[2].videos.isEmpty)

        // They move and go to the Trash with the take.
        let files = try TakeLibrary.files(of: movie).map(\.lastPathComponent)
        XCTAssertTrue(files.contains("REC_1_reel_v1") && files.contains("REC_1_raw_v2"), "\(files)")
        XCTAssertFalse(files.contains("REC_12_reel_v1"))
        XCTAssertTrue(Exports.of(dir.appendingPathComponent("none/media/REC_1.mov")).isEmpty)
    }

    func testCaption() throws {
        let url = dir.appendingPathComponent("caption.md")
        try "---\nfor: reels\n---\n\nHello.\n\nSecond line.\n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertEqual(Exports.captionText(url), "Hello.\n\nSecond line.")
        try "  \n".write(to: url, atomically: true, encoding: .utf8)
        XCTAssertNil(Exports.captionText(url))
        XCTAssertNil(Exports.captionText(dir.appendingPathComponent("missing.md")))
    }
}
