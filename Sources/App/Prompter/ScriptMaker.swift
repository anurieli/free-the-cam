import Assist
import Foundation

/// Writes a script from what the person says it is about, and remembers what each one was made from.
/// Everything outside (the model, the network, yt-dlp, folders, the clock) is in `Source`, so tests pass their own.
@MainActor
final class ScriptMaker: ObservableObject {
    struct Source {
        /// The plan, or the key when Settings says key. Claude only, no tools.
        var run: @MainActor () throws -> ClaudeCode.Run
        /// A page's HTML.
        var fetch: (URL) async throws -> String
        var reelLink: (String) async throws -> String
        var reelVideo: (URL) async throws -> String
        var canPullLinks: () -> Bool
        var library: () -> ContentLibrary
        /// Where new scripts go.
        var folder: @MainActor () -> URL
        var defaults: UserDefaults
        var today: () -> Date
        /// Every script written is kept here, with what went in and how it was rated.
        var log: GenerationLog
        /// "key" when Settings says key, else "plan": the same choice `run` makes.
        var reader: @MainActor () -> String
        /// Moves a file to the macOS Trash. The one thing the app removes from the library is a style it rewrites.
        var trash: (URL) throws -> Void

        /// `folder` is the app's script folder, from `ScriptLibrary`.
        static func live(folder: @escaping @MainActor () -> URL) -> Source {
            Source(
                run: { Cleaner.picked(.standard) == .claude ? try Cleaner.Source().reader(.claude) : ClaudeCode.run },
                fetch: Self.page,
                reelLink: ReelWords.words(ofLink:),
                reelVideo: ReelWords.words(ofVideo:),
                canPullLinks: { ReelWords.program != nil },
                library: { ContentLibrary.picked(.standard) },
                folder: folder,
                defaults: .standard,
                today: Date.init,
                log: .standard,
                reader: { Cleaner.picked(.standard) == .claude ? "key" : "plan" },
                trash: { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) })
        }

        /// Plain, with a time limit and a size limit. Only text: a PDF or an image would reach Claude as junk.
        private static func page(_ url: URL) async throws -> String {
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard let http = response as? HTTPURLResponse, http.statusCode == 200, data.count <= 5_000_000 else { throw Trouble("That link couldn't be read.") }
            let kind = (http.value(forHTTPHeaderField: "Content-Type") ?? "").lowercased()
            guard kind.hasPrefix("text/") || kind.hasPrefix("application/xhtml") else {
                throw Trouble("That link isn't a web page the app can read. Paste the text in instead.")
            }
            return String(decoding: data, as: UTF8.self)
        }
    }

    enum StylePick: Hashable { case none, saved(String), copy }

    @Published var about = ""
    /// A type's name.
    @Published var type = ""
    @Published var style = StylePick.none
    /// An audience's name. "" is None.
    @Published var audience = ""
    @Published var copyLink = ""
    @Published var copyVideo: URL?
    /// A reel's words, pasted. Used before the link and the video.
    @Published var copyWords = ""
    @Published var length = ScriptLength.standard
    /// "Reading the link...", "Getting the reel...", "Writing...", "Reading the style...". nil: idle.
    @Published private(set) var working: String?
    /// True while a script is being written, Generate Again included. A style being read is not a script: `working` is set and this is not.
    @Published private(set) var writingScript = false
    @Published var problem: String?
    @Published private(set) var types: [ContentLibrary.Choice] = []
    @Published private(set) var styles: [ContentLibrary.Choice] = []
    @Published private(set) var audiences: [ContentLibrary.Choice] = []
    @Published private(set) var libraryMissing = false

    private let source: Source
    /// Stops the one piece of work running: a script, or a style.
    private var stop: (() -> Void)?

    init(source: Source) {
        self.source = source
        refresh()
    }

    /// Rereads types and styles. A pick that is gone falls back: a type to the first one, a saved style to none.
    func refresh() {
        let library = source.library()
        libraryMissing = library.missing
        types = library.types()
        styles = library.styles()
        audiences = library.audiences()
        if !audiences.contains(where: { $0.name == audience }) { audience = "" }
        if !types.contains(where: { $0.name == type }) { type = types.first?.name ?? "" }
        if case let .saved(name) = style, !styles.contains(where: { $0.name == name }) { style = .none }
    }

    func cancel() { stop?() }

    /// Set when Generate closes the sheet to start a write, so closing it then keeps what the write says.
    private var started = false

    func startedFromSheet() { started = true }

    /// The sheet went away. A message it showed with nothing started is cleared, so it is not left on the panel.
    /// A write that is running, or that failed after the sheet closed, keeps its own.
    func sheetClosed() {
        defer { started = false }
        if !started, !writingScript { problem = nil }
    }

    // MARK: Writing

    /// What one script is made from.
    private struct Request {
        var about: String
        var type: String
        var style: StylePick
        /// "" is None.
        var audience = ""
        var copyLink = ""
        var copyVideo: URL?
        /// A reel's words that are already known.
        var copyWords: String?
        /// Links to remember as the style's sources, besides the ones in `about`.
        var sources: [String] = []
        var seconds: Int
        /// The log record this one started from, for Generate Again.
        var again: String?
        /// How the style to copy was given, when it is known better than the request says: Generate Again passes the reel's words.
        var styleSource: String?
    }

    /// What the sheet holds now.
    private func current() -> Request {
        let pasted = copyWords.trimmingCharacters(in: .whitespacesAndNewlines)
        return Request(about: about, type: type, style: style, audience: audience, copyLink: copyLink, copyVideo: copyVideo,
                       copyWords: style == .copy && !pasted.isEmpty ? pasted : nil, seconds: length.seconds)
    }

    /// Why a script can't be started now, from what needs no waiting. nil: it can. The sheet asks before it closes.
    func cantStart() -> String? { cantStart(current()) }

    private func cantStart(_ request: Request) -> String? {
        let about = request.about.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = request.copyLink.trimmingCharacters(in: .whitespacesAndNewlines)
        let copying = request.style == .copy
        let hasSource = request.copyWords != nil || !link.isEmpty || request.copyVideo != nil
        if about.isEmpty, !(copying && hasSource) { return "Say what the script is about." }
        if copying, !hasSource { return "Add a link to a reel, drop its video in, or paste its words." }
        if copying, request.copyWords == nil, !link.isEmpty, !source.canPullLinks() {
            return "Getting a reel from a link needs yt-dlp. Drop the video in instead, or install it with: brew install yt-dlp"
        }
        return nil
    }

    /// Returns the new file, or nil if it failed or was cancelled. `problem` says why.
    func generate() async -> URL? { await perform(current()) }

    /// The same choices, a new file.
    func again(_ script: URL) async -> URL? {
        guard let made = made(script) else {
            problem = "This script wasn't written here."
            return nil
        }
        let pick: StylePick = made.copy != nil ? .copy : made.style == Self.noStyle ? .none : .saved(made.style)
        let inAbout = Set(PageText.links(in: made.about))
        let first = made.log.flatMap { source.log.record($0) }
        return await perform(Request(about: made.about, type: made.type, style: pick, audience: made.audience ?? "", copyWords: made.copy,
                                     sources: made.links.filter { !inAbout.contains($0) }, seconds: made.seconds,
                                     again: first?.id, styleSource: first?.input["styleSource"]))
    }

    private func perform(_ request: Request) async -> URL? {
        guard stop == nil else { return nil }
        problem = nil
        writingScript = true
        defer { writingScript = false }
        do {
            return try await exclusive(nil) { try await self.make(request) }
        } catch {
            problem = error.localizedDescription
            return nil
        }
    }

    /// One piece of work at a time, a script or a style, and `cancel()` stops it.
    /// nil when another is running or this one was cancelled; a cancelled one has written nothing.
    private func exclusive<T: Sendable>(_ first: String?, _ work: @escaping @MainActor () async throws -> T) async throws -> T? {
        guard stop == nil else { return nil }
        if let first { working = first }
        let task = Task { @MainActor in try await work() }
        stop = { task.cancel() }
        defer {
            stop = nil
            working = nil
        }
        do {
            return try await task.value
        } catch {
            if task.isCancelled || error is CancellationError { return nil }
            throw error
        }
    }

    private static let noStyle = "None", copied = "Copied"

    /// Characters of a reel's words that are sent and kept, and of what was typed that is kept (it is sent whole).
    static let longestKept = 20_000
    private static func kept(_ text: String) -> String { String(text.prefix(longestKept)) }

    private func make(_ request: Request) async throws -> URL {
        if let why = cantStart(request) { throw Trouble(why) }
        let about = request.about.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = request.copyLink.trimmingCharacters(in: .whitespacesAndNewlines)
        let copying = request.style == .copy

        let library = source.library()
        let type = library.types().first { $0.name == request.type } ?? library.types()[0]
        var style: ContentLibrary.Choice?
        if case let .saved(name) = request.style { style = library.styles().first { $0.name == name } }

        let audience = request.audience.isEmpty ? nil : library.audiences().first { $0.name == request.audience }

        var pages: [(link: String, text: String)] = []
        var links = PageText.links(in: about)
        for found in links {
            working = "Reading the link..."
            guard let url = URL(string: found) else { throw Trouble("That link couldn't be read.") }
            let html: String
            do {
                html = try await source.fetch(url)
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                throw error as? Trouble ?? Trouble("That link couldn't be read.")
            }
            // A page built by JavaScript has no text until a browser runs it.
            let text = PageText.plain(html: html)
            guard !text.isEmpty else { throw Trouble("That link has no text the app can read. Paste the text in instead.") }
            pages.append((found, text))
        }

        var words = request.copyWords.map(Self.kept)
        if copying, words == nil {
            working = "Getting the reel..."
            do {
                if !link.isEmpty {
                    words = Self.kept(try await source.reelLink(link))
                    links.append(link)
                } else if let video = request.copyVideo {
                    words = Self.kept(try await source.reelVideo(video))
                }
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                throw link.isEmpty ? error : Trouble("That reel couldn't be fetched. Save the video and drop it in instead.")
            }
        }
        links += request.sources

        let styleName = style?.name ?? (copying ? Self.copied : Self.noStyle)
        let length = ScriptLength(seconds: request.seconds)
        let ask = ScriptAsk(about: about, pages: pages, type: type, style: style, audience: audience, copy: words, length: length,
                            doctrine: library.doctrine(short: length.short),
                            feedback: ScriptFeedback.picked(library).toSend(type: type.name, style: styleName, audience: audience?.name ?? Self.noStyle))
        working = "Writing..."
        let reader = source.reader()
        let began = source.today()
        let written = try await ScriptWriter.write(ask, run: try source.run())
        let took = source.today().timeIntervalSince(began)
        try Task.checkCancellation()
        let file = try ScriptFile.create(title: written.title, text: written.markdown, in: source.folder())
        // A log that can't be written never fails or undoes a script.
        let id = UUID().uuidString
        let styleSource = copying ? request.styleSource ?? (request.copyWords != nil ? "pasted" : link.isEmpty ? "video" : "link") : style == nil ? "none" : "saved"
        let record = GenerationLog.Record(
            id: id, kind: "script", at: source.today(), again: request.again,
            input: ["about": about, "type": type.name, "style": styleName, "audience": audience?.name ?? Self.noStyle, "length": length.label, "seconds": String(length.seconds),
                    "styleSource": styleSource, "links": links.joined(separator: "\n")],
            pulled: ScriptWriter.pulled(ask),
            sent: .init(system: written.system, text: written.text, reader: reader),
            output: .init(title: written.title, file: file.lastPathComponent, text: written.markdown, seconds: took))
        let logged = (try? source.log.add(record)) != nil
        remember(Made(type: type.name, style: styleName, length: length.label, seconds: length.seconds, about: Self.kept(about), copy: words, links: links,
                      log: logged ? id : nil, audience: audience?.name), for: file)
        return file
    }

    // MARK: What was made

    struct Made: Codable, Equatable {
        var type, style, length: String
        var seconds: Int
        var about: String
        /// The reel's words, so Save This Style and Generate Again work later.
        var copy: String?
        var links: [String]
        /// The generation log's record for this script, nil when it couldn't be written.
        var log: String?
        /// nil: none. Scripts saved before audiences have no key and read as none.
        var audience: String?
    }

    private struct Kept: Codable {
        var made: Made
        /// Counts up, so the newest is the biggest.
        var order: Int
    }

    private static let key = "generatedScripts"
    private static let most = 100

    private func kept() -> [String: Data] { source.defaults.dictionary(forKey: Self.key) as? [String: Data] ?? [:] }

    /// nil: not generated here.
    func made(_ script: URL) -> Made? {
        kept()[script.path].flatMap { try? JSONDecoder().decode(Kept.self, from: $0) }?.made
    }

    private func remember(_ made: Made, for script: URL) {
        var all = kept()
        let next = all.values.compactMap { try? JSONDecoder().decode(Kept.self, from: $0).order }.max().map { $0 + 1 } ?? 0
        guard let data = try? JSONEncoder().encode(Kept(made: made, order: next)) else { return }
        all[script.path] = data
        if all.count > Self.most {
            var order: [(path: String, at: Int)] = []
            for (path, stored) in all {
                if let found = try? JSONDecoder().decode(Kept.self, from: stored) { order.append((path, found.order)) }
            }
            order.sort { $0.at > $1.at }
            let keep = Set(order.prefix(Self.most).map(\.path))
            all = all.filter { keep.contains($0.key) }
            all[script.path] = data
        }
        source.defaults.set(all, forKey: Self.key)
    }

    // MARK: Rating

    func rate(_ script: URL, good: Bool, why: String) throws {
        guard let made = made(script) else { throw Trouble("This script wasn't written here.") }
        let day = DateFormatter()
        day.locale = Locale(identifier: "en_US_POSIX")
        day.dateFormat = "yyyy-MM-dd"
        let rating = ScriptRating(date: day.string(from: source.today()), good: good, type: made.type, style: made.style, audience: made.audience ?? Self.noStyle, length: made.length,
                                  script: script.lastPathComponent, why: why)
        try ScriptFeedback.picked(writableLibrary()).save(rating)
        // The rating is saved; the log is a record of it, and a failure here is ignored.
        guard let id = made.log else { return }
        let current = try? String(contentsOf: script, encoding: .utf8)
        let original = source.log.record(id)?.output.text
        let edited = current != nil && current != original ? current : nil
        try? source.log.rate(id, GenerationLog.Feedback(at: source.today(), good: good, why: why, edited: edited))
    }

    /// The library to write in. A folder that is set and gone is never made again: that would hide that it moved,
    /// and split the log. Only `_Playbook` and `_Playbook/script-styles` are ever created, under a folder that is there.
    private func writableLibrary() throws -> ContentLibrary {
        let library = source.library()
        if library.missing { throw Trouble("Your content library folder can't be found. Pick it again in Settings.") }
        return library
    }

    func rating(_ script: URL) -> ScriptRating? {
        ScriptFeedback.picked(source.library()).rating(forScript: script.lastPathComponent)
    }

    // MARK: Styles

    private func styleFolder() throws -> URL {
        guard let folder = try writableLibrary().stylesFolder else { throw Trouble("Pick a content library folder in Settings first.") }
        return folder
    }

    private func reel(of script: URL) throws -> Made {
        guard let made = made(script), made.copy != nil else { throw Trouble("This script wasn't made from a reel.") }
        return made
    }

    /// Writes a new style from the reel this script copied. False: another piece of work is running, or this one was cancelled.
    @discardableResult
    func saveStyle(from script: URL, name: String) async throws -> Bool {
        guard stop == nil else { return false }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Trouble("Give the style a name.") }
        let folder = try styleFolder()
        let stem = ScriptFile.fileName(name)
        let file = folder.appendingPathComponent(stem + ".md")
        let taken = source.library().styles().contains { $0.name.caseInsensitiveCompare(stem) == .orderedSame }
            || ["md", "txt"].contains { FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(stem).\($0)").path) }
        guard !taken else { throw Trouble("There is already a style with that name.") }
        let made = try reel(of: script)
        let run = try source.run()
        let done = try await exclusive("Reading the style...") {
            let manifest = try await ScriptWriter.manifest(name: name, links: made.links, words: [made.copy ?? ""], run: run)
            // Cancelled while Claude wrote: nothing is written. From here to the end there is no wait.
            try Task.checkCancellation()
            _ = try self.styleFolder()
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            do {
                try Data(manifest.utf8).write(to: file, options: .withoutOverwriting)
            } catch CocoaError.fileWriteFileExists {
                throw Trouble("There is already a style with that name.")
            }
        } != nil
        if done { refresh() }
        return done
    }

    /// Rewrites a saved style so it covers this reel too. The old file goes to the Trash first, so there is a way back,
    /// and its front matter is kept on top of the new text. False: another piece of work is running, or this one was cancelled.
    @discardableResult
    func addToStyle(_ name: String, from script: URL) async throws -> Bool {
        guard stop == nil else { return false }
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let folder = try styleFolder()
        let stem = ScriptFile.fileName(name)
        guard let file = ["md", "txt"].map({ folder.appendingPathComponent("\(stem).\($0)") }).first(where: { FileManager.default.fileExists(atPath: $0.path) }) else {
            throw Trouble("That style isn't there any more.")
        }
        guard let old = try? String(contentsOf: file, encoding: .utf8) else { throw Trouble("That style can't be read.") }
        let made = try reel(of: script)
        var links: [String] = []
        for link in PageText.links(in: old) + made.links where !links.contains(link) { links.append(link) }
        let split = ContentLibrary.frontMatter(old)
        let current = split.body.trimmingCharacters(in: .whitespacesAndNewlines)
        let run = try source.run()
        let done = try await exclusive("Reading the style...") {
            let manifest = try await ScriptWriter.manifest(name: name, links: links, words: [made.copy ?? ""], current: current, run: run)
            // Cancelled while Claude wrote: nothing is trashed or written. From here to the end there is no wait.
            try Task.checkCancellation()
            _ = try self.styleFolder()
            try self.source.trash(file)
            try Data((split.head + manifest).utf8).write(to: file, options: .withoutOverwriting)
        } != nil
        if done { refresh() }
        return done
    }
}
