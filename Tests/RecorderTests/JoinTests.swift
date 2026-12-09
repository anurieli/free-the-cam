import AVFoundation
import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Editing
@testable import Recorder
@testable import Render
@testable import Transcription

/// Where an added part meets the recording. Words only: nothing is played, asked or recorded.
final class JoinTests: XCTestCase {
    private let part = UUID()

    /// Words a third of a second apart. "/" is a pause of a second. `cut` puts them in an added part, in that part's own time.
    private func said(_ text: String, from: Double = 0, cut: UUID? = nil) -> [Word] {
        RepeatsTests.words(text, from: from).map { var w = $0; w.cut = cut; return w }
    }

    private func insert(at t: Double = 5, length: Double = 20) -> Timeline {
        var tl = Timeline()
        tl.cuts = [.init(id: part, start: t, end: t, why: "Added", fill: .init(file: "part.mov", parts: [.init(start: 0, end: length)]))]
        return tl
    }

    private func over(_ start: Double, _ end: Double) -> Timeline {
        var tl = Timeline()
        tl.cuts = [.init(id: part, start: start, end: end, why: "Added", fill: .init(file: "part.mov", parts: [.init(start: 0, end: 20)]))]
        return tl
    }

    private func spoken(_ found: [Timeline.Suggestion], _ all: [Word]) -> [String] {
        found.map { s in all.filter { $0.cut == nil && $0.start >= s.range.start - 0.001 && $0.end <= s.range.end + 0.001 }.map(\.text).joined(separator: " ") }
    }

    func testInsertAfterACopy() {
        let main = said("Today I will show you how to set the light. Put the phone by a window every time.")
        let added = said("Put the phone by a window every time because the light is soft.", cut: part)
        let found = Joins.find(in: main + added, insert(at: main.last!.end))
        XCTAssertEqual(spoken(found.repeats, main), ["Put the phone by a window every time."])
        XCTAssertEqual(found.repeats.map(\.hint.reason), ["Said again after the insert"])
        XCTAssertTrue(found.repeats.allSatisfy { $0.hint.join == true && $0.hint.keep == nil })
        XCTAssertTrue(found.slips.isEmpty)
    }

    func testInsertBeforeACopy() {
        let main = said("So we start. Then we talk about sound. Put the phone by a window every time.")
        let at = main[3].end + 0.1
        let before = main.filter { $0.end <= at }, after = main.filter { $0.end > at }
        let added = said("Put the phone by a window every time. Next", cut: part)
        let found = Joins.find(in: before + added + after, insert(at: at))
        XCTAssertEqual(spoken(found.repeats, main), ["Put the phone by a window every time."])
        XCTAssertEqual(found.repeats.map(\.hint.reason), ["Already said in the insert"])
    }

    func testBothSides() {
        let main = said("Put the phone by a window every time. Then we talk about sound. / Put the phone by a window every time.")
        let split = main.firstIndex { $0.text == "Then" }! + 5
        let before = Array(main[..<split]), after = Array(main[split...])
        let added = said("Put the phone by a window every time.", cut: part)
        let found = Joins.find(in: before + added + after, insert(at: before.last!.end + 0.1))
        XCTAssertEqual(found.repeats.count, 2)
        XCTAssertEqual(Set(found.repeats.map(\.hint.reason)), ["Said again after the insert", "Already said in the insert"])
        XCTAssertEqual(spoken(found.repeats, main).filter { $0 == "Put the phone by a window every time." }.count, 2)
    }

    func testRecordedOver() {
        let main = said("First we talk about the light today. Then we talk about sound. And that is all for now.")
        let cutFrom = main.firstIndex { $0.text == "Then" }!, cutTo = main.firstIndex { $0.text == "And" }!
        let tl = over(main[cutFrom].start, main[cutTo].start)
        let added = said("First we talk about the light. Done.", cut: part)
        let found = Joins.find(in: Array(main[..<cutFrom]) + added + Array(main[cutTo...]), tl)
        XCTAssertEqual(spoken(found.repeats, main), ["First we talk about the light"])
        XCTAssertEqual(found.repeats.map(\.hint.reason), ["Said again after the recorded over part"])
        // What was recorded over is not read: it is cut already.
        let withOld = Joins.find(in: Array(main[..<cutTo]) + added + Array(main[cutTo...]), tl)
        XCTAssertEqual(withOld.repeats.count, 1)
    }

    func testContinued() {
        let first = said("Today I will show you how to set the light. Put the phone by a window every time.")
        let again = said("Put the phone by a window every time because the light is soft.", from: first.last!.end + 0.2)
        let found = Joins.find(in: first + again, Timeline(), continued: [first.last!.end + 0.1])
        XCTAssertEqual(spoken(found.repeats, first), ["Put the phone by a window every time."])
        XCTAssertEqual(found.repeats.map(\.hint.reason), ["Said again after you went on"])
        // One recording, no join: the same words close together are the repeats rule's.
        XCTAssertTrue(Joins.find(in: first + again, Timeline()).isEmpty)
    }

    func testSmallMishearings() {
        let main = said("We always set the light. Put the phone by a window every time.")
        let added = said("Put the phone buy a windows every time and then go.", cut: part)
        XCTAssertEqual(Joins.find(in: main + added, insert(at: main.last!.end)).repeats.count, 1)
        // Words said once are not a repeat, wherever they are.
        let other = said("The best sound comes from a quiet room with soft walls.", cut: part)
        XCTAssertTrue(Joins.find(in: main + other, insert(at: main.last!.end)).isEmpty)
    }

    func testNotRepeats() {
        // Common words and short stretches are said again by chance.
        let pairs = [
            ("I think that you should go. So I think that you can see", "I think that we should stay. It is fine."),
            ("It was a good day and we did the things. You know what I mean", "You know what I mean about that. Then we left."),
            ("We went to the store. We went", "We went home. Then we left."),
            ("Open the door and the light comes in. Now look at the window", "The window is big. Look at that."),
        ]
        for (a, b) in pairs {
            let main = said(a), added = said(b, cut: part)
            XCTAssertTrue(Joins.find(in: main + added, insert(at: main.last!.end)).repeats.isEmpty, a + " | " + b)
        }
        // Normal speech all the way: nothing at all.
        let talk = said("Hello and welcome. Today we talk about light. A window is the best light. Then we talk about sound. A quiet room is the best sound.")
        XCTAssertTrue(Joins.find(in: talk, Timeline(), continued: [talk[7].end + 0.05]).isEmpty)
        XCTAssertTrue(Joins.find(in: talk, insert(at: 4, length: 0.1)).isEmpty, "a part with no words in it")
    }

    func testRestartRightAtTheJoin() {
        let main = said("Hello and welcome. Today we set up the camera setup")
        let added = said("camera setup and the light. Next", cut: part)
        XCTAssertEqual(Joins.find(in: main + added, insert(at: main.last!.end)).repeats.count, 1)
    }

    func testFarAway() {
        // More than a few seconds from the join is the repeats rule's job, not this one's.
        let far = said("Put the phone by a window every time. / / / / / / / / / Then we talk about sound a long while. / / / / Hello and welcome there.")
        let added = said("Put the phone by a window every time.", cut: part)
        XCTAssertTrue(Joins.find(in: far + added, insert(at: far.last!.end)).repeats.isEmpty)
    }

    @MainActor func testUnfinishedBeforeTheInsert() {
        let main = said("Hello and welcome. We start with the best light for your face and the")
        let added = said("Sound matters too and more. Next up.", cut: part)
        let found = Joins.find(in: main + added, insert(at: main.last!.end))
        XCTAssertEqual(spoken(found.slips, main), ["We start with the best light for your face and the"])
        XCTAssertEqual(found.slips.map(\.hint.reason), ["Sentence cut off before the insert"])
        XCTAssertTrue(found.slips.allSatisfy { $0.hint.join == true && !EditorModel.isRepeat($0) })
        XCTAssertTrue(found.repeats.isEmpty)
    }

    func testUnfinishedAfterTheInsert() {
        let part1 = said("Put it by the window.", cut: part)
        let main = said("and then I sit down. Next thing is sound. Hello again.", from: 30)
        let found = Joins.find(in: part1 + main, insert(at: 29))
        // The part is first in what plays, so the recording is on the right.
        XCTAssertEqual(spoken(found.slips, main), ["and then I sit down."])
        XCTAssertEqual(found.slips.map(\.hint.reason), ["Sentence starts mid-way after the insert"])
    }

    func testAJoinThatReadsAsOneSentence() {
        let main = said("Hello and welcome. We start with the best light for your face and the")
        // The added part carries on the same sentence: a fine join.
        let carries = said("window is the best. Then more.", cut: part)
        XCTAssertTrue(Joins.find(in: main + carries, insert(at: main.last!.end)).isEmpty)
        // A finished sentence, then a new one.
        let whole = said("Hello and welcome. We start with the best light.", from: 0)
        XCTAssertTrue(Joins.find(in: whole + said("Sound matters too. Next up.", cut: part), insert(at: whole.last!.end)).isEmpty)
        // Recorded over, with the recording going on in the middle of a sentence after the part.
        let tl = over(3, 4)
        let found = Joins.find(in: said("Hello and welcome.") + said("Then we talk. Done.", cut: part) + said("and so on and on. Okay now.", from: 4.5), tl)
        XCTAssertEqual(found.slips.map(\.hint.reason), ["Sentence starts mid-way after the recorded over part"])
    }

    func testIStartsASentence() {
        // "I'm" has a small first letter in the transcript only by chance: it is not a sentence going on.
        let part1 = said("Put it by the window.", cut: part)
        let main = said("I'm done here. Next thing is sound. Hello again.", from: 30)
        XCTAssertTrue(Joins.find(in: part1 + main, insert(at: 29)).slips.isEmpty)
    }

    func testNoTranscriptNoPunctuation() {
        XCTAssertTrue(Joins.find(in: [], insert()).isEmpty)
        XCTAssertTrue(Joins.find(in: said("hello"), insert()).isEmpty)
        // A transcript without punctuation or capitals can't show an unfinished sentence.
        let main = said("we start with the best light for your face and the"), added = said("sound matters too and more", cut: part)
        XCTAssertTrue(Joins.find(in: main + added, insert(at: main.last!.end)).slips.isEmpty)
        // But the same words said again are still the same words.
        let same = said("we always set the light then put the phone by a window every time"), again = said("put the phone by a window every time and then go", cut: part)
        XCTAssertEqual(Joins.find(in: same + again, insert(at: same.last!.end)).repeats.count, 1)
    }

    func testTwoAddedPartsAreNotCut() {
        let other = UUID()
        var tl = insert(at: 3)
        tl.cuts.append(.init(id: other, start: 3, end: 3, why: "Added", fill: .init(file: "other.mov", parts: [.init(start: 0, end: 20)])))
        let a = said("Put the phone by a window every time.", cut: part), b = said("Put the phone by a window every time.", cut: other)
        XCTAssertTrue(Joins.find(in: a + b, tl).isEmpty, "neither side is the recording")
    }

    func testFingerprintFollowsTheParts() {
        let main = said("Hello and welcome. Put the phone by a window every time.")
        let added = said("Put the phone by a window every time.", cut: part)
        let one = Joins.fingerprint(main, Timeline()), two = Joins.fingerprint(main + added, insert(at: main.last!.end))
        XCTAssertNotEqual(one, two)
        XCTAssertEqual(two, Joins.fingerprint(main + added, insert(at: main.last!.end)))
        XCTAssertNotEqual(two, Joins.fingerprint(main + added, insert(at: main.last!.end), continued: [2]))
        // A part that is turned off, or whose words are cut, is another look.
        var off = insert(at: main.last!.end)
        off.cuts[0].on = false
        XCTAssertNotEqual(two, Joins.fingerprint(main + added, off))
    }

    func testSaved() throws {
        var finds = Edit.Finds(joins: "abc")
        finds.cuts = [.init(start: 1, end: 2, why: "Repeat", on: false, hint: .init(reason: "Said again after the insert", join: true))]
        let back = try JSONDecoder().decode(Edit.Finds.self, from: JSONEncoder().encode(finds))
        XCTAssertEqual(back, finds)
        // Saved before 1.36: no keys, so nothing changes.
        let old = try JSONDecoder().decode(Edit.Finds.self, from: Data(#"{"local":"a"}"#.utf8))
        XCTAssertNil(old.joins)
        let hint = try JSONDecoder().decode(Timeline.Hint.self, from: Data(#"{"reason":"x"}"#.utf8))
        XCTAssertNil(hint.join)
    }

    // MARK: In the editor

    private struct Random: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 {
            s &+= 0x9E37_79B9_7F4A_7C15
            var z = s
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
    }

    /// A small made-up video with made-up sound, written to a file. Nothing is played.
    private func movie(_ url: URL, seconds: Double) async throws {
        var r = Random(s: 3), sound = [Float]()
        while sound.count < Int(seconds * 48000) {
            let n = Int.random(in: 2500...14000, using: &r), loud = Float.random(in: 0.05...0.5, using: &r)
            for i in 0..<n { sound.append(Float.random(in: -1...1, using: &r) * loud * sin(.pi * Float(i) / Float(n))) }
            sound += [Float](repeating: 0, count: Int.random(in: 500...9000, using: &r))
        }
        let w = try AVAssetWriter(outputURL: url, fileType: .mov)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: 320, AVVideoHeightKey: 180])
        let adapt = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: 320, kCVPixelBufferHeightKey as String: 180])
        v.expectsMediaDataInRealTime = true
        w.add(v)
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000])
        a.expectsMediaDataInRealTime = true
        w.add(a)
        XCTAssertTrue(w.startWriting())
        w.startSession(atSourceTime: .zero)
        var format: CMAudioFormatDescription?
        var basic = AudioStreamBasicDescription(mSampleRate: 48000, mFormatID: kAudioFormatLinearPCM, mFormatFlags: kAudioFormatFlagIsFloat | kAudioFormatFlagIsPacked,
                                                mBytesPerPacket: 4, mFramesPerPacket: 1, mBytesPerFrame: 4, mChannelsPerFrame: 1, mBitsPerChannel: 32, mReserved: 0)
        CMAudioFormatDescriptionCreate(allocator: nil, asbd: &basic, layoutSize: 0, layout: nil, magicCookieSize: 0, magicCookie: nil, extensions: nil, formatDescriptionOut: &format)
        for i in 0..<Int(seconds * 30) {
            while !v.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            var out: CVPixelBuffer?
            CVPixelBufferPoolCreatePixelBuffer(nil, adapt.pixelBufferPool!, &out)
            CVPixelBufferLockBaseAddress(out!, [])
            let base = CVPixelBufferGetBaseAddress(out!)!.assumingMemoryBound(to: UInt8.self), row = CVPixelBufferGetBytesPerRow(out!)
            for y in 0..<180 { for x in 0..<320 { let p = y * row + x * 4; base[p] = 0; base[p + 1] = 30; base[p + 2] = 60; base[p + 3] = 255 } }
            CVPixelBufferUnlockBaseAddress(out!, [])
            XCTAssertTrue(adapt.append(out!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
            let from = i * 1600, chunk = Array(sound[min(from, sound.count)..<min(from + 1600, sound.count)])
            guard !chunk.isEmpty else { continue }
            var block: CMBlockBuffer?, sample: CMSampleBuffer?
            CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: chunk.count * 4, blockAllocator: nil, customBlockSource: nil,
                                               offsetToData: 0, dataLength: chunk.count * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
            _ = chunk.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: $0.count) }
            CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: chunk.count,
                                                                 presentationTimeStamp: CMTime(value: CMTimeValue(from), timescale: 48000), packetDescriptions: nil, sampleBufferOut: &sample)
            while !a.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
            XCTAssertTrue(a.append(sample!))
        }
        v.markAsFinished()
        a.markAsFinished()
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed, "\(String(describing: w.error))")
    }

    /// A join find shows up when a part is added, survives the AI's pass, stays declined, and comes back only when asked.
    @MainActor func testInTheEditor() async throws {
        _ = NSApplication.shared
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let source = dir.appendingPathComponent("joins.mov")
        try await movie(source, seconds: 12)
        let take = try await Importer.bring(source, into: Package.url("J1", in: dir).appendingPathComponent("media")), wav = try XCTUnwrap(EditMedia.wav(of: take))
        let words = RepeatsTests.words("Put the phone by a window every time. / Then we talk about the sound in the room.")
        Transcript.save(words, for: wav)
        defer { try? FileManager.default.removeItem(at: Transcript.cache(for: wav)) }
        let edit = EditorModel(await TakeLibrary.item(take))
        defer { edit.close() }
        edit.mayFind = { true }
        for _ in 0..<100 where !(edit.said.count > 0) { try await Task.sleep(for: .milliseconds(100)) }
        XCTAssertEqual(edit.found(.repeats).count, 0)
        // A copy of the first sentence is added right after it, as a part of this same take.
        let end = words[6].end
        edit.change("Insert") { $0.cuts.append(.init(start: end + 0.2, end: end + 0.2, why: "Added", fill: .init(file: Timeline.Fill.here, parts: [.init(start: 0, end: end + 0.1)]))) }
        func settle() async throws { for _ in 0..<40 { try await Task.sleep(for: .milliseconds(50)) } }
        try await settle()
        let found = try XCTUnwrap(edit.found(.repeats).first)
        XCTAssertEqual(edit.found(.repeats).count, 1)
        XCTAssertEqual(found.hint?.reason, "Said again after the insert")
        XCTAssertEqual(found.start, words[0].start, accuracy: 0.01)
        XCTAssertFalse(edit.timeline.cuts.contains { $0.hint != nil }, "nothing is cut")
        XCTAssertEqual(edit.undoName, "Insert", "finding is not a step")
        XCTAssertNotNil(edit.finds?.joins)
        XCTAssertEqual(try Edit.load(for: take).finds?.cuts?.filter { $0.hint?.join == true }.count, 1, "kept with the take")
        // An AI pass for repeats puts its own finds in, and leaves this one.
        let other = Timeline.Suggestion(range: .init(start: words[8].start, end: words[10].end), hint: .init(reason: "Said again at 0:00"))
        edit.put(repeats: [other], slips: nil, fillers: nil, finds: nil)
        XCTAssertEqual(edit.found(.repeats).count, 2)
        XCTAssertEqual(edit.found(.repeats).filter { $0.hint?.join == true }.count, 1)
        // The same stretch found by both is listed once.
        let same = Timeline.Suggestion(range: .init(start: found.start, end: found.end), hint: .init(reason: "Said again at 0:05"))
        edit.put(repeats: [same], slips: nil, fillers: nil, finds: nil)
        XCTAssertEqual(edit.found(.repeats).count, 1)
        XCTAssertNil(edit.found(.repeats).first?.hint?.join)
        edit.put(repeats: [], slips: nil, fillers: nil, finds: nil)
        XCTAssertEqual(edit.found(.repeats).first?.hint?.join, true, "and it is back when the other find is gone")
        // Said no to: it stays gone through another look, and Show declined brings it back.
        edit.dontCut(edit.found(.repeats).map(\.id))
        XCTAssertEqual(edit.left(.repeats), 0)
        edit.findJoins(force: true)
        try await settle()
        XCTAssertEqual(edit.left(.repeats), 0)
        edit.showDeclined(.repeats)
        XCTAssertEqual(edit.left(.repeats), 1)
        // Clean up cuts it, and one undo gives it back.
        XCTAssertEqual(edit.cut(.init(), "Clean Up")[.repeats], 1)
        XCTAssertEqual(edit.left(.repeats), 0)
        XCTAssertTrue(edit.timeline.isCut(edit.said.first { $0.cut == nil }!))
        XCTAssertEqual(edit.undo(), "Clean Up")
        try await settle()
        XCTAssertEqual(edit.left(.repeats), 1)
        // The part is taken away again: no join, no find.
        while edit.undo() != nil {}
        try await settle()
        XCTAssertEqual(edit.left(.repeats), 0)
    }
}
