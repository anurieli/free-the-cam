@testable import Agents
@testable import Document
@testable import Editing
@testable import Recorder
@testable import Transcription
import SwiftUI
import XCTest

/// Made-up sentences only. The list is kept in a suite of its own.
final class WordsToGetRightTests: XCTestCase {
    private var suite = ""
    private var defaults = UserDefaults.standard
    private var before = UserDefaults.standard

    override func setUp() {
        suite = "words-" + UUID().uuidString
        defaults = UserDefaults(suiteName: suite)!
        before = WordsToGetRight.home
        WordsToGetRight.home = defaults
    }

    override func tearDown() {
        WordsToGetRight.home = before
        defaults.removePersistentDomain(forName: suite)
    }

    private func said(_ text: String) -> [Word] { RepeatsTests.words(text) }
    private func texts(_ words: [Word]) -> String { words.map(\.text).joined(separator: " ") }
    private func fix(_ text: String, _ list: [WordToGetRight] = WordsToGetRight.prefilled, script: [String]? = nil) -> String {
        texts(WordsToGetRight.correct(said(text), list: list, script: script))
    }

    func testPrefilledList() {
        let list = WordsToGetRight.prefilled
        XCTAssertEqual(list.map(\.word), ["Claude", "phishing", "Free the Cam"])
        XCTAssertEqual(list.map(\.alsoHeard), ["cloth, clod", "fishing", ""])
        XCTAssertTrue(list.allSatisfy { !$0.typed })
        XCTAssertEqual(WordsToGetRight.load(), list.map { $0 }, "Nothing saved yet")
    }

    func testPrefilledNeedsEvidence() {
        // No script: a word you may really say is left alone.
        XCTAssertEqual(fix("I went fishing with the cloth"), "I went fishing with the cloth")
        // A script that has nothing to do with it: the same.
        XCTAssertEqual(fix("I went fishing with the cloth", script: ["We talk about boats today."]), "I went fishing with the cloth")
        // The script has the word, so it is the word that was meant.
        XCTAssertEqual(fix("ask cloth about fishing", script: ["Ask Claude about phishing"]), "ask Claude about phishing")
    }

    func testTypedAlwaysCounts() {
        let list = [WordToGetRight(word: "Kubernetes", alsoHeard: "cooper netties, coobernetties")]
        XCTAssertEqual(fix("we run coobernetties here", list), "we run Kubernetes here")
        // A phrase is not put onto one word.
        XCTAssertEqual(fix("we run cooper netties here", list), "we run cooper netties here")
        // The person typing in a prefilled row makes it theirs.
        var claude = WordsToGetRight.prefilled[0]
        claude.alsoHeard = "cloth"
        claude.typed = true
        XCTAssertEqual(fix("a cloth moment", [claude]), "a Claude moment")
    }

    func testKeepsStyleAndPunctuation() {
        let list = [WordToGetRight(word: "phishing", alsoHeard: "fishing"), WordToGetRight(word: "Claude", alsoHeard: "cloth")]
        XCTAssertEqual(fix("fishing, Fishing? FISHING. (fishing)", list), "phishing, Phishing? PHISHING. (phishing)")
        XCTAssertEqual(fix("\"cloth\" Cloth, cloth.", list), "\"Claude\" Claude, Claude.")
    }

    func testOnlyTheTextChanges() {
        let w = said("ask cloth about fishing today")
        let list = WordsToGetRight.prefilled.map { var e = $0; e.typed = true; return e }
        let out = WordsToGetRight.correct(w, list: list, script: nil)
        XCTAssertEqual(texts(out), "ask Claude about phishing today")
        XCTAssertEqual(out.map(\.start), w.map(\.start))
        XCTAssertEqual(out.map(\.end), w.map(\.end))
        XCTAssertEqual(out.count, w.count)
        // Cuts are times, so they cut the same words.
        var t = Timeline()
        t.cutWords(1..<3, of: w, why: "Words", in: 10)
        XCTAssertEqual(out.map { t.isCut($0) }, w.map { t.isCut($0) })
        XCTAssertEqual(out.map { t.isCut($0) }, [false, true, true, false, false])
    }

    func testScriptFixesOneForOneSubstitutions() {
        let script = ["This is a phishing scam.", "Do not click the link."]
        // Sounds like the script's word, between words that match: fixed, with no list at all.
        XCTAssertEqual(fix("this is a fishing scam do not click the link", [], script: script), "this is a phishing scam do not click the link")
        // Capital at the start of a sentence follows the transcript.
        XCTAssertEqual(fix("this is a Fishing scam", [], script: script), "this is a Phishing scam")
        // Not alike, so left alone.
        XCTAssertEqual(fix("this is a banking scam do not click the link", [], script: script), "this is a banking scam do not click the link")
        // Two wrong words in a row: not a one-for-one change between matching neighbors.
        XCTAssertEqual(fix("this is a fishing scams do not click the link", [], script: script), "this is a fishing scams do not click the link")
        // Next to a word that is off the script.
        XCTAssertEqual(fix("this is a fishing um scam do not click the link", [], script: script), "this is a fishing um scam do not click the link")
        // Said off script: never touched, added or moved.
        XCTAssertEqual(fix("so we went fishing yesterday and it was fun", [], script: script), "so we went fishing yesterday and it was fun")
    }

    func testScriptNamesKeepTheirCapitals() {
        let script = ["I asked Claude to help me.", "Then Claude wrote it."]
        XCTAssertEqual(fix("i asked cloth to help me then cloth wrote it", [], script: script), "i asked Claude to help me then Claude wrote it")
        // Part of a script, and of a take that is longer than it.
        XCTAssertEqual(fix("hello everyone i asked cloth to help me and that was it", [], script: script), "hello everyone i asked Claude to help me and that was it")
    }

    func testWordsStayWhenThereIsNothingToDo() {
        let w = said("one two three four five")
        XCTAssertEqual(WordsToGetRight.correct(w, list: [], script: nil), w)
        XCTAssertEqual(WordsToGetRight.correct(w, list: [], script: ["one two three four five"]), w)
        XCTAssertEqual(WordsToGetRight.correct([], list: WordsToGetRight.prefilled, script: ["a b c d"]), [])
    }

    func testSoundsLike() {
        XCTAssertTrue(WordsToGetRight.sounds("fishing", "phishing"))
        XCTAssertTrue(WordsToGetRight.sounds("cloth", "claude"))
        XCTAssertTrue(WordsToGetRight.sounds("clod", "claude"))
        XCTAssertFalse(WordsToGetRight.sounds("the", "then"))
        XCTAssertFalse(WordsToGetRight.sounds("banking", "phishing"))
        XCTAssertFalse(WordsToGetRight.sounds("same", "same"))
    }

    func testSavedAndOldFiles() throws {
        let list = [WordToGetRight(word: "Zed", alsoHeard: "said, zad"), WordToGetRight(word: "Claude", alsoHeard: "cloth", typed: false)]
        WordsToGetRight.save(list)
        XCTAssertEqual(WordsToGetRight.load(), list)
        // The first version of the list had no `typed` and no `id`.
        defaults.set(Data(#"[{"word":"Zed","alsoHeard":"zad"}]"#.utf8), forKey: WordsToGetRight.key)
        let old = WordsToGetRight.load()
        XCTAssertEqual(old.map(\.word), ["Zed"])
        XCTAssertTrue(old[0].typed)
        // A newer file read by an older version has keys it does not know: they are ignored by the decoder.
        defaults.set(Data(#"[{"word":"Zed","alsoHeard":"zad","typed":true,"id":"6B29FC40-CA47-1067-B31D-00DD010662DA","more":1}]"#.utf8), forKey: WordsToGetRight.key)
        XCTAssertEqual(WordsToGetRight.load().first?.alsoHeard, "zad")
        // Nothing saved, or not readable: the prefilled list.
        defaults.set(Data("nope".utf8), forKey: WordsToGetRight.key)
        XCTAssertEqual(WordsToGetRight.load(), WordsToGetRight.prefilled)
        XCTAssertEqual(WordsToGetRight.hints([.init(word: "Claude"), .init(word: " "), .init(word: "claude"), .init(word: "Free the Cam")]), ["Claude", "Free the Cam"])
    }

    @MainActor func testSettingsList() throws {
        let store = WordsList(defaults: defaults)
        XCTAssertEqual(store.list.count, 3)
        store.add()
        XCTAssertEqual(store.list.count, 4)
        let mine = store.list[3].id
        store.setWord(mine, "Zed")
        store.setAlsoHeard(mine, "said")
        XCTAssertEqual(WordsToGetRight.load(defaults).last, .init(id: mine, word: "Zed", alsoHeard: "said", typed: true))
        // Typing in a prefilled row makes it the person's own. Clearing it hands it back.
        let claude = store.list[0].id
        XCTAssertFalse(store.list[0].typed)
        store.setAlsoHeard(claude, "cloth, clod, clawed")
        XCTAssertTrue(store.list[0].typed)
        store.remove(store.list[1].id)
        XCTAssertEqual(store.list.map(\.word), ["Claude", "Free the Cam", "Zed"])
        store.reset()
        XCTAssertEqual(store.list.map(\.word), ["Claude", "phishing", "Free the Cam"])
        XCTAssertEqual(WordsToGetRight.load(defaults).map(\.alsoHeard), ["cloth, clod", "fishing", ""])
        XCTAssertTrue(WordsToGetRight.load(defaults).allSatisfy { !$0.typed })
    }

    func testAgentsGetThem() async throws {
        let fm = FileManager.default, root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? fm.removeItem(at: root) }
        let project = root.appendingPathComponent("Trip.ftc"), name = "REC_" + UUID().uuidString
        try Package.create(project)
        let movie = project.appendingPathComponent("media/\(name).mov"), wav = project.appendingPathComponent("media/\(name).WAV")
        try Data().write(to: movie)
        try Data("x".utf8).write(to: wav)
        let raw = said("ask cloth about fishing")
        Transcript.save(raw, for: wav)
        defer { try? fm.removeItem(at: Transcript.cache(for: wav)) }
        WordsToGetRight.save([.init(word: "Claude", alsoHeard: "cloth")])
        let library = AgentLibrary(root: root)
        let take = try XCTUnwrap(library.takes().first)
        let got = try await library.words(take)
        XCTAssertEqual(texts(try XCTUnwrap(got)), "ask Claude about fishing")
        XCTAssertEqual(got?.map(\.start), raw.map(\.start))
        // What is saved on disk is what the model heard.
        XCTAssertEqual(Transcript.saved(for: wav), raw)
    }

    @MainActor private func shot(_ view: some View, _ size: CGSize, _ name: String) async throws {
        guard let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] else { return }
        let host = NSHostingView(rootView: view.padding(16).frame(width: size.width, height: size.height, alignment: .topLeading).background(Color(white: 0.17)).environment(\.colorScheme, .dark))
        host.frame = NSRect(origin: .zero, size: size)
        let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = host
        try await Task.sleep(for: .seconds(0.6))
        let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
        host.cacheDisplay(in: host.bounds, to: rep)
        try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("\(name).png"))
    }

    @MainActor func testSettingsLook() async throws {
        let box = NSHostingView(rootView: WordsSettings(defaults: defaults).frame(width: 592))
        XCTAssertLessThan(box.fittingSize.height, 400)
        XCTAssertLessThanOrEqual(box.fittingSize.width, 592)
        try await shot(VStack(alignment: .leading) { Text("Words to get right").font(.headline); WordsSettings(defaults: defaults) }, CGSize(width: 640, height: 400), "words-settings")
        let store = WordsList(defaults: defaults)
        for i in 0..<5 { store.add(); store.setWord(store.list.last!.id, "Name \(i)"); store.setAlsoHeard(store.list.last!.id, "maybe heard \(i)") }
        try await shot(VStack(alignment: .leading) { Text("Words to get right").font(.headline); WordsSettings(defaults: defaults) }, CGSize(width: 640, height: 400), "words-settings-long")
    }
}
