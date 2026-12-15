import AppKit
import CoreImage
import SwiftUI
import UniformTypeIdentifiers

/// What is behind the whole window.
enum Wallpaper: String, CaseIterable, Identifiable {
    case dusk, dune, night, own

    var id: String { rawValue }
    var label: String {
        switch self {
        case .dusk: return "Dusk"
        case .dune: return "Dune"
        case .night: return "Night"
        case .own: return "Your picture"
        }
    }

    /// Drawn for a window this big, then stretched to fill whatever size it is.
    static let size = CGSize(width: 1440, height: 900)

    struct Stop { let at: Double, color: UInt32 }
    /// A soft cloud: an ellipse, blurred.
    struct Cloud { let x: Double, y: Double, width: Double, height: Double, color: UInt32 }

    var stops: [Stop] {
        switch self {
        case .dusk, .own: return [.init(at: 0, color: 0x0b5f95), .init(at: 0.38, color: 0x1783bd), .init(at: 0.7, color: 0x4aa3cf), .init(at: 1, color: 0x8db6c9)]
        case .dune: return [.init(at: 0, color: 0x2f8f95), .init(at: 0.34, color: 0x79b7ad), .init(at: 0.58, color: 0xe9c9a0), .init(at: 1, color: 0xc98a52)]
        case .night: return [.init(at: 0, color: 0x0d1430), .init(at: 0.45, color: 0x1b2350), .init(at: 1, color: 0x3a2a5c)]
        }
    }

    var clouds: [Cloud] {
        switch self {
        case .dusk, .own: return [
            .init(x: 880, y: 250, width: 620, height: 420, color: 0xf0a070), .init(x: 710, y: 400, width: 520, height: 330, color: 0xe07f58),
            .init(x: 980, y: 190, width: 420, height: 260, color: 0xffd3a8), .init(x: 240, y: 740, width: 900, height: 300, color: 0xc96d5c),
            .init(x: 560, y: 560, width: 500, height: 260, color: 0x7a5f8f)]
        case .dune: return [
            .init(x: -120, y: 640, width: 1100, height: 420, color: 0xb5642f), .init(x: 780, y: 540, width: 800, height: 340, color: 0xe3a060),
            .init(x: 420, y: 330, width: 500, height: 240, color: 0xf6dfb8), .init(x: 920, y: -120, width: 360, height: 360, color: 0xbfe3d6),
            .init(x: 60, y: 380, width: 600, height: 260, color: 0x8f5a3a)]
        case .night: return [
            .init(x: 840, y: 620, width: 700, height: 400, color: 0xb0456a), .init(x: 200, y: 700, width: 560, height: 360, color: 0x3f6fd0),
            .init(x: 760, y: 120, width: 420, height: 300, color: 0x2b3f8f), .init(x: 1020, y: 520, width: 300, height: 220, color: 0xf08a5a),
            .init(x: -80, y: -60, width: 500, height: 300, color: 0x141a3c)]
        }
    }

    /// The solid color panels have with Reduce Transparency on.
    var solid: Color {
        switch self {
        case .dusk, .own: return Color(hex: 0x1d3d52)
        case .dune: return Color(hex: 0x3d4a45)
        case .night: return Color(hex: 0x23264a)
        }
    }
}

extension Color {
    init(hex: UInt32, opacity: Double = 1) {
        self.init(.sRGB, red: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, opacity: opacity)
    }
}

/// Makes the pictures. Each is made once, when the wallpaper is picked, and after that only drawn: glass that blurs live
/// would work on every frame while the camera records.
enum WallpaperMaker {
    struct Set {
        /// As it is.
        let plain: CGImage
        /// Sharp, but never so bright that words on it can't be read. For rooms with words straight on the wallpaper.
        let quiet: CGImage
        /// Blurred, for panels. White words on it can always be read, whatever the picture is.
        let glass: CGImage
        /// The same for Increase Contrast.
        let strong: CGImage
    }

    /// How bright each may be at most, as relative luminance. White on 0.165 is 4.9 to 1, and on 0.06 it's 9.5 to 1.
    static let quietMost = 0.2, glassMost = 0.165, strongMost = 0.06

    /// Colors are mixed the way the screen shows them, not as light.
    private static let context = CIContext(options: [.workingColorSpace: NSNull(), .outputColorSpace: NSNull(), .cacheIntermediates: false])
    private static let space = CGColorSpace(name: CGColorSpace.sRGB)!

    static func make(_ wallpaper: Wallpaper, own: URL? = nil) -> Set? {
        plain(wallpaper, own: own).flatMap { make(from: $0) }
    }

    /// Only the picture itself, as for a small one to pick from.
    static func plain(_ wallpaper: Wallpaper, own: URL? = nil, most: Int = 2880) -> CGImage? {
        wallpaper == .own ? own.flatMap { photo($0, most: most) } ?? drawn(.dusk) : drawn(wallpaper)
    }

    static func make(from plain: CGImage) -> Set? {
        let image = CIImage(cgImage: plain, options: [.colorSpace: NSNull()]), all = image.extent
        // Small is enough: it is blurred, and is stretched over the window.
        let k = 480 / max(all.width, 1)
        let small = image.transformed(by: .init(scaleX: k, y: k)), part = CGRect(x: 0, y: 0, width: 480, height: max(1, (all.height * k).rounded(.down)))
        let soft = small.clampedToExtent().applyingGaussianBlur(sigma: 30 / 3).cropped(to: part)
        guard let quiet = render(image.applyingFilter("CIColorCube", parameters: cube(most: quietMost, knee: 0.6, saturation: 1.05, white: 0)), all),
              let glass = render(soft.applyingFilter("CIColorCube", parameters: cube(most: glassMost, knee: 0.45, saturation: 1.5, white: 0.1)), part),
              let strong = render(soft.applyingFilter("CIColorCube", parameters: cube(most: strongMost, knee: 0.4, saturation: 1.3, white: 0.04)), part) else { return nil }
        return Set(plain: plain, quiet: quiet, glass: glass, strong: strong)
    }

    private static func render(_ image: CIImage, _ part: CGRect) -> CGImage? { context.createCGImage(image, from: part, format: .RGBA8, colorSpace: space) }

    static func linear(_ c: Double) -> Double { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }
    static func coded(_ l: Double) -> Double { l <= 0.0031308 ? l * 12.92 : 1.055 * pow(l, 1 / 2.4) - 0.055 }
    static func luminance(_ r: Double, _ g: Double, _ b: Double) -> Double { 0.2126 * linear(r) + 0.7152 * linear(g) + 0.0722 * linear(b) }

    /// One color of the glass: more saturated, a little white, then held under `most`. Dark colors stay as they are.
    static func held(_ rgb: SIMD3<Double>, most: Double, knee: Double, saturation: Double, white: Double) -> SIMD3<Double> {
        let gray = 0.2126 * rgb.x + 0.7152 * rgb.y + 0.0722 * rgb.z
        var c = (SIMD3(repeating: gray) + (rgb - SIMD3(repeating: gray)) * saturation).clamped(lowerBound: .zero, upperBound: .one)
        c = c * (1 - white) + SIMD3(repeating: white)
        let l = luminance(c.x, c.y, c.z), start = most * knee
        guard l > start else { return c }
        let to = start + (most - start) * (1 - exp(-(l - start) / (most - start)))
        let k = to / l
        return SIMD3(coded(linear(c.x) * k), coded(linear(c.y) * k), coded(linear(c.z) * k))
    }

    private static func cube(most: Double, knee: Double, saturation: Double, white: Double) -> [String: Any] {
        let n = 33
        var data = [Float]()
        data.reserveCapacity(n * n * n * 4)
        for b in 0..<n { for g in 0..<n { for r in 0..<n {
            let c = held(SIMD3(Double(r), Double(g), Double(b)) / Double(n - 1), most: most, knee: knee, saturation: saturation, white: white)
            data += [Float(c.x), Float(c.y), Float(c.z), 1]
        } } }
        return ["inputCubeDimension": n, "inputCubeData": data.withUnsafeBufferPointer { Data(buffer: $0) }]
    }

    /// Half size: it is all soft, so it can be stretched.
    private static func drawn(_ wallpaper: Wallpaper) -> CGImage? {
        let k = 0.5, whole = CGRect(x: 0, y: 0, width: Wallpaper.size.width * k, height: Wallpaper.size.height * k)
        func layer(_ draw: (CGContext) -> Void) -> CGImage? {
            guard let c = CGContext(data: nil, width: Int(whole.width), height: Int(whole.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.translateBy(x: 0, y: whole.height)
            c.scaleBy(x: k, y: -k)
            draw(c)
            return c.makeImage()
        }
        func color(_ hex: UInt32) -> CGColor {
            CGColor(colorSpace: space, components: [CGFloat(hex >> 16 & 255) / 255, CGFloat(hex >> 8 & 255) / 255, CGFloat(hex & 255) / 255, 1])!
        }
        guard let sky = layer({ c in
            let stops = wallpaper.stops
            guard let g = CGGradient(colorsSpace: space, colors: stops.map { color($0.color) } as CFArray, locations: stops.map { CGFloat($0.at) }) else { return }
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 0, y: Wallpaper.size.height), options: [])
        }) else { return nil }
        var image = CIImage(cgImage: sky, options: [.colorSpace: NSNull()])
        for cloud in wallpaper.clouds {
            // Drawn with room around it, so one that goes past the edge is blurred as if it went on.
            guard let mark = CIFilter(name: "CIConstantColorGenerator", parameters: ["inputColor": CIColor(
                red: CGFloat(cloud.color >> 16 & 255) / 255, green: CGFloat(cloud.color >> 8 & 255) / 255, blue: CGFloat(cloud.color & 255) / 255)])?.outputImage,
                  let mask = ellipse(CGSize(width: cloud.width * k, height: cloud.height * k)) else { continue }
            let at = CGAffineTransform(translationX: cloud.x * k, y: whole.height - (cloud.y + cloud.height) * k)
            let soft = CIImage(cgImage: mask, options: [.colorSpace: NSNull()]).transformed(by: at).applyingGaussianBlur(sigma: 38 * k)
            image = mark.cropped(to: whole).applyingFilter("CIBlendWithAlphaMask", parameters: ["inputBackgroundImage": image, "inputMaskImage": soft])
        }
        return render(image.cropped(to: whole), whole)
    }

    private static func ellipse(_ size: CGSize) -> CGImage? {
        guard let c = CGContext(data: nil, width: Int(size.width), height: Int(size.height), bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        c.setFillColor(CGColor(colorSpace: space, components: [1, 1, 1, 1])!)
        c.fillEllipse(in: CGRect(origin: .zero, size: size))
        return c.makeImage()
    }

    /// Their picture, turned the right way up and no bigger than a screen needs.
    static func photo(_ url: URL, most: Int = 2880) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: most,
              ] as CFDictionary) else { return nil }
        // Into the colors everything else is mixed in, and with nothing see-through.
        guard let c = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0, space: space,
                                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        c.setFillColor(CGColor(colorSpace: space, components: [0.1, 0.12, 0.16, 1])!)
        c.fill(CGRect(x: 0, y: 0, width: image.width, height: image.height))
        c.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return c.makeImage()
    }
}

/// The wallpaper in use. One for the app.
@MainActor
final class Look: ObservableObject {
    static let shared = Look()

    @Published private(set) var wallpaper: Wallpaper
    @Published private(set) var pictures: WallpaperMaker.Set?
    /// Why their picture could not be used.
    @Published var problem: String?
    private let defaults: UserDefaults
    /// A copy of their picture: it keeps working when they move or delete the one they picked.
    let ownPicture: URL
    private var making = 0

    init(defaults: UserDefaults = .standard, folder: URL? = nil) {
        self.defaults = defaults
        ownPicture = (folder ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Free the Cam"))
            .appendingPathComponent("wallpaper.heic")
        var saved = Wallpaper(rawValue: defaults.string(forKey: "wallpaper") ?? "") ?? .dusk
        if saved == .own, !FileManager.default.fileExists(atPath: ownPicture.path) { saved = .dusk }
        wallpaper = saved
        // The first one is there when the window opens.
        pictures = WallpaperMaker.make(saved, own: ownPicture)
    }

    var hasOwn: Bool { FileManager.default.fileExists(atPath: ownPicture.path) }

    func thumb(_ wallpaper: Wallpaper) -> CGImage? { WallpaperMaker.plain(wallpaper, own: ownPicture, most: 400) }

    func pick(_ new: Wallpaper) {
        guard new != .own || hasOwn else { return choose() }
        problem = nil
        wallpaper = new
        defaults.set(new.rawValue, forKey: "wallpaper")
        making += 1
        let mine = making, own = ownPicture
        Task {
            let made = await Task.detached(priority: .userInitiated) { WallpaperMaker.make(new, own: own) }.value
            if mine == making, let made { pictures = made }
        }
    }

    func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.image]
        panel.prompt = "Use Picture"
        panel.message = "Pick a picture to put behind the window."
        if panel.runModal() == .OK, let url = panel.url { use(url) }
    }

    /// Their own picture. The file they picked is never changed.
    @discardableResult func use(_ url: URL) -> Bool {
        guard let image = WallpaperMaker.photo(url) else { problem = "That file isn't a picture Free the Cam can open."; return false }
        do {
            try FileManager.default.createDirectory(at: ownPicture.deletingLastPathComponent(), withIntermediateDirectories: true)
            let data = NSMutableData()
            guard let to = CGImageDestinationCreateWithData(data, UTType.heic.identifier as CFString, 1, nil) else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(to, image, [kCGImageDestinationLossyCompressionQuality: 0.85] as CFDictionary)
            guard CGImageDestinationFinalize(to) else { throw CocoaError(.fileWriteUnknown) }
            try (data as Data).write(to: ownPicture, options: .atomic)
        } catch {
            problem = "Could not keep that picture: \(error.localizedDescription)"
            return false
        }
        pick(.own)
        return true
    }
}
