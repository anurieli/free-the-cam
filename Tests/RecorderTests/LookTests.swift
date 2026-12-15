import AppKit
import SwiftUI
import XCTest
@testable import Recorder

final class LookTests: XCTestCase {
    private func pixels(_ image: CGImage) throws -> [SIMD3<Double>] {
        let w = image.width, h = image.height
        var data = [UInt8](repeating: 0, count: w * h * 4)
        let c = try XCTUnwrap(CGContext(data: &data, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        c.draw(image, in: CGRect(x: 0, y: 0, width: w, height: h))
        return stride(from: 0, to: data.count, by: 4 * 37).map { SIMD3(Double(data[$0]), Double(data[$0 + 1]), Double(data[$0 + 2])) / 255 }
    }

    private func flat(_ gray: CGFloat) throws -> CGImage {
        let c = try XCTUnwrap(CGContext(data: nil, width: 320, height: 200, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                        bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
        c.setFillColor(CGColor(srgbRed: gray, green: gray, blue: gray, alpha: 1))
        c.fill(CGRect(x: 0, y: 0, width: 320, height: 200))
        return try XCTUnwrap(c.makeImage())
    }

    /// White words, and the quieter ones, against one color.
    private func contrast(_ back: SIMD3<Double>, words alpha: Double) -> Double {
        let word = back * (1 - alpha) + SIMD3(repeating: alpha)
        return (WallpaperMaker.luminance(word.x, word.y, word.z) + 0.05) / (WallpaperMaker.luminance(back.x, back.y, back.z) + 0.05)
    }

    /// Words can be read on every panel, whatever is behind the window. A white photo is the hardest.
    func testWordsCanBeReadOnEveryWallpaper() throws {
        var sets = try Wallpaper.allCases.filter { $0 != .own }.map { ($0.label, try XCTUnwrap(WallpaperMaker.make($0))) }
        sets.append(("white", try XCTUnwrap(WallpaperMaker.make(from: flat(1)))))
        sets.append(("black", try XCTUnwrap(WallpaperMaker.make(from: flat(0)))))
        for (name, set) in sets {
            let glass = try pixels(set.glass)
            XCTAssertGreaterThanOrEqual(glass.map { contrast($0, words: 1) }.min()!, 4.8, name)
            XCTAssertGreaterThanOrEqual(glass.map { contrast($0, words: 0.88) }.min()!, 4, name)
            XCTAssertGreaterThanOrEqual(try pixels(set.strong).map { contrast($0, words: 1) }.min()!, 9, name)
            XCTAssertGreaterThanOrEqual(try pixels(set.quiet).map { contrast($0, words: 1) }.min()!, 4, name)
        }
    }

    @MainActor
    func testPickIsRememberedAndTheirPictureIsCopied() throws {
        let name = UUID().uuidString, defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        defer { defaults.removePersistentDomain(forName: name); try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let look = Look(defaults: defaults, folder: dir.appendingPathComponent("kept"))
        XCTAssertEqual(look.wallpaper, .dusk)
        XCTAssertNotNil(look.pictures)
        look.pick(.night)
        XCTAssertEqual(Look(defaults: defaults, folder: dir.appendingPathComponent("kept")).wallpaper, .night)

        let bad = dir.appendingPathComponent("no.png")
        try Data("not a picture".utf8).write(to: bad)
        XCTAssertFalse(look.use(bad))
        XCTAssertNotNil(look.problem)
        XCTAssertEqual(look.wallpaper, .night, "Stays as it was")

        let mine = dir.appendingPathComponent("mine.png")
        let data = try XCTUnwrap(NSBitmapImageRep(cgImage: flat(1)).representation(using: .png, properties: [:]))
        try data.write(to: mine)
        XCTAssertTrue(look.use(mine))
        XCTAssertEqual(look.wallpaper, .own)
        XCTAssertEqual(try Data(contentsOf: mine), data, "Theirs is never changed")
        try FileManager.default.removeItem(at: mine)
        XCTAssertEqual(Look(defaults: defaults, folder: dir.appendingPathComponent("kept")).wallpaper, .own)
        // Their copy is gone: back to the usual one, not an empty window.
        try FileManager.default.removeItem(at: look.ownPicture)
        XCTAssertEqual(Look(defaults: defaults, folder: dir.appendingPathComponent("kept")).wallpaper, .dusk)
    }

    /// Pictures of the kit when RECORDER_SHOTS names a folder.
    @MainActor
    func testShots() async throws {
        guard let out = ProcessInfo.processInfo.environment["RECORDER_SHOTS"] else { throw XCTSkip("no RECORDER_SHOTS") }
        _ = NSApplication.shared
        for wallpaper in Wallpaper.allCases where wallpaper != .own {
            Look.shared.pick(wallpaper)
            try await Task.sleep(for: .seconds(0.5))
            let size = CGSize(width: 1440, height: 900)
            let view = ZStack(alignment: .topLeading) {
                WallpaperView()
                VStack(alignment: .leading, spacing: 16) {
                    RoomTitle("Cutting room")
                    KitLabel("12 takes")
                    HStack { Button("All takes") {}.buttonStyle(.pill(on: true)); Button("Not cut yet") {}.buttonStyle(.pill); CornerPill("2:31"); Button {} label: { Image(systemName: "chevron.left") }.buttonStyle(.round) }
                    Text("Quieter words on glass").foregroundStyle(.quiet)
                }
                .padding(24).frame(width: 900, height: 400, alignment: .topLeading).glass().offset(x: 250, y: 100)
                Text("Sidebar").padding(20).frame(width: 226, height: 876, alignment: .topLeading).glass(Kit.Corner.sidebar).offset(x: 12, y: 12)
                Text("A card over the window").padding(20).frame(width: 300, height: 200).floatingGlass().offset(x: 1000, y: 550)
            }
            .foregroundStyle(.white).environment(\.windowSize, size).frame(width: size.width, height: size.height).coordinateSpace(name: WindowSpace.name).environment(\.colorScheme, .dark)
            let host = NSHostingView(rootView: view)
            host.frame = NSRect(origin: .zero, size: size)
            host.layoutSubtreeIfNeeded()
            try await Task.sleep(for: .seconds(0.3))
            let rep = try XCTUnwrap(host.bitmapImageRepForCachingDisplay(in: host.bounds))
            host.cacheDisplay(in: host.bounds, to: rep)
            try rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: out).appendingPathComponent("kit-\(wallpaper.rawValue).png"))
        }
        Look.shared.pick(.dusk)
    }
}
