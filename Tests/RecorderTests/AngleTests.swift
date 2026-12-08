import AVFoundation
import SwiftUI
import XCTest
@testable import Capture
@testable import Document
@testable import Interop
@testable import Recorder
@testable import Render

/// Two cameras: camera 2 is green 200, camera 1 is green 0. Made-up files, nothing is played.
final class AngleTests: XCTestCase {
    private var dir = URL(fileURLWithPath: "/")

    override func setUpWithError() throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    override func tearDown() { try? FileManager.default.removeItem(at: dir) }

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

    /// Bursts of noise, about as long as syllables. 48 kHz.
    private func talk(_ seconds: Double, seed: UInt64) -> [Float] {
        var r = Random(s: seed), out: [Float] = []
        while out.count < Int(seconds * 48000) {
            let n = Int.random(in: 2500...14000, using: &r), loud = Float.random(in: 0.05...0.5, using: &r), rest = Int.random(in: 500...9000, using: &r)
            for i in 0..<n { out.append(Float.random(in: -1...1, using: &r) * loud * sin(.pi * Float(i) / Float(n))) }
            out += [Float](repeating: 0, count: rest)
        }
        return Array(out.prefix(Int(seconds * 48000)))
    }

    /// As another mic hears it: quieter, duller, with hiss.
    private func heard(_ v: [Float], seed: UInt64) -> [Float] {
        var r = Random(s: seed), last: Float = 0
        return v.map { last += ($0 - last) * 0.4; return last * 0.3 + Float.random(in: -0.004...0.004, using: &r) }
    }


    private func movie(_ name: String, _ width: Int, _ height: Int, green: UInt8, sound: [Float]?, seconds: Double, type: AVFileType = .mov) async throws -> URL {
        let url = dir.appendingPathComponent(name)
        let w = try AVAssetWriter(outputURL: url, fileType: type)
        let v = AVAssetWriterInput(mediaType: .video, outputSettings: [AVVideoCodecKey: AVVideoCodecType.h264, AVVideoWidthKey: width, AVVideoHeightKey: height])
        let adapt = AVAssetWriterInputPixelBufferAdaptor(assetWriterInput: v, sourcePixelBufferAttributes: [
            kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA, kCVPixelBufferWidthKey as String: width, kCVPixelBufferHeightKey as String: height])
        v.expectsMediaDataInRealTime = true  // or it waits for the other track
        w.add(v)
        let a = AVAssetWriterInput(mediaType: .audio, outputSettings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 48000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 128000])
        a.expectsMediaDataInRealTime = true
        if sound != nil { w.add(a) }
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
            let red = UInt8(min(255, 20 + i / 30 * 20))
            for y in 0..<height { for x in 0..<width { let p = y * row + x * 4; base[p] = 0; base[p + 1] = green; base[p + 2] = red; base[p + 3] = 255 } }
            CVPixelBufferUnlockBaseAddress(out!, [])
            XCTAssertTrue(adapt.append(out!, withPresentationTime: CMTime(value: CMTimeValue(i), timescale: 30)))
            if let sound {
                let from = i * 1600, part = Array(sound[min(from, sound.count)..<min(from + 1600, sound.count)])
                guard !part.isEmpty else { continue }
                var block: CMBlockBuffer?, sample: CMSampleBuffer?
                CMBlockBufferCreateWithMemoryBlock(allocator: nil, memoryBlock: nil, blockLength: part.count * 4, blockAllocator: nil, customBlockSource: nil,
                                                   offsetToData: 0, dataLength: part.count * 4, flags: kCMBlockBufferAssureMemoryNowFlag, blockBufferOut: &block)
                _ = part.withUnsafeBytes { CMBlockBufferReplaceDataBytes(with: $0.baseAddress!, blockBuffer: block!, offsetIntoDestination: 0, dataLength: $0.count) }
                CMAudioSampleBufferCreateReadyWithPacketDescriptions(allocator: nil, dataBuffer: block!, formatDescription: format!, sampleCount: part.count,
                                                                     presentationTimeStamp: CMTime(value: CMTimeValue(from), timescale: 48000), packetDescriptions: nil, sampleBufferOut: &sample)
                while !a.isReadyForMoreMediaData { try await Task.sleep(for: .milliseconds(1)) }
                XCTAssertTrue(a.append(sample!))
            }
        }
        v.markAsFinished()
        if sound != nil { a.markAsFinished() }
        await w.finishWriting()
        XCTAssertEqual(w.status, .completed, "\(String(describing: w.error))")
        return url
    }

    private func color(_ built: EditMedia.Built, at t: Double) async throws -> (red: Int, green: Int, size: CGSize) {
        let maker = AVAssetImageGenerator(asset: built.asset)
        maker.videoComposition = built.video
        maker.appliesPreferredTrackTransform = true
        maker.requestedTimeToleranceBefore = .zero
        maker.requestedTimeToleranceAfter = .zero
        let image = try await maker.image(at: EditMedia.time(t)).image
        var p = [UInt8](repeating: 0, count: 4)
        let c = CGContext(data: &p, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.draw(image, in: CGRect(x: 0, y: 0, width: 1, height: 1))
        return (Int(p[0]), Int(p[1]), CGSize(width: image.width, height: image.height))
    }

    /// A take with a second camera in the project, and its folder.
    private func made(_ name: String) async throws -> (movie: URL, part: URL, all: [Float]) {
        let all = talk(10, seed: 21), folder = Package.url(name, in: dir).appendingPathComponent("media")
        let host = try await movie("host.mov", 320, 180, green: 0, sound: all, seconds: 10)
        let other = try await movie("cam2.mov", 320, 180, green: 200, sound: heard(all, seed: 5), seconds: 10)
        let movie = try await Importer.bring(host, into: folder)
        let part = try await Importer.bring(other, into: folder, partOf: movie.deletingPathExtension().lastPathComponent)
        return (movie, part, all)
    }

    func testRanges() {
        var t = Timeline()
        t.angles = ["a.mov": [.init(file: "b.mov", offset: 1, sound: true)]]
        XCTAssertTrue(t.hasSecondCamera)
        t.setCamera(2, "a.mov", in: .init(start: 2, end: 4), length: 10)
        t.setCamera(2, "a.mov", in: .init(start: 3, end: 6), length: 10)
        XCTAssertEqual(t.angleRanges?["a.mov"], [.init(start: 2, end: 6)])
        XCTAssertEqual(t.camera("a.mov", at: 3), 2)
        XCTAssertEqual(t.camera("a.mov", at: 7), 1)
        t.setCamera(1, "a.mov", in: .init(start: 3, end: 4), length: 10)
        XCTAssertEqual(t.angleRanges?["a.mov"], [.init(start: 2, end: 3), .init(start: 4, end: 6)])
        // From the playhead to the next switch.
        XCTAssertEqual(t.switchRun(2, "a.mov", from: 3.2, length: 10), .init(start: 3.2, end: 4))
        XCTAssertEqual(t.switchRun(1, "a.mov", from: 5, length: 10), .init(start: 5, end: 6))
        XCTAssertNil(t.switchRun(2, "a.mov", from: 5, length: 10))
        XCTAssertEqual(t.switchRun(2, "a.mov", from: 7, length: 10), .init(start: 7, end: 10))
        // Camera 2 plays without its sound, after camera 1's own.
        t.pictures = ["a.mov": [.init(file: "c.mov", offset: 0, sound: true)]]
        let all = t.playing("a.mov")
        XCTAssertEqual(all.map(\.file), ["c.mov", "b.mov", "b.mov"])
        XCTAssertEqual(all.map(\.sound), [true, false, false])
        XCTAssertEqual(all.last?.start, 4)
        XCTAssertEqual(Set(t.files), ["c.mov", "b.mov"])
        // Nothing to switch to without a file, and old files load.
        var none = Timeline()
        none.setCamera(2, "a.mov", in: .init(start: 0, end: 5), length: 10)
        XCTAssertNil(none.angleRanges)
        XCTAssertEqual(try JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(t)), t)
        let old = try? JSONDecoder().decode(Timeline.self, from: JSONEncoder().encode(Timeline()))
        XCTAssertNil(old?.angles)
        t.removeSecondCamera()
        XCTAssertFalse(t.hasSecondCamera)
        XCTAssertNil(t.angleRanges)
    }

    func testExportFollowsTheAngle() async throws {
        let (movie, part, _) = try await made("P")
        var edit = try Edit.load(for: movie), t = Timeline()
        let host = movie.lastPathComponent
        _ = t.addCut(8, 9, why: "Cut", in: 10)
        t.angles = [host: [.init(file: part.lastPathComponent, offset: 0, length: 10)]]
        edit.timeline = t
        t.setCamera(2, host, in: .init(start: 3, end: 6), length: 10)
        edit.step("Camera 2")
        edit.timeline = t
        try edit.save(for: movie)
        let (takes, _) = await TakeLibrary.scan(dir)
        let take = try XCTUnwrap(takes.first { $0.movie.lastPathComponent == movie.lastPathComponent })
        XCTAssertEqual(take.parts, [part.lastPathComponent])
        XCTAssertEqual(take.needs, [part.lastPathComponent])
        let (media, saved) = try await EditorModel.opened(take)
        XCTAssertEqual(saved, t)
        let built = try media.build(t, pieces: media.pieces(t), picture: true, voice: true)
        for (at, two) in [(1.5, false), (3.5, true), (5.5, true), (7.0, false), (9.5, false)] {
            let c = try await color(built, at: at)
            XCTAssertEqual(c.green > 100, two, "\(at): \(c)")
        }
        // The same moment of camera 2's file: the red says when it is.
        let c = try await color(built, at: 4.5)
        let camera = try await EditMedia.open(movie: part, wav: nil)
        let alone = try camera.build(Timeline(), pieces: camera.pieces(Timeline()), picture: true, voice: false)
        let there = try await color(alone, at: 4.5).red
        XCTAssertEqual(c.red, there, accuracy: 4)
        // The voice is the take's own mic.
        let raw = media.raw(t, name: "x", title: "x", words: nil)
        XCTAssertEqual(raw.parts.map(\.video), [host, part.lastPathComponent, host, host].map { $0 })
        XCTAssertTrue(raw.parts.allSatisfy { $0.audio == movie.deletingPathExtension().lastPathComponent + ".WAV" && $0.audioShift == nil })
        XCTAssertEqual(raw.videos.count, 2)
        XCTAssertNoThrow(try XMLDocument(xmlString: raw.fcpxml()))
        // Not used by anyone else: still counted as used.
        XCTAssertTrue(TakeLibrary.unused(in: [movie.deletingPathExtension().lastPathComponent], of: takes).isEmpty)
        // A missing camera 2 leaves camera 1 playing.
        var lost = media
        lost.fills = [:]
        let plain = try lost.build(t, pieces: lost.pieces(t), picture: true, voice: false)
        let m = try await color(plain, at: 4.5)
        XCTAssertLessThan(m.green, 100)
    }

    @MainActor func testSwitchingInTheEditor() async throws {
        _ = NSApplication.shared
        let (movie, _, all) = try await made("Q")
        let other = try await self.movie("late.mov", 320, 180, green: 200, sound: heard(Array(all[96_000...]), seed: 6), seconds: 8)
        let edit = EditorModel(await TakeLibrary.item(movie))
        XCTAssertTrue(edit.player.isMuted)
        for _ in 0..<100 where edit.media == nil { try await Task.sleep(for: .milliseconds(100)) }
        let host = movie.lastPathComponent
        let line = LineUpModel(edit, second: true)
        func settle() async throws { for _ in 0..<200 where line.step == .listening || line.step == .copying { try await Task.sleep(for: .milliseconds(100)) } }
        line.use(other)
        try await settle()
        XCTAssertEqual(line.step, .found)
        var done = false
        line.confirm { done = true }
        try await settle()
        XCTAssertTrue(done, "\(line.step)")
        // It is kept, and nothing plays differently.
        XCTAssertTrue(edit.hasSecondCamera)
        XCTAssertNil(edit.timeline.pictures)
        XCTAssertNil(edit.timeline.angleRanges)
        let two = try XCTUnwrap(edit.timeline.angles?[host]?.first)
        XCTAssertEqual(two.offset, -2, accuracy: 0.01)
        XCTAssertFalse(two.sound)
        XCTAssertEqual(edit.undoName, "Add Second Camera")
        // From the playhead.
        edit.head.time = 4
        edit.switchCamera(2)
        XCTAssertEqual(edit.timeline.angleRanges?[host], [.init(start: 4, end: 10)])
        XCTAssertEqual(edit.undoName, "Camera 2")
        edit.head.time = 7
        edit.switchCamera(1)
        XCTAssertEqual(edit.timeline.angleRanges?[host], [.init(start: 4, end: 7)])
        XCTAssertEqual(edit.secondCameraSpans, [.init(start: 4, end: 7)])
        if let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] {
            let host = NSHostingView(rootView: EditTimeline(edit: edit).environment(\.colorScheme, .dark))
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 260)
            let window = NSWindow(contentRect: host.frame, styleMask: [.borderless], backing: .buffered, defer: false)
            window.appearance = NSAppearance(named: .darkAqua)
            window.contentView = host
            try await Task.sleep(for: .seconds(1))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("angle-lane.png"))
        }
        // A selected part.
        edit.selection = .clip(.init(start: 0, end: 10))
        edit.switchCamera(2)
        XCTAssertEqual(edit.timeline.angleRanges?[host], [.init(start: 0, end: 10)])
        // One step each.
        XCTAssertEqual(edit.undo(), "Camera 2")
        XCTAssertEqual(edit.timeline.angleRanges?[host], [.init(start: 4, end: 7)])
        XCTAssertEqual(edit.undo(), "Camera 1")
        XCTAssertEqual(edit.timeline.angleRanges?[host], [.init(start: 4, end: 10)])
        XCTAssertEqual(edit.redo(), "Camera 1")
        // Saved.
        XCTAssertEqual(try Edit.load(for: movie).timeline, edit.timeline)
        XCTAssertTrue(try Edit.load(for: movie).files.contains(two.file))
        // Removed, and back.
        edit.removeSecondCamera()
        XCTAssertFalse(edit.hasSecondCamera)
        edit.switchCamera(2)  // nothing to switch to
        XCTAssertEqual(edit.undoName, "Remove Second Camera")
        XCTAssertEqual(edit.undo(), "Remove Second Camera")
        XCTAssertEqual(edit.timeline.angleRanges?[host], [.init(start: 4, end: 7)])
        edit.close()
    }
}
