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
                today: Date.init)
        }

        /// Plain, with a time limit and a size limit.
        private static func page(_ url: URL) async throws -> String {
            var request = URLRequest(url: url, timeoutInterval: 20)
            request.setValue("Mozilla/5.0", forHTTPHeaderField: "User-Agent")
            let (data, response) = try await URLSession.shared.data(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 5_000_000 else { throw Trouble("That link couldn't be read.") }
            return String(decoding: data, as: UTF8.self)
        }
    }

    enum StylePick: Hashable { case none, saved(String), copy }

    @Published var about = ""
    /// A type's name.
    @Published var type = ""
    @Published var style = StylePick.none
    @Published var copyLink = ""
    @Published var copyVideo: URL?
    @Published var length = ScriptLength.standard
    /// "Reading the link...", "Getting the reel...", "Writing...". nil: idle.
    @Published private(set) var working: String?
    @Published var problem: String?
    @Published private(set) var types: [ContentLibrary.Choice] = []
    @Published private(set) var styles: [ContentLibrary.Choice] = []
    @Published private(set) var libraryMissing = false

    private let source: Source
    private var task: Task<URL, Error>?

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
        if !types.contains(where: { $0.name == type }) { type = types.first?.name ?? "" }
        if case let .saved(name) = style, !styles.contains(where: { $0.name == name }) { style = .none }
    }

    func cancel() { task?.cancel() }

    // MARK: Writing

    /// What one script is made from.
    private struct Request {
        var about: String
        var type: String
        var style: StylePick
        var copyLink = ""
        var copyVideo: URL?
        /// A reel's words that are already known.
        var copyWords: String?
        /// Links to remember as the style's sources, besides the ones in `about`.
        var sources: [String] = []
        var seconds: Int
    }

    /// Returns the new file, or nil if it failed or was cancelled. `problem` says why.
    func generate() async -> URL? {
        await perform(Request(about: about, type: type, style: style, copyLink: copyLink, copyVideo: copyVideo, seconds: length.seconds))
    }

    /// The same choices, a new file.
    func again(_ script: URL) async -> URL? {
        guard let made = made(script) else {
            problem = "This script wasn't written here."
            return nil
        }
        let pick: StylePick = made.copy != nil ? .copy : made.style == Self.noStyle ? .none : .saved(made.style)
        let inAbout = Set(PageText.links(in: made.about))
        return await perform(Request(about: made.about, type: made.type, style: pick, copyWords: made.copy,
                                     sources: made.links.filter { !inAbout.contains($0) }, seconds: made.seconds))
    }

    private func perform(_ request: Request) async -> URL? {
        guard task == nil else { return nil }
        problem = nil
        let work = Task { try await make(request) }
        task = work
        defer {
            task = nil
            working = nil
        }
        do {
            return try await work.value
        } catch {
            if work.isCancelled || error is CancellationError { return nil }
            problem = error.localizedDescription
            return nil
        }
    }

    private static let noStyle = "None", copied = "Copied"

    /// Characters of a reel's words that are sent and kept, and of what was typed that is kept (it is sent whole).
    static let longestKept = 20_000
    private static func kept(_ text: String) -> String { String(text.prefix(longestKept)) }

    private func make(_ request: Request) async throws -> URL {
        let about = request.about.trimmingCharacters(in: .whitespacesAndNewlines)
        let link = request.copyLink.trimmingCharacters(in: .whitespacesAndNewlines)
        let copying = request.style == .copy
        let hasSource = request.copyWords != nil || !link.isEmpty || request.copyVideo != nil
        if about.isEmpty, !(copying && hasSource) { throw Trouble("Say what the script is about.") }
        if copying, !hasSource { throw Trouble("Add a link to a reel, or drop its video in.") }
        if copying, request.copyWords == nil, !link.isEmpty, !source.canPullLinks() {
            throw Trouble("Getting a reel from a link needs yt-dlp. Drop the video in instead, or install it with: brew install yt-dlp")
        }

        let library = source.library()
        let type = library.types().first { $0.name == request.type } ?? library.types()[0]
        var style: ContentLibrary.Choice?
        if case let .saved(name) = request.style { style = library.styles().first { $0.name == name } }

        var pages: [(link: String, text: String)] = []
        var links = PageText.links(in: about)
        for found in links {
            working = "Reading the link..."
            guard let url = URL(string: found) else { throw Trouble("That link couldn't be read.") }
            do {
                pages.append((found, PageText.plain(html: try await source.fetch(url))))
            } catch {
                if error is CancellationError || Task.isCancelled { throw CancellationError() }
                throw Trouble("That link couldn't be read.")
            }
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
        let ask = ScriptAsk(about: about, pages: pages, type: type, style: style, copy: words, length: length,
                            doctrine: library.doctrine(short: length.short),
                            feedback: ScriptFeedback.picked(library).toSend(type: type.name, style: styleName))
        working = "Writing..."
        let written = try await ScriptWriter.write(ask, run: try source.run())
        try Task.checkCancellation()
        let file = try ScriptFile.create(title: written.title, text: written.markdown, in: source.folder())
        remember(Made(type: type.name, style: styleName, length: length.label, seconds: length.seconds, about: Self.kept(about), copy: words, links: links), for: file)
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
        let rating = ScriptRating(date: day.string(from: source.today()), good: good, type: made.type, style: made.style, length: made.length,
                                  script: script.lastPathComponent, why: why)
        try ScriptFeedback.picked(writableLibrary()).save(rating)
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

    /// Writes a new style from the reel this script copied.
    func saveStyle(from script: URL, name: String) async throws {
        let name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { throw Trouble("Give the style a name.") }
        let folder = try styleFolder()
        let stem = ScriptFile.fileName(name)
        let file = folder.appendingPathComponent(stem + ".md")
        let taken = source.library().styles().contains { $0.name.caseInsensitiveCompare(stem) == .orderedSame }
            || ["md", "txt"].contains { FileManager.default.fileExists(atPath: folder.appendingPathComponent("\(stem).\($0)").path) }
        guard !taken else { throw Trouble("There is already a style with that name.") }
        let made = try reel(of: script)
        let manifest = try await ScriptWriter.manifest(name: name, links: made.links, words: [made.copy ?? ""], run: try source.run())
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        do {
            try Data(manifest.utf8).write(to: file, options: .withoutOverwriting)
        } catch CocoaError.fileWriteFileExists {
            throw Trouble("There is already a style with that name.")
        }
        refresh()
    }

    /// Rewrites a saved style so it covers this reel too.
    func addToStyle(_ name: String, from script: URL) async throws {
        let folder = try styleFolder()
        let stem = ScriptFile.fileName(name)
        guard let file = ["md", "txt"].map({ folder.appendingPathComponent("\(stem).\($0)") }).first(where: { FileManager.default.fileExists(atPath: $0.path) }),
              let old = try? String(contentsOf: file, encoding: .utf8) else { throw Trouble("That style isn't there any more.") }
        let made = try reel(of: script)
        let before = old.components(separatedBy: .whitespacesAndNewlines).filter { $0.hasPrefix("http://") || $0.hasPrefix("https://") }
        var links = before
        for link in made.links where !links.contains(link) { links.append(link) }
        let manifest = try await ScriptWriter.manifest(name: name, links: links, words: [old, made.copy ?? ""], run: try source.run())
        try Data(manifest.utf8).write(to: file, options: .atomic)
        refresh()
    }
}
