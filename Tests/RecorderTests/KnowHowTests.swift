@testable import Ideas
import XCTest

final class KnowHowTests: XCTestCase {
    private let fm = FileManager.default
    private var root = URL(fileURLWithPath: "/")
    private func put(_ path: String, _ text: String) throws {
        let url = root.appendingPathComponent(path)
        try fm.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Data(text.utf8).write(to: url)
    }
    override func setUpWithError() throws {
        root = fm.temporaryDirectory.appendingPathComponent("knowhow-" + UUID().uuidString)
        try fm.createDirectory(at: root, withIntermediateDirectories: true)
    }
    override func tearDown() { try? fm.removeItem(at: root) }

    func testSkills() throws {
        try put("quick-cut/SKILL.md", """
        ---
        name: quick-cut
        description: >
          Cuts a **long** talk
          down. Use when someone says "cut it". Not for music.
        ---
        # Quick cut

        ## Lessons log

        Newest first.

        - 2026-03-04: **Keep** the breath
          before the point.
          - Even a short one.
        - No date here
        ```
        - not a lesson
        ```

        ### More of them
        1. Third

        ## Steps
        - not this
        """)
        try put("plain/SKILL.md", "---\nname: plain\ndescription: \"Just: a skill\"\n---\nText\n")
        try put("write/script-help/SKILL.md", "Nothing said.\n")
        try put("_TEMPLATE/SKILL.md", "---\nname: no\n---\n")
        try put("notes/README.md", "no")
        try put("elsewhere/real/SKILL.md", "---\nname: real\n---\n")
        try fm.createSymbolicLink(at: root.appendingPathComponent("linked"), withDestinationURL: root.appendingPathComponent("elsewhere/real"))
        let all = KnowHow.skills(in: root)
        XCTAssertEqual(all.map(\.name), ["Plain", "Quick cut", "Real", "Script help"])
        XCTAssertEqual(all.map(\.group), [nil, nil, "Elsewhere", "Write"])
        let cut = all[1]
        XCTAssertEqual(cut.about, "Cuts a long talk down.")
        XCTAssertEqual(cut.lessons.map(\.text), ["Keep the breath before the point. Even a short one.", "No date here", "Third"])
        XCTAssertEqual(cut.lessons.map { $0.date != nil }, [true, false, false])
        XCTAssertEqual(all[0].about, "Just: a skill")
        XCTAssertEqual(all[0].lessons, [], "No such section, so none, not a guess")
        XCTAssertLessThan(abs(all[0].changed.timeIntervalSinceNow), 60)
        XCTAssertEqual(KnowHow.skills(in: root.appendingPathComponent("gone")), [])
    }

    func testStyles() throws {
        try put("board/STYLE.md", "---\nsource: https://example.com/v\ncreated: 2026-05-06\n---\n# Edit style: Drawn board\n\n> quote\n\n**A still picture.** The space beside you\nfills up.\n\nMore.\n")
        try put("stack/STYLE.md", "# Stacked\n\n- list\n\nWords build up.\n\nSource: a short film\n")
        try put("references/README.md", "no")
        let all = KnowHow.styles(in: root)
        XCTAssertEqual(all.map(\.name), ["Stacked", "Drawn board"])
        XCTAssertEqual(all.map(\.about), ["Words build up.", "A still picture. The space beside you fills up."])
        XCTAssertEqual(all.map(\.source), ["a short film", "https://example.com/v"])
    }
}
