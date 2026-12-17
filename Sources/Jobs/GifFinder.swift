import Foundation

/// Finds GIFs and memes on the internet and fetches them, for a job. The app does it: the job can't reach those places itself.
package struct GifFinder: Sendable {
    /// One that was found. `address` is its film, the largest there is.
    package struct Gif: Codable, Equatable, Sendable {
        package var title: String, url: String
        package var width: Int, height: Int
        package var seconds: Double?
        package init(title: String, url: String, width: Int, height: Int, seconds: Double? = nil) {
            (self.title, self.url, self.width, self.height, self.seconds) = (title, url, width, height, seconds)
        }
    }
    package struct File: Sendable {
        package var data: Data
        /// mp4, mov or gif.
        package var type: String
        package var width: Int, height: Int, seconds: Double
        /// Some of its moments beside each other, to see what is in it.
        package var look: Data
        package init(data: Data, type: String, width: Int, height: Int, seconds: Double, look: Data) {
            (self.data, self.type, self.width, self.height, self.seconds, self.look) = (data, type, width, height, seconds, look)
        }
    }

    /// Both throw `JobTrouble` in words for the job.
    package var find: @Sendable (String) async throws -> [Gif]
    package var fetch: @Sendable (URL) async throws -> File
    package init(find: @escaping @Sendable (String) async throws -> [Gif], fetch: @escaping @Sendable (URL) async throws -> File) {
        self.find = find
        self.fetch = fetch
    }

    /// The start of a fetched one's name. It is as large as it was ever made, and it plays again when it ends.
    package static let prefix = "gif-"

    /// Only a place on the internet, and only a safe way to it.
    package static func place(_ address: String) throws -> URL {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)), url.scheme?.lowercased() == "https", let host = url.host, url.user == nil, url.port == nil || url.port == 443 else {
            throw JobTrouble("Give the whole web address, starting with https.")
        }
        guard !PostLink.isPrivate(host) else { throw JobTrouble("Only places on the internet can be opened.") }
        return url
    }

    // MARK: Reading the pages

    /// The pages that look for these words.
    package static func searches(_ words: String) -> [URL] {
        let slug = words.lowercased().folding(options: .diacriticInsensitive, locale: nil).unicodeScalars.split { !($0.isASCII && CharacterSet.alphanumerics.contains($0)) }.prefix(10).map(String.init).joined(separator: "-")
        guard !slug.isEmpty else { return [] }
        return ["https://giphy.com/search/\(slug)", "https://tenor.com/search/\(slug)-gifs"].compactMap(URL.init(string:))
    }

    /// The GIFs a search page of GIPHY or Tenor lists, in its order. Anything else in it is left alone.
    package static func list(_ page: String) -> [Gif] {
        let text = plain(page)
        var out: [Gif] = []
        func add(_ title: String, _ url: String, _ w: String, _ h: String, _ seconds: Double? = nil) {
            guard let w = Int(w), let h = Int(h), w >= 100, h >= 100, (try? place(url)) != nil, !out.contains(where: { $0.url == url }) else { return }
            out.append(.init(title: String(title.prefix(90)), url: url, width: w, height: h, seconds: seconds))
        }
        // GIPHY: the film at its own size, and a larger one if there is.
        let film = #""(original_mp4|hd)":\{"height":"?(\d+)"?,"width":"?(\d+)"?,"mp4_size":"?\d+"?,"mp4":"(https://media\d*\.giphy\.com/[^"]+\.mp4)[^"]*"\}"#
        var best: [String: (title: String, url: String, w: String, h: String)] = [:], order: [String] = []
        for m in matches(film, text) {
            let id = URL(string: m.parts[3])?.deletingLastPathComponent().lastPathComponent ?? ""
            if let had = best[id], (Int(had.w) ?? 0) >= (Int(m.parts[2]) ?? 0) { continue }
            if best[id] == nil { order.append(id) }
            best[id] = (before(#""(?:alt_text|title)":"([^"]{3,200})""#, in: text, at: m.at), m.parts[3], m.parts[2], m.parts[1])
        }
        for id in order { if let b = best[id] { add(b.title, b.url, b.w, b.h) } }
        // Tenor.
        for m in matches(#""mp4":\{"url":"(https://media\d*\.tenor\.com/[^"]+\.mp4)","duration":([\d.]+),"preview":"[^"]*","dims":\[(\d+),(\d+)\]"#, text) {
            add(after(#""content_description":"([^"]{3,200})""#, in: text, at: m.at), m.parts[0], m.parts[2], m.parts[3], Double(m.parts[1]))
        }
        return out
    }

    /// The film or the GIF that a page is about, best first.
    package static func onPage(_ page: String) -> [String] {
        var out: [String] = []
        for what in [#"og:video(?::secure_url|:url)?"#, "og:image"] {
            for tag in matches(#"<meta\b[^>]*\bproperty=["']("# + what + #")["'][^>]*>"#, page) {
                guard let c = matches(#"\bcontent=["'](https://[^"']+)["']"#, tag.whole).first?.parts[0].replacingOccurrences(of: "&amp;", with: "&"),
                      let type = URL(string: c)?.pathExtension.lowercased(), ["mp4", "mov", "m4v", "gif"].contains(type), !out.contains(c) else { continue }
                out.append(c)
            }
        }
        return out
    }

    private static func plain(_ s: String) -> String { s.replacingOccurrences(of: "\\\"", with: "\"").replacingOccurrences(of: "\\u002F", with: "/").replacingOccurrences(of: "\\/", with: "/").replacingOccurrences(of: "\\u0026", with: "&") }

    private struct Match { var whole: String, parts: [String], at: NSRange }
    private static func matches(_ pattern: String, _ text: String, _ range: NSRange? = nil) -> [Match] {
        guard let r = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return [] }
        let t = text as NSString
        return r.matches(in: text, range: range ?? NSRange(location: 0, length: t.length)).map { m in
            Match(whole: t.substring(with: m.range), parts: (1..<max(1, m.numberOfRanges)).map { m.range(at: $0).location == NSNotFound ? "" : t.substring(with: m.range(at: $0)) }, at: m.range)
        }
    }
    private static func before(_ pattern: String, in text: String, at: NSRange) -> String {
        let from = max(0, at.location - 12000)
        return matches(pattern, text, NSRange(location: from, length: at.location - from)).last?.parts[0] ?? ""
    }
    private static func after(_ pattern: String, in text: String, at: NSRange) -> String {
        let from = at.location + at.length
        return matches(pattern, text, NSRange(location: from, length: min(3000, (text as NSString).length - from))).first?.parts[0] ?? ""
    }
}

package extension JobDesk {
    /// Looks for GIFs. What it finds counts as found by a search, so the job may fetch it.
    func findGifs(_ words: String, with finder: GifFinder) async throws -> String {
        guard mine != nil else { throw JobTrouble("Only a job that OpenCam runs can do that.") }
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words.count <= 100 else { throw JobTrouble("Say in a few words which GIF to look for.") }
        let found = try open(nil), step = UUID().uuidString, began = Date(), title = "Searched the web for GIFs: \u{201C}\(words)\u{201D}"
        try JobLog.add(.init(.search, title, step: step, asked: words, open: true), to: found.log)
        do {
            let all = try await finder.find(words).prefix(60), gifs = Array((all.filter { $0.width >= 480 } + all.filter { $0.width < 480 }).prefix(30))
            guard !gifs.isEmpty else { throw JobTrouble("No GIF was found with those words. Try fewer or other ones.") }
            let coder = JSONEncoder()
            coder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
            let list = String(decoding: try coder.encode(gifs), as: UTF8.self)
            try JobLog.add(.init(.search, title, step: step, asked: words, got: list, seconds: Date().timeIntervalSince(began)), to: found.log)
            return "\(list)\n\nCall get_gif with the url of one, exactly as it is here. Width and height are its pixels: of two that fit, take the larger."
        } catch {
            let why = (error as? JobTrouble)?.text ?? error.localizedDescription
            try JobLog.add(.init(.search, title, step: step, asked: words, got: why, seconds: Date().timeIntervalSince(began), wrong: true), to: found.log)
            throw JobTrouble(why)
        }
    }

    /// Puts a real GIF in the job's `assets`. Returns what to tell the job.
    func getGif(_ address: String, with finder: GifFinder) async throws -> String {
        guard mine != nil else { throw JobTrouble("Only a job that OpenCam runs can do that.") }
        let found = try open(nil), url = try GifFinder.place(address)
        guard Self.knows(address, found) else { throw JobTrouble("You can only fetch what the person named, or what a search found. Call get_gif with words first, and give the url exactly as it came back.") }
        let site = url.host ?? "the web", step = UUID().uuidString, began = Date()
        try JobLog.add(.init(.tool, "Getting a GIF from \(site)", step: step, asked: address, open: true), to: found.log)
        do {
            let f = try await finder.fetch(url), folder = found.folder.appendingPathComponent("assets")
            let last = url.deletingPathExtension().lastPathComponent
            let name = try Self.keep(f.data, called: GifFinder.prefix + Self.slug(last == "giphy" || last == "giphy-hd" ? url.deletingLastPathComponent().lastPathComponent : last, or: "web"), as: f.type, in: folder)
            let look = try Self.keep(f.look, called: "look-" + (name as NSString).deletingPathExtension, as: "jpg", in: folder), long = String(format: "%.1f", f.seconds)
            try JobLog.add(.init(.tool, "Got a GIF from \(site), \(long) seconds", step: step, asked: address, got: "assets/\(name)", seconds: Date().timeIntervalSince(began), files: ["assets/\(name)", "assets/\(look)"], from: address), to: found.log)
            return "The real one, as assets/\(name): \(f.width) by \(f.height) pixels, \(long) seconds, and it plays again when it ends. Look at assets/\(look) with Read first, which shows moments of it: is it what they asked for? Lay it with set_layers, kind picture, asset {file: \"\(name)\"}, with a box of its own shape inside the place of the note. Don't change the file or make it larger: it keeps moving as it is."
        } catch {
            let why = (error as? JobTrouble)?.text ?? error.localizedDescription
            try JobLog.add(.init(.tool, "Couldn't get a GIF from \(site)", step: step, asked: address, got: why, seconds: Date().timeIntervalSince(began), wrong: true), to: found.log)
            throw JobTrouble("\(why) Try another one that fits. If there is none, leave the note, and say so under could_not.")
        }
    }
}
