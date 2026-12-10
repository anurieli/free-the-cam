import Document
import Foundation
import simd

/// A 3D .cube file. Red changes fastest.
package struct CubeLUT {
    package let size: Int
    package let low: SIMD3<Float>, high: SIMD3<Float>
    package let data: [SIMD3<Float>]
    /// Five colors, dark to light, when the file says what it looks like.
    package let palette: [[Double]]?

    package static func parse(_ text: String) throws -> CubeLUT {
        var size = 0, low = SIMD3<Float>(0, 0, 0), high = SIMD3<Float>(1, 1, 1), palette: [[Double]]?
        var data: [SIMD3<Float>] = []
        for (n, raw) in text.split(whereSeparator: \.isNewline).enumerated() {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            if line.hasPrefix("#") {
                if palette == nil { palette = Self.palette(in: line) }
                continue
            }
            let words = line.split(whereSeparator: { $0 == " " || $0 == "\t" })
            func floats(_ from: Int, _ count: Int) throws -> [Float] {
                let v = words.dropFirst(from).compactMap { Float($0) }
                guard v.count == count, v.allSatisfy(\.isFinite) else { throw RecorderError("Line \(n + 1) isn't \(count) numbers.") }
                return v
            }
            switch words[0].uppercased() {
            case "TITLE", "LUT_3D_INPUT_RANGE", "LUT_IN_VIDEO_RANGE", "LUT_OUT_VIDEO_RANGE": continue
            case "LUT_1D_SIZE", "LUT_1D_INPUT_RANGE": throw RecorderError("That is a 1D LUT. Only 3D .cube files work.")
            case "LUT_3D_SIZE":
                guard words.count == 2, let s = Int(words[1]), (2...65).contains(s) else { throw RecorderError("LUT_3D_SIZE must be a number from 2 to 65.") }
                size = s
                data.reserveCapacity(s * s * s)
            case "DOMAIN_MIN": let v = try floats(1, 3); low = SIMD3(v[0], v[1], v[2])
            case "DOMAIN_MAX": let v = try floats(1, 3); high = SIMD3(v[0], v[1], v[2])
            default:
                guard size > 0 else { throw RecorderError("This isn't a 3D .cube file: it has no LUT_3D_SIZE.") }
                guard data.count < size * size * size else { throw RecorderError("The file has more rows than LUT_3D_SIZE \(size) needs.") }
                let v = try floats(0, 3)
                data.append(SIMD3(v[0], v[1], v[2]))
            }
        }
        guard size > 0 else { throw RecorderError("This isn't a 3D .cube file: it has no LUT_3D_SIZE.") }
        guard data.count == size * size * size else { throw RecorderError("The file has \(data.count) rows, and LUT_3D_SIZE \(size) needs \(size * size * size).") }
        guard all(high .> low) else { throw RecorderError("DOMAIN_MAX must be above DOMAIN_MIN.") }
        return CubeLUT(size: size, low: low, high: high, data: data, palette: palette)
    }

    /// `# PALETTE r g b r g b ...`, five colors.
    static func palette(in line: String) -> [[Double]]? {
        let words = line.dropFirst().split(whereSeparator: { $0 == " " || $0 == "\t" })
        guard words.first?.uppercased() == "PALETTE", words.count == 16 else { return nil }
        let v = words.dropFirst().compactMap { Double($0) }
        guard v.count == 15, v.allSatisfy(\.isFinite) else { return nil }
        return (0..<5).map { i in (0..<3).map { min(max(v[i * 3 + $0], 0), 1) } }
    }

    /// Trilinear.
    package func sample(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let top = Float(size - 1)
        let p = simd_clamp((c - low) / (high - low), SIMD3(repeating: 0), SIMD3(repeating: 1)) * top
        let i = SIMD3<Int>(Int(p.x), Int(p.y), Int(p.z)), f = p - SIMD3<Float>(Float(i.x), Float(i.y), Float(i.z))
        let n = size
        func at(_ x: Int, _ y: Int, _ z: Int) -> SIMD3<Float> { data[min(x, n - 1) + n * (min(y, n - 1) + n * min(z, n - 1))] }
        func mix(_ a: SIMD3<Float>, _ b: SIMD3<Float>, _ t: Float) -> SIMD3<Float> { a + (b - a) * t }
        let x0 = mix(at(i.x, i.y, i.z), at(i.x + 1, i.y, i.z), f.x), x1 = mix(at(i.x, i.y + 1, i.z), at(i.x + 1, i.y + 1, i.z), f.x)
        let x2 = mix(at(i.x, i.y, i.z + 1), at(i.x + 1, i.y, i.z + 1), f.x), x3 = mix(at(i.x, i.y + 1, i.z + 1), at(i.x + 1, i.y + 1, i.z + 1), f.x)
        return mix(mix(x0, x1, f.y), mix(x2, x3, f.y), f.z)
    }
}

/// The LUT files in the app's own folder. A name from saved data is never trusted to stay inside it.
package enum LUTs {
    /// Tests point this at a temporary folder.
    package static var folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Free the Cam/LUTs")

    private static let largest = 64 << 20

    package static var names: [String] {
        let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)) ?? []
        return files.map(\.lastPathComponent).filter { $0.lowercased().hasSuffix(".cube") }.sorted { $0.localizedStandardCompare($1) == .orderedAscending }
    }

    static func isSafe(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 200 && !name.hasPrefix(".") && !name.contains("/") && !name.contains("\\") && !name.contains("..") && !name.contains("\0")
            && (name as NSString).lastPathComponent == name
    }

    /// Where a LUT is, if the name is a plain file name and the file is there.
    package static func url(_ name: String) -> URL? {
        guard isSafe(name) else { return nil }
        let url = folder.appendingPathComponent(name)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Copies a .cube file in. Returns its name here.
    package static func add(_ url: URL) throws -> String {
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0, size <= largest else { throw RecorderError(size == 0 ? "That file is empty or can't be read." : "That file is too big for a LUT.") }
        let data = try Data(contentsOf: url)
        _ = try CubeLUT.parse(String(decoding: data, as: UTF8.self))
        return try place(data, stem: url.deletingPathExtension().lastPathComponent)
    }

    /// Saves .cube text as a look of its own.
    package static func save(_ text: String, named: String) throws -> String {
        let data = Data(text.utf8)
        guard data.count <= largest else { throw RecorderError("That look is too big.") }
        _ = try CubeLUT.parse(text)
        return try place(data, stem: named)
    }

    static func clean(_ stem: String, suffix: String = ".cube", fallback: String = "Look") -> String {
        var s = stem.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: "\\", with: "-").replacingOccurrences(of: ":", with: "-")
        s = String(s.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) })
        if s.lowercased().hasSuffix(suffix) { s = String(s.dropLast(suffix.count)) }
        s = s.replacingOccurrences(of: "..", with: ".").trimmingCharacters(in: CharacterSet.whitespaces.union(CharacterSet(charactersIn: ".")))
        s = String(s.prefix(80)).trimmingCharacters(in: .whitespaces)
        return s.isEmpty ? fallback : s
    }

    /// Never over a different file: the same bytes reuse the name, otherwise a number is added.
    /// Other folders of small files use it too (the sound presets), with their own extension, fallback name and names kept for others.
    static func place(_ data: Data, stem: String, in folder: URL? = nil, ext: String = "cube", fallback: String = "Look", reserved: [String] = []) throws -> String {
        let fm = FileManager.default, base = clean(stem, suffix: "." + ext, fallback: fallback), folder = folder ?? Self.folder
        try fm.createDirectory(at: folder, withIntermediateDirectories: true)
        var n = reserved.contains { $0.caseInsensitiveCompare(base) == .orderedSame } ? 2 : 1
        while n < 10_000 {
            let name = n == 1 ? "\(base).\(ext)" : "\(base) \(n).\(ext)"
            let to = folder.appendingPathComponent(name)
            if fm.fileExists(atPath: to.path) {
                if let old = try? Data(contentsOf: to), old == data { return name }
            } else {
                do {
                    try data.write(to: to, options: .withoutOverwriting)
                    return name
                } catch CocoaError.fileWriteFileExists {
                    if let old = try? Data(contentsOf: to), old == data { return name }
                }
            }
            n += 1
        }
        throw RecorderError("There are too many files with that name.")
    }

    /// Changes when the file does.
    static func stamp(_ name: String) -> String {
        guard let url = url(name), let v = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) else { return "" }
        return "\(v.contentModificationDate?.timeIntervalSince1970 ?? 0)/\(v.fileSize ?? 0)"
    }

    private static let lock = NSLock()
    private static var loaded: [(key: String, lut: CubeLUT?)] = []

    /// nil: missing or not usable, which just means it isn't applied.
    package static func load(_ name: String) -> CubeLUT? {
        guard let url = url(name) else { return nil }
        let key = "\(url.path)|\(stamp(name))"
        lock.lock()
        if let hit = loaded.first(where: { $0.key == key }) { lock.unlock(); return hit.lut }
        lock.unlock()
        let size = (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        let lut = size > 0 && size <= largest ? (try? Data(contentsOf: url)).flatMap { try? CubeLUT.parse(String(decoding: $0, as: UTF8.self)) } : nil
        lock.lock()
        loaded = Array(([(key, lut)] + loaded.filter { $0.key != key }).prefix(4))
        lock.unlock()
        return lut
    }

    /// The five colors a look says it has, dark to light. Reads only the top of the file.
    package static func palette(_ name: String) -> [[Double]]? {
        guard let url = url(name), let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }
        let head = String(decoding: (try? handle.read(upToCount: 8192)) ?? Data(), as: UTF8.self)
        for line in head.split(whereSeparator: \.isNewline).prefix(40) {
            let s = line.trimmingCharacters(in: .whitespaces)
            if s.hasPrefix("#"), let p = CubeLUT.palette(in: s) { return p }
        }
        return nil
    }
}
