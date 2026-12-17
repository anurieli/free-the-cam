import Foundation

/// A web address a job wants a picture of.
package enum PostLink: Equatable, Sendable {
    case x(String), tiktok(String), linkedin(String), page(URL)

    /// Throws in words for the job.
    package init(_ text: String) throws {
        guard let url = URL(string: text.trimmingCharacters(in: .whitespacesAndNewlines)), ["http", "https"].contains(url.scheme?.lowercased() ?? ""), let host = url.host?.lowercased(), url.user == nil, url.port == nil || url.port == 80 || url.port == 443 else {
            throw JobTrouble("Give the post's whole web address, starting with https.")
        }
        func on(_ domain: String) -> Bool { host == domain || host.hasSuffix("." + domain) }
        func id(_ pattern: String) -> String? {
            let path = url.path
            guard let r = try? NSRegularExpression(pattern: pattern), let m = r.firstMatch(in: path, range: NSRange(path.startIndex..., in: path)), let found = Range(m.range(at: m.numberOfRanges - 1), in: path) else { return nil }
            return String(path[found])
        }
        if on("x.com") || on("twitter.com"), let n = id(#"/status(es)?/(\d{5,25})"#) { self = .x(n); return }
        if on("tiktok.com") {
            guard let n = id(#"/(video|photo|v2|v1)/(\d{10,25})"#) else { throw JobTrouble("That TikTok address has no video number in it. Find the long one, like https://www.tiktok.com/@name/video/123.") }
            self = .tiktok(n)
            return
        }
        if on("linkedin.com") {
            // Both ways LinkedIn writes one, and the number after the dash in a shared address.
            for (pattern, kind) in [(#"urn:li:activity:(\d{15,25})"#, "activity"), (#"urn:li:share:(\d{15,25})"#, "share"), (#"urn:li:ugcPost:(\d{15,25})"#, "ugcPost"), (#"activity-(\d{15,25})"#, "activity"), (#"share-(\d{15,25})"#, "share"), (#"ugcPost-(\d{15,25})"#, "ugcPost")] {
                if let n = id(pattern) { self = .linkedin("\(kind):\(n)"); return }
            }
        }
        guard !Self.isPrivate(host) else { throw JobTrouble("Only pages on the internet can be opened.") }
        self = .page(url)
    }

    /// On this Mac or its network.
    package static func isPrivate(_ host: String) -> Bool {
        let h = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "[]."))
        // A name has a dot and no number at its end. Anything else is an address, also the odd ways to write one.
        return !h.contains(".") || h.contains(":") || ["localhost", "local", "internal", "lan", "home", "arpa", "test", "onion"].contains { h == $0 || h.hasSuffix("." + $0) } || (h.split(separator: ".").last.map { $0.allSatisfy(\.isNumber) || $0.hasPrefix("0x") } ?? true)
    }

    /// The page that shows only this post, without an account. Made from its number, so nothing else goes out with it.
    package var address: URL {
        switch self {
        case let .x(n): URL(string: "https://platform.twitter.com/embed/Tweet.html?id=\(n)&theme=light&dnt=true")!
        case let .tiktok(n): URL(string: "https://www.tiktok.com/embed/v2/\(n)")!
        case let .linkedin(n): URL(string: "https://www.linkedin.com/embed/feed/update/urn:li:\(n)")!
        case let .page(url): url
        }
    }

    package var site: String {
        switch self {
        case .x: "X"
        case .tiktok: "TikTok"
        case .linkedin: "LinkedIn"
        case let .page(url): url.host ?? "the web"
        }
    }

    var name: String {
        switch self {
        case let .x(n): "post-x-\(n)"
        case let .tiktok(n): "post-tiktok-\(n)"
        case let .linkedin(n): "post-linkedin-\(n.split(separator: ":").last ?? "")"
        case let .page(url): "page-" + (url.host ?? "").replacingOccurrences(of: ".", with: "-").filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }.prefix(40)
        }
    }
}

/// Takes a real picture of a post or a page, for a job. The app does it, without a window: the job can't reach those places itself.
package struct PostCamera: Sendable {
    package struct Picture: Sendable {
        package var png: Data
        package var width: Int, height: Int
        package init(png: Data, width: Int, height: Int) {
            self.png = png
            self.width = width
            self.height = height
        }
    }

    /// Throws `JobTrouble` when there is nothing real to show, such as a post that is gone or a page that wants a login. Never a picture of that.
    package var shoot: @Sendable (PostLink) async throws -> Picture
    package init(shoot: @escaping @Sendable (PostLink) async throws -> Picture) { self.shoot = shoot }
}

package extension JobDesk {
    /// Puts a real picture of a post or page in the job's `assets`. Returns what to tell the job.
    func capturePost(_ address: String, with camera: PostCamera) async throws -> String {
        guard mine != nil else { throw JobTrouble("Only a job that OpenCam runs can do that.") }
        let found = try open(nil), link = try PostLink(address)
        if case .page = link, !Self.knows(address, found) { throw JobTrouble("You can only open a page that the person named, that your own web search found, or that you downloaded. Download it first, and give the address exactly as you did there.") }
        let step = UUID().uuidString, began = Date()
        try JobLog.add(.init(.tool, "Taking a picture of \(link.site)", step: step, asked: address, open: true), to: found.log)
        do {
            let p = try await camera.shoot(link)
            let name = try Self.keep(p.png, called: link.name, as: "png", in: found.folder.appendingPathComponent("assets"))
            try JobLog.add(.init(.tool, "Took a picture of \(link.site)", step: step, asked: address, got: "assets/\(name)", seconds: Date().timeIntervalSince(began), files: ["assets/\(name)"], from: address), to: found.log)
            return "The real one, as assets/\(name), \(p.width) by \(p.height) pixels. Look at it with Read before you use it: is it the right post, and whole? Lay it with set_layers, kind picture, asset {file: \"\(name)\"}. Don't draw it again or write its words yourself."
        } catch {
            let why = (error as? JobTrouble)?.text ?? error.localizedDescription
            try JobLog.add(.init(.tool, "Couldn't take a picture of \(link.site)", step: step, asked: address, got: why, seconds: Date().timeIntervalSince(began), wrong: true), to: found.log)
            throw JobTrouble("\(why) Try another post that fits. Don't make one up: if there is none, leave the note, and say so under could_not.")
        }
    }

    /// Whether the person gave this address, or a web search did. Otherwise a page that was read could have the job carry something out in an address.
    internal static func knows(_ address: String, _ found: JobStore.Found) -> Bool {
        let a = address.trimmingCharacters(in: .whitespacesAndNewlines), job = found.job
        func says(_ text: String) -> Bool { text.components(separatedBy: CharacterSet.whitespacesAndNewlines.union(.init(charactersIn: "<>\"'()"))).contains { $0 == a || $0.trimmingCharacters(in: .init(charactersIn: ".,;:!?")) == a } }
        if says(job.sentence) || job.changes.contains(where: { says($0.text) }) { return true }
        // Only what came back, and never what it asked: the app wrote these lines down, not the job.
        return JobLog.merged(JobLog.read(found.log).steps).contains { s in
            // What the app downloaded for it was already asked for.
            (s.kind == .tool && s.source == .measured && s.wrong != true && s.title.hasPrefix("Downloaded from") && s.from == a) ||
            s.kind == .search && s.source == .measured && s.title.hasPrefix("Searched the web") && s.asked?.contains(a) != true && (s.got?.replacingOccurrences(of: "\\/", with: "/").contains("\"url\":\"\(a)\"") ?? false)
        }
    }
}
