import Foundation

/// Finds sounds on the internet, like a line someone is known for, and fetches them for a job. The app does it: the job can't reach those places itself. New in 1.91.
package struct SoundFinder: Sendable {
    /// One that was found: a short sound, or a video with the line somewhere in it.
    package struct Sound: Codable, Equatable, Sendable {
        package var title: String, url: String
        package var seconds: Double?
        package init(title: String, url: String, seconds: Double? = nil) { (self.title, self.url, self.seconds) = (title, url, seconds) }
    }
    /// What to keep of it.
    package struct Part: Equatable, Sendable {
        /// The words it has to have. Only they are kept.
        package var says: String?
        /// Seconds in the sound or video it comes from.
        package var start: Double?, end: Double?
        package init(says: String? = nil, start: Double? = nil, end: Double? = nil) { (self.says, self.start, self.end) = (says, start, end) }
    }
    package struct Heard: Equatable, Sendable {
        package var text: String, start: Double, end: Double
        package init(_ text: String, _ start: Double, _ end: Double) { (self.text, self.start, self.end) = (text, start, end) }
    }
    package struct File: Sendable {
        package var data: Data
        package var type: String
        package var seconds: Double
        /// Where it was in the whole one.
        package var from: Double
        /// What is said in the finished file, listened to again. nil: this Mac can't write down speech yet.
        package var words: String?
        /// Other places where the same words are said.
        package var others: [Double]
        package init(data: Data, type: String, seconds: Double, from: Double, words: String?, others: [Double] = []) {
            (self.data, self.type, self.seconds, self.from, self.words, self.others) = (data, type, seconds, from, words, others)
        }
    }

    /// Both throw `JobTrouble` in words for the job.
    package var find: @Sendable (String) async throws -> [Sound]
    package var fetch: @Sendable (URL, Part) async throws -> File
    package init(find: @escaping @Sendable (String) async throws -> [Sound], fetch: @escaping @Sendable (URL, Part) async throws -> File) {
        self.find = find
        self.fetch = fetch
    }

    /// The longest that is laid on a video.
    package static let longest = 60.0

    // MARK: Reading the pages

    package static func search(_ words: String) -> URL? {
        var c = URLComponents(string: "https://www.myinstants.com/en/search/")
        c?.queryItems = [.init(name: "name", value: words)]
        return c?.url
    }

    /// The sounds a page of Myinstants lists, in its order.
    package static func list(_ page: String) -> [Sound] {
        var out: [Sound] = []
        for m in GifFinder.matches(#"<button\b[^>]*\bonclick="play\('(/media/sounds/[^'"<>\s]+)'[^"]*"[^>]*\btitle="([^"]*)""#, page) {
            let url = "https://www.myinstants.com" + m.parts[0]
            guard (try? GifFinder.place(url)) != nil, !out.contains(where: { $0.url == url }) else { continue }
            var title = m.parts[1].replacingOccurrences(of: "&amp;", with: "&").replacingOccurrences(of: "&#x27;", with: "'").replacingOccurrences(of: "&quot;", with: "\"")
            if title.hasPrefix("Play ") { title.removeFirst(5) }
            if title.hasSuffix(" sound") { title.removeLast(6) }
            out.append(.init(title: String(title.trimmingCharacters(in: .whitespaces).prefix(90)), url: url))
        }
        return out
    }

    /// The sound a page is about, best first.
    package static func onPage(_ page: String, at base: URL) -> [URL] {
        var found: [String] = []
        for tag in GifFinder.matches(#"<meta\b[^>]*\bproperty=["']og:audio(?::secure_url|:url)?["'][^>]*>"#, page) { found += GifFinder.matches(#"\bcontent=["']([^"']+)["']"#, tag.whole).prefix(1).map { $0.parts[0] } }
        found += GifFinder.matches(#"<(?:audio|source)\b[^>]*\bsrc=["']([^"']+\.(?:mp3|m4a|wav|aac|flac)(?:\?[^"']*)?)["']"#, page).map { $0.parts[0] }
        found += GifFinder.matches(#"<a\b[^>]*\bhref=["']([^"']+\.(?:mp3|m4a|wav))["']"#, page).map { $0.parts[0] }
        var out: [URL] = []
        for f in found {
            guard let url = URL(string: f.replacingOccurrences(of: "&amp;", with: "&"), relativeTo: base)?.absoluteURL, let safe = try? GifFinder.place(url.absoluteString), !out.contains(safe) else { continue }
            out.append(safe)
        }
        return out
    }

    /// The places whose videos yt-dlp may open. No others: it follows where a page leads, and the app can't check that.
    package static func isVideoSite(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased() else { return false }
        return ["youtube.com", "youtu.be", "x.com", "twitter.com", "tiktok.com", "instagram.com", "vimeo.com", "reddit.com", "soundcloud.com", "facebook.com", "dailymotion.com", "twitch.tv"].contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: Finding the line

    private static func plain(_ s: String) -> [String] {
        s.lowercased().folding(options: .diacriticInsensitive, locale: nil).replacingOccurrences(of: "\u{2019}", with: "").replacingOccurrences(of: "'", with: "")
            .unicodeScalars.split { !CharacterSet.alphanumerics.contains($0) }.map(String.init)
    }

    /// Every place where exactly these words are said, one after the other.
    package static func places(of says: String, in words: [Heard]) -> [ClosedRange<Double>] {
        let want = plain(says), heard = words.flatMap { w in plain(w.text).map { ($0, w) } }
        guard !want.isEmpty, heard.count >= want.count else { return [] }
        var out: [ClosedRange<Double>] = [], i = 0
        while i + want.count <= heard.count {
            if zip(want, heard[i...]).allSatisfy({ $0 == $1.0 }) {
                let a = heard[i].1.start, b = heard[i + want.count - 1].1.end
                if b > a { out.append(a...b) }
                i += want.count
            } else { i += 1 }
        }
        return out
    }

    package static func says(_ says: String, _ text: String) -> Bool { !places(of: says, in: text.split(separator: " ").enumerated().map { .init(String($1), Double($0), Double($0) + 0.9) }).isEmpty }

    /// The place with a little air, but nothing of the words beside it.
    package static func room(_ r: ClosedRange<Double>, in words: [Heard], of length: Double) -> ClosedRange<Double> {
        let before = words.last { $0.end <= r.lowerBound + 0.01 }?.end ?? 0, after = words.first { $0.start >= r.upperBound - 0.01 }?.start ?? length
        let a = max(0, r.lowerBound - 0.08, min(before, r.lowerBound)), b = min(length, r.upperBound + 0.2, max(after - 0.02, r.upperBound))
        return a...max(b, a + 0.05)
    }

    /// What is said, with when, for whoever has to pick.
    package static func script(_ words: [Heard]) -> String {
        var lines: [String] = [], i = 0
        while i < words.count {
            let some = words[i..<min(i + 12, words.count)]
            lines.append(String(format: "%.1f: ", some.first!.start) + some.map(\.text).joined(separator: " "))
            i += 12
        }
        return lines.joined(separator: "\n")
    }
}

package extension JobDesk {
    /// Looks for sounds. What it finds counts as found by a search, so the job may fetch it.
    func findSounds(_ words: String, with finder: SoundFinder) async throws -> String {
        guard mine != nil else { throw JobTrouble("Only a job that OpenCam runs can do that.") }
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty, words.count <= 100 else { throw JobTrouble("Say in a few words which sound to look for.") }
        let found = try open(nil), step = UUID().uuidString, began = Date(), title = "Searched the web for sounds: \u{201C}\(words)\u{201D}"
        try JobLog.add(.init(.search, title, step: step, asked: words, open: true), to: found.log)
        do {
            let all = try await finder.find(words).prefix(24)
            guard !all.isEmpty else { throw JobTrouble("No sound was found with those words. Try fewer or other ones.") }
            let coder = JSONEncoder()
            coder.outputFormatting = [.withoutEscapingSlashes, .sortedKeys]
            let list = String(decoding: try coder.encode(Array(all)), as: UTF8.self)
            try JobLog.add(.init(.search, title, step: step, asked: words, got: list, seconds: Date().timeIntervalSince(began)), to: found.log)
            return "\(list)\n\nCall find_sound again with the url of one, exactly as it is here, and says: the words that have to be in it. Then only those words are kept. The original recording sounds better than a copy of it, and has no music or other sounds under it."
        } catch {
            let why = (error as? JobTrouble)?.text ?? error.localizedDescription
            try JobLog.add(.init(.search, title, step: step, asked: words, got: why, seconds: Date().timeIntervalSince(began), wrong: true), to: found.log)
            throw JobTrouble(why)
        }
    }

    /// Puts a real sound in the job's `assets`, cut out and at an even loudness. Returns what to tell the job.
    func getSound(_ address: String, _ part: SoundFinder.Part, with finder: SoundFinder) async throws -> String {
        guard mine != nil else { throw JobTrouble("Only a job that OpenCam runs can do that.") }
        let found = try open(nil), url = try GifFinder.place(address)
        guard Self.knows(address, found) else { throw JobTrouble("You can only fetch what the person named, or what a search found. Call find_sound with words first, and give the url exactly as it came back.") }
        if let a = part.start, let b = part.end, b <= a { throw JobTrouble("end has to be after start.") }
        let site = url.host ?? "the web", step = UUID().uuidString, began = Date(), asked = address + (part.says.map { "\nsays: \($0)" } ?? "")
        try JobLog.add(.init(.tool, "Getting a sound from \(site)", step: step, asked: asked, open: true), to: found.log)
        do {
            let f = try await finder.fetch(url, part), name = try Self.keep(f.data, called: "sound-" + Self.slug(part.says ?? url.deletingPathExtension().lastPathComponent, or: "web"), as: f.type, in: found.folder.appendingPathComponent("assets")), long = String(format: "%.1f", f.seconds)
            let heard = f.words.map { $0.isEmpty ? "No words are heard in it." : "OpenCam listened to it, and hears: \u{201C}\($0.prefix(600))\u{201D}" } ?? "Nobody checked the words: this Mac can't write down speech yet."
            try JobLog.add(.init(.tool, "Got a sound from \(site), \(long) seconds", step: step, asked: asked, got: "assets/\(name)\n\(heard)", seconds: Date().timeIntervalSince(began), files: ["assets/\(name)"], from: address), to: found.log)
            let others = f.others.isEmpty ? "" : " The same words are also said at \(f.others.prefix(8).map { String(format: "%.1f", $0) }.joined(separator: ", ")) seconds. To take one of those, call again with start a little before it."
            return "The real one, as assets/\(name): \(long) seconds, from \(String(format: "%.1f", f.from)) seconds into it. \(heard)\(others) The silence around it is gone and its loudness is even. Lay it with set_layers, kind sound, asset {file: \"\(name)\"}, start where it should be heard, and end \(long) seconds later. volume 1 is as loud as the voice of a finished video. While they are talking use about 0.4, so they are still understood, and in a pause about 0.8. check_layers measures it against their voice there."
        } catch {
            let why = (error as? JobTrouble)?.text ?? error.localizedDescription
            try JobLog.add(.init(.tool, "Couldn't get a sound from \(site)", step: step, asked: asked, got: why, seconds: Date().timeIntervalSince(began), wrong: true), to: found.log)
            throw JobTrouble("\(why)\nTry another one that fits. If there is none, leave the note, and say so under could_not.")
        }
    }
}
