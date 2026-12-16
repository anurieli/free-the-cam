import Assist
import Document
import Editing
import Interop
import Jobs
import SwiftUI

/// The Library beside the words: find a clip, and lay it over a sentence.
struct FootagePanel: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel
    @ObservedObject var library: LibraryModel
    @ObservedObject var jobs: JobCenter
    @State private var tab: Tab
    @State private var over = false
    @State private var making: Bool

    enum Tab { case all, assets, mine }

    /// `tab` and `making`: for pictures of the panel.
    init(model: AppModel, edit: EditorModel, library: LibraryModel, jobs: JobCenter, tab: Tab = .all, making: Bool = false) {
        self.model = model
        self.edit = edit
        self.library = library
        self.jobs = jobs
        _tab = State(initialValue: tab)
        _making = State(initialValue: making)
    }

    var body: some View {
        let used = edit.usedClips
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Text("Footage").font(.kit(.title))
                if edit.copying > 0 { ProgressView().controlSize(.mini).help("Copying into the project's assets.") }
                Spacer(minLength: 0)
                Button { edit.toggleFootage() } label: { Image(systemName: "xmark") }.buttonStyle(.round(22)).focusable(false).help("Closes the library.").accessibilityLabel("Close")
            }
            .howTo("Footage beside the editor")
            if tab != .assets { CoverLine(edit: edit, head: edit.playing ? .still : edit.head) }
            KitTabs(tabs: [(.all, "All footage"), (.assets, "Assets \(edit.assets.count)"), (.mine, "In this video \(used.count)")], picked: $tab)
            switch tab {
            case .all: all
            case .assets: assets
            case .mine: inThisVideo(used)
            }
            TakeJobs(model: model, jobs: jobs, take: edit.take, active: true)
            KitLine()
            MakeClip(model: model, edit: edit, jobs: jobs, open: $making)
        }
        .onAppear { library.offerBroll() }
        .task { await edit.readAssets() }
        .contentShape(Rectangle())
        .overlay { if over { RoundedRectangle(cornerRadius: Kit.Corner.small, style: .continuous).strokeBorder(.white, style: StrokeStyle(lineWidth: 1.5, dash: [5])).allowsHitTesting(false) } }
        .onDrop(of: [.fileURL], isTargeted: $over) { providers in
            Task { edit.addAssets(await DroppedThings.files(providers)) }
            return true
        }
        // What was just dropped shows.
        .onChange(of: edit.assets.count) { old, new in if new > old, edit.copying > 0 { tab = .assets } }
    }

    // MARK: Assets

    @ViewBuilder private var assets: some View {
        if edit.assets.isEmpty {
            Text("Drop pictures and videos here, on the picture or on the timeline. They are copied into this project's assets.")
                .font(.kit(.body)).foregroundStyle(.quiet).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                LazyVGrid(columns: Self.columns, spacing: 12) {
                    ForEach(edit.assets) { a in
                        CoverTile(clip: a.clip, under: a.item.kind == .picture ? "Picture" : "Video", button: "Add", edit: edit) { edit.lay([a], at: .playhead) }
                            .onDrag {
                                edit.laying.carriedAsset = a
                                edit.laying.carried = a.cover
                                return NSItemProvider(object: a.item.name as NSString)
                            }
                    }
                }
                .padding(.bottom, 6)
            }
            .scrollIndicators(.never)
            Text("Drag one onto the picture or the timeline, or click Add to put it at the playhead. A picture shows for 10 seconds.").font(.kit(.small)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: All footage

    @ViewBuilder private var all: some View {
        LibrarySearchField(library: library)
        SectionPills(library: library, place: .all, small: true).controlSize(.small)
        // Your own takes have no id without Footage, and this take can't cover itself.
        let rows = library.rows(.all).filter { $0.clip.cover() != nil && $0.clip.take != edit.take.name }
        if rows.isEmpty { empty } else {
            ScrollView {
                LazyVGrid(columns: Self.columns, spacing: 12) {
                    ForEach(rows, id: \.clip.id) { hit in
                        CoverTile(clip: hit.clip, under: hit.moment.map { "\(clockText($0.start))  \u{201C}\($0.text.trimmingCharacters(in: .whitespaces))\u{201D}" }, button: swaps ? "Use this" : "Cover", edit: edit) {
                            if let c = hit.clip.cover(at: hit.moment?.start) { edit.cover(c) }
                        }
                        .onDrag {
                            guard let c = hit.clip.cover(at: hit.moment?.start) else { return NSItemProvider() }
                            edit.laying.carried = c
                            edit.laying.carriedAsset = nil
                            return NSItemProvider(object: c.name as NSString)
                        }
                    }
                }
                .padding(.bottom, 6)
            }
            .scrollIndicators(.never)
        }
        Text("Drag a clip onto a sentence, the picture or the timeline, or click \(swaps ? "Use this" : "Cover"). The video points at the clip in your library, so nothing is copied.").font(.kit(.small)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
    }

    private static let columns = [GridItem(.adaptive(minimum: 104, maximum: 190), spacing: 10, alignment: .top)]
    private var swaps: Bool { edit.wordPick == nil && edit.selectedLayer?.kind == .broll }

    private var empty: some View {
        VStack(alignment: .leading, spacing: 8) {
            if library.state == .loading || library.state == .empty {
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text("Reading your footage") }
            } else if !library.query.isEmpty {
                Text("Nothing matches \u{201C}\(library.query)\u{201D}. Try a word you said in the clip, or what it shows.")
            } else if !library.hasFootage {
                Text("B-roll comes from Footage, which sorts what your cameras film. It isn't on this Mac.")
            } else {
                Text("No clips like that.")
            }
            if library.filter != LibraryFilter() { Button("Show Everything") { library.filter = LibraryFilter() } }
            Spacer(minLength: 0)
        }
        .font(.kit(.body)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: In this video

    @ViewBuilder private func inThisVideo(_ used: [EditorModel.UsedClip]) -> some View {
        if used.isEmpty {
            Text("No B-roll in this video yet.").font(.kit(.body)).foregroundStyle(.quiet).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        } else {
            ScrollView {
                LazyVGrid(columns: Self.columns, spacing: 12) {
                    ForEach(used) { u in
                        // One that left the library still has its place here.
                        let clip = library.clip(u.id) ?? edit.assets.first { $0.clip.id == u.id }?.clip ?? LibraryClip(id: u.id)
                        CoverTile(clip: clip, name: u.name, under: u.layers.map { Layer.clock($0.start) }.joined(separator: ", "), button: "Show", edit: edit) { edit.selectLayer(u.layers[0].id) }
                    }
                }
                .padding(.bottom, 6)
            }
            .scrollIndicators(.never)
        }
    }
}

extension LibraryModel {
    /// The Cutting room's panel starts at B-roll, with no words typed. The same list as the Library, so nothing is read twice.
    func offerBroll() {
        query = ""
        filter = LibraryFilter()
        if clips.contains(where: { $0.sections.contains(Self.broll) }) { filter.section = Self.broll }
        if state == .empty { reload() }
    }
}

/// What the next clip would cover.
private struct CoverLine: View {
    @ObservedObject var edit: EditorModel
    @ObservedObject var head: Playhead

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            switch edit.coverPlace {
            case let .swap(l): line("Swaps", l.label, l.when)
            case let .over(r, words): line("Covers", words.isEmpty ? "the next seconds" : "\u{201C}\(words)\u{201D}", "\(Layer.clock(r.start)) to \(Layer.clock(r.end))")
            case let .nowhere(why): Text(why).foregroundStyle(.quiet)
            }
        }
        .font(.kit(.small)).lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
    }

    private func line(_ what: String, _ which: String, _ when: String) -> some View {
        (Text("\(what) ").foregroundColor(Kit.quiet) + Text(which) + Text("  \(when)").foregroundColor(Kit.quiet)).help(which)
    }
}

/// A clip, small, with the one thing to do with it.
private struct CoverTile: View {
    let clip: LibraryClip
    var name: String?
    let under: String?
    let button: String
    let edit: EditorModel
    let go: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Color.clear.aspectRatio(16 / 9, contentMode: .fit)
                .overlay { Thumb(url: clip.picture ?? clip.plays, size: 320) }
                .overlay(alignment: .topLeading) { if clip.isMade { CornerPill("Made by AI").padding(5) } }
                .overlay(alignment: .bottomTrailing) { if clip.length > 0 { CornerPill(clockText(clip.length)).padding(5) } }
                .clipShape(RoundedRectangle(cornerRadius: Kit.Corner.small, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: Kit.Corner.small, style: .continuous).strokeBorder(Kit.line) }
            Text(name ?? clip.label).font(.kit(.small)).lineLimit(1)
            Text(under ?? (clip.usedIn.isEmpty ? "Not used yet" : "Used in \(clip.usedIn.count)")).font(.system(size: 11)).foregroundStyle(.quiet).lineLimit(1)
            Button(button, action: go).controlSize(.small).focusable(false).accessibilityLabel("\(button): \(name ?? clip.label)")
        }
        .contentShape(Rectangle())
        .help([name ?? clip.label, clip.summary, clip.usedIn.isEmpty ? nil : "Used in \(clip.usedIn.joined(separator: ", "))"].compactMap { $0 }.joined(separator: "\n"))
    }
}

/// The jobs that work from this take. `active`: only the ones that aren't done.
struct TakeJobs: View {
    let model: AppModel
    @ObservedObject var jobs: JobCenter
    let take: TakeItem
    var active = false

    var body: some View {
        let all = jobs.of(take.movie).filter { !active || !$0.job.state.isOver }
        ForEach(all.prefix(4)) { f in
            Button { model.openJob(f.id) } label: {
                HStack(spacing: 8) {
                    if f.job.state == .working { ProgressView().controlSize(.mini) }
                    VStack(alignment: .leading, spacing: 1) {
                        Text(JobRow.short(f.job.sentence)).font(.kit(.small)).lineLimit(1)
                        Text(f.job.state == .working ? f.job.doing ?? "Working" : StatePill.name(f.job.state)).font(.system(size: 11)).foregroundStyle(f.job.state == .needsYou ? Kit.amber : Kit.quiet).lineLimit(1)
                    }
                    Spacer(minLength: 4)
                    Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).foregroundStyle(.quiet)
                }
                .padding(.horizontal, 10).padding(.vertical, 6).plate(Kit.Corner.small).contentShape(Rectangle())
            }
            .buttonStyle(.plain).focusable(false).help("Opens the job.")
        }
    }
}

/// "Nothing fits? Make one": the likely cost first, then a job.
struct MakeClip: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel
    @ObservedObject var jobs: JobCenter
    @Binding var open: Bool
    @State private var prompt = ""
    @State private var seconds = 5
    @State private var missing: String?
    @FocusState private var typing: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { open.toggle(); typing = open } label: { HStack(spacing: 6) { Image(systemName: "sparkles"); Text("Nothing fits? Make one") } }
                .buttonStyle(.pill(on: open)).focusable(false).howTo("Make a clip with AI")
            if open {
                if let block = jobs.block { BlockNote(block: block) } else if let missing { noKey(missing) } else { form }
            }
        }
        .onAppear {
            look()
            fit()
        }
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in look() }
        .onChange(of: open) {
            look()
            fit()
        }
    }

    private func look() { missing = jobs.clips.missing() }
    private func fit() { seconds = Self.seconds(edit.coverPlace, jobs.clips.lengths) }

    private func noKey(_ why: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(why).font(.kit(.small)).fixedSize(horizontal: false, vertical: true)
            AISettingsButton(page: .connections) { Text("Open Settings") }.controlSize(.small)
        }
    }

    @ViewBuilder private var form: some View {
        TextField("What it shows, like hands planting tomatoes at dawn", text: $prompt, axis: .vertical).textFieldStyle(.kitBox).lineLimit(2...4).focused($typing)
        Stepper("\(seconds) seconds", value: $seconds, in: jobs.clips.lengths).font(.kit(.small)).controlSize(.small)
        let cost = jobs.clips.price(.init(prompt: prompt, seconds: seconds, shape: shape))
        Text(cost.map { "About \(JobDesk.money($0)) with \(jobs.clips.name), paid from your KIE credits. No sound: your voice goes on." } ?? "What it costs with \(jobs.clips.name) isn't known, so you are asked before it's made.")
            .font(.kit(.small)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
        Button(cost.map { "Make It for About \(JobDesk.money($0))" } ?? "Make It") {
            if model.makeClip(prompt, seconds: seconds, for: edit) { (prompt, open) = ("", false) }
        }
        .buttonStyle(.pillMain).focusable(false).disabled(prompt.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || nowhere != nil)
        if let nowhere { Text(nowhere).font(.kit(.small)).foregroundStyle(Kit.amber) }
    }

    private var shape: String { Self.shape(edit) }
    private var nowhere: String? { if case let .nowhere(why) = edit.coverPlace { return why } else { return nil } }

    /// As long as what it covers, in whole seconds.
    static func seconds(_ place: EditorModel.CoverPlace, _ all: ClosedRange<Int>) -> Int {
        let length: Double
        switch place {
        case let .swap(l): length = l.length
        case let .over(r, _): length = r.length
        case .nowhere: return min(max(5, all.lowerBound), all.upperBound)
        }
        return min(max(Int(length.rounded(.up)), all.lowerBound), all.upperBound)
    }

    static func shape(_ edit: EditorModel) -> String {
        let size = edit.frameSize == .zero ? edit.frame.size(camera: CGSize(width: max(edit.take.width, 1), height: max(edit.take.height, 1))) : edit.frameSize
        return KIE.Video.Shape.near(width: size.width, height: size.height).rawValue
    }
}

extension AppModel {
    /// Starts the job. The person saw what it costs and clicked. Returns whether it started.
    @discardableResult func makeClip(_ prompt: String, seconds: Int, for edit: EditorModel) -> Bool {
        let place: String
        switch edit.coverPlace {
        case let .nowhere(why): say(why); return false
        case let .swap(l): place = Self.over(l.start, l.end)
        case let .over(r, words): place = Self.over(r.start, r.end) + (words.isEmpty ? "" : ", where I say \u{201C}\(words.prefix(300))\u{201D}")
        }
        return startClip(Self.clipSentence(prompt, seconds: seconds, shape: MakeClip.shape(edit), place: place), edit)
    }

    /// A made clip again, in the same place. Its own job does it, so the old one goes. If that can't, a new job lays one over it.
    func makeAnother(_ layer: Layer, for edit: EditorModel) {
        guard let asset = layer.asset, let found = jobs.found(asset.job), let clip = found.job.clips?.first(where: { $0.file == asset.file }) else { return }
        guard layer.by == asset.job, found.job.state.isOver, found.job.skill == nil, !found.job.outside else {
            startClip(Self.clipSentence(clip.prompt, seconds: clip.seconds, shape: clip.shape, place: Self.over(layer.start, layer.end), another: true), edit)
            return
        }
        jobs.change(found.id, "Make another clip in place of \(asset.file), which is the layer \(layer.id), \(Self.over(layer.start, layer.end)). It shows the same: \(clip.prompt). Make it look different from the last one, \(clip.seconds) seconds, \(clip.shape), and keep every other layer as it is.")
        if let problem = jobs.problem {
            jobs.problem = nil
            say(problem)
        } else { say("Claude makes another one. You can follow it in Jobs") }
    }

    private static func over(_ a: Double, _ b: Double) -> String { String(format: "over %.1f to %.1f seconds in the recording", a, b) }

    static func clipSentence(_ prompt: String, seconds: Int, shape: String, place: String, another: Bool = false) -> String {
        "Make \(another ? "another" : "one") B-roll clip with AI: \(prompt.trimmingCharacters(in: .whitespacesAndNewlines))\n\nIt is \(seconds) seconds, \(shape). Lay it over this take as B-roll, \(place). I looked through my own footage already. Leave everything else in the take as it is."
    }

    @discardableResult private func startClip(_ sentence: String, _ edit: EditorModel) -> Bool {
        if let block = jobs.block { say(block.text); return false }
        do { try jobs.start(sentence, takes: [edit.take.movie]) } catch {
            say(error.localizedDescription)
            return false
        }
        say("Claude is making it. You can follow it in Jobs")
        return true
    }
}
