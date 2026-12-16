import Ideas
import SwiftUI

/// The first thing to see: what needs you, what is being worked on, and what came in. A strip with nothing in it isn't there.
struct HomeView: View {
    @ObservedObject var content: ContentModel
    @ObservedObject var library: TakeLibrary
    let actions: ContentActions
    var name = Home.firstName()
    /// For pictures of the screen.
    var now: Date?
    @State private var ask = ""
    @State private var skill: Skill?
    @Environment(\.fit) private var fit

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(alignment: .leading, spacing: Kit.gap) {
                    TimelineView(.everyMinute) { hero(now ?? $0.date) }.padding(.leading, 20).padding(.top, 34 * fit)
                    ContentProblem(content: content).frame(maxWidth: 720).padding(.leading, 20)
                    Spacer(minLength: 20)
                    if let jobs = content.jobs, !jobs.working.isEmpty { WorkingNow(jobs: jobs) }
                    strips(geo.size.width)
                }
                .frame(minHeight: geo.size.height)
            }
            .scrollIndicators(.never)
        }
        .onAppear { content.follow() }
    }

    private func hero(_ now: Date) -> some View {
        let size = 54 * max(fit, 0.62)
        let line = Home.line(needsYou: content.jobs?.working.filter(\.needsYou).count ?? 0, toReview: content.jobs?.toReview.count ?? 0,
                             uncutToday: Home.uncutToday(library.takes, now: now), ideas: content.waiting.count)
        return VStack(alignment: .leading, spacing: 0) {
            KitLabel(now.formatted(.dateTime.weekday(.wide).month(.wide).day().locale(Locale(identifier: "en_US"))))
            Text(Home.greeting(now, name: name)).font(.system(size: size, weight: .light)).tracking(-0.025 * size).lineLimit(1).minimumScaleFactor(0.6)
                .accessibilityAddTraits(.isHeader).padding(.top, 10)
            if let line { Text(line).font(.system(size: 15.5, weight: .medium)).padding(.top, 6) }
            if content.starter != nil { box.padding(.top, 22); tries.padding(.top, 12) }
        }
    }

    // MARK: Asking

    private var box: some View {
        VStack(alignment: .leading, spacing: 14) {
            TextField("", text: $ask, prompt: Text("What should Claude make?").foregroundStyle(Kit.quiet), axis: .vertical)
                .textFieldStyle(.plain).font(.system(size: 18)).lineLimit(1...4).onSubmit(send).accessibilityLabel("What should Claude make?")
            HStack(spacing: 8) {
                if !content.skills.isEmpty {
                    PillMenu {
                        Button("Claude picks the skill") { skill = nil }
                        Divider()
                        ForEach(content.skills) { s in Button(s.name) { skill = s } }
                    } face: { Text(skill?.name ?? "Claude picks the skill") }
                        .fixedSize().help("The skill Claude works with.")
                }
                Spacer(minLength: 0)
                Button(action: send) {
                    Image(systemName: "arrow.up").font(.system(size: 14, weight: .bold)).foregroundStyle(Color(hex: 0x1a5d86)).frame(width: 32, height: 32).background(.white.opacity(0.9), in: Circle())
                }
                .buttonStyle(.plain).disabled(words.isEmpty).opacity(words.isEmpty ? 0.5 : 1).help("Starts a job with this.").accessibilityLabel("Start")
            }
        }
        .padding(.horizontal, 20).padding(.top, 18).padding(.bottom, 14)
        .frame(maxWidth: 720).glass()
    }

    private var words: String { ask.trimmingCharacters(in: .whitespacesAndNewlines) }

    private func send() {
        guard !words.isEmpty, content.start(.init(sentence: words, skill: skill)) else { return }
        ask = ""
        skill = nil
    }

    private var tries: some View {
        Flow(spacing: 8, line: 8) {
            if content.library != nil {
                Button("Find every clip where I talk about...") { ask = "Find every clip where I talk about " }.background(shade, in: Capsule())
                Button("What have I not used yet?") { ask = "What have I not used yet?" }.background(shade, in: Capsule())
            }
            if !content.waiting.isEmpty { Button("Start a script from an idea") { actions.go(.ideas) }.background(shade, in: Capsule()) }
        }
        .buttonStyle(.pill)
    }

    /// These lie on the wallpaper itself, which can be bright.
    private var shade: Color { Color(hex: 0x0c2238, opacity: 0.34) }

    // MARK: Strips

    @ViewBuilder private func strips(_ width: Double) -> some View {
        let review = content.jobs?.toReview ?? [], new = content.library?.newest ?? [], ideas = content.waiting
        let shares: [Double] = [review.isEmpty ? 0 : 1.15, new.isEmpty ? 0 : 1.5, ideas.isEmpty ? 0 : 1.05], count = shares.filter { $0 > 0 }.count
        // One over the other when they would be too thin to read. Alone, one isn't the whole width.
        let stacked = width < 260 * Double(count) + 120, room = width - Kit.gap * Double(max(0, count - 1)), total = max(shares.reduce(0, +), 2.4)
        let layout = stacked ? AnyLayout(VStackLayout(spacing: Kit.gap)) : AnyLayout(HStackLayout(alignment: .bottom, spacing: Kit.gap))
        let w = shares.map { stacked ? nil : CGFloat(room * $0 / total) }
        layout {
            if let jobs = content.jobs, !review.isEmpty { strip(w[0]) { ReviewStrip(jobs: jobs) } }
            if let feed = content.library, !new.isEmpty { strip(w[1]) { NewStrip(feed: feed, now: now ?? Date()) } }
            if !ideas.isEmpty { strip(w[2]) { IdeasStrip(ideas: ideas) { content.open = $0.id; actions.go(.ideas) } all: { actions.go(.ideas) } } }
        }
    }

    private func strip(_ width: CGFloat?, @ViewBuilder _ inside: () -> some View) -> some View {
        inside().padding(.horizontal, 16).padding(.top, 14).padding(.bottom, 16)
            .frame(width: width, height: 280, alignment: .topLeading).frame(maxWidth: width == nil ? .infinity : nil, alignment: .topLeading)
            .clipped().readingGlass()
    }
}

private struct WorkingNow: View {
    let jobs: JobsFeed

    var body: some View {
        let all = jobs.working
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 3) {
                Text("Working now").font(.system(size: 13.5, weight: .semibold))
                KitLabel(all.count == 1 ? "1 job" : "\(all.count) jobs")
            }
            ForEach(all.prefix(2)) { job in
                Button { jobs.open(job.id) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(job.doing ?? job.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        if let done = job.progress {
                            Capsule().fill(.white.opacity(0.2)).frame(height: 3).overlay(alignment: .leading) { GeometryReader { Capsule().fill(.white).frame(width: $0.size.width * min(1, max(0, done))) } }
                        }
                    }
                    .frame(maxWidth: 230, alignment: .leading).contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(job.title)
                if job.needsYou { CornerPill("Needs you") } else if let started = job.started {
                    TimelineView(.periodic(from: started, by: 1)) { Text(Home.time(max(0, $0.date.timeIntervalSince(started)))).font(.kit(.label)).monospacedDigit().foregroundStyle(.quiet) }
                }
                Button { jobs.stop(job.id) } label: { RoundedRectangle(cornerRadius: 2).fill(.white).frame(width: 9, height: 9).frame(width: 26, height: 26).background(Kit.stop, in: Circle()) }
                    .buttonStyle(.plain).help("Stops this job. What it made so far is kept.").accessibilityLabel("Stop \(job.title)")
            }
            if all.count > 2 { Text("and \(all.count - 2) more").font(.kit(.small)).foregroundStyle(.quiet) }
        }
        .padding(.horizontal, 16).padding(.vertical, 12).readingGlass(20)
    }
}

private struct ReviewStrip: View {
    let jobs: JobsFeed

    var body: some View {
        let all = jobs.toReview
        VStack(alignment: .leading, spacing: 12) {
            PartTitle(text: "To review", count: "\(all.count)")
            HStack(alignment: .top, spacing: 10) {
                ForEach(all.prefix(2)) { r in
                    Button { jobs.open(r.id) } label: { Tile(file: r.picture, width: 118, height: 210, top: r.version.map { "Version \($0)" }, bottom: r.seconds.map(Home.time)) }
                        .buttonStyle(.plain).help(r.title).accessibilityLabel("Review \(r.title)")
                }
                if let first = all.first {
                    VStack(alignment: .leading, spacing: 12) {
                        Text(first.note ?? first.title).font(.kit(.small)).lineLimit(7)
                        Button("Review") { jobs.open(first.id) }.buttonStyle(.pill(on: true))
                    }
                    .padding(.top, 4)
                }
            }
        }
    }
}

private struct NewStrip: View {
    let feed: LibraryFeed, now: Date

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            PartTitle(text: "New in the library", count: feed.since.map { Home.since($0, now: now) })
            GeometryReader { geo in
                let wide: Double = max(40, (Double(geo.size.width) - 20) / 3)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(wide), spacing: 10), count: 3), spacing: 10) {
                    ForEach(feed.newest.prefix(6)) { clip in
                        Button { feed.open(clip.id) } label: {
                            VStack(alignment: .leading, spacing: 5) {
                                Tile(file: clip.picture, width: wide, height: min(wide * 0.5625, 82), bottom: clip.seconds.map(Home.time))
                                Text(clip.title).font(.system(size: 11.5)).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain).help(clip.title)
                    }
                }
            }
        }
    }
}

private struct IdeasStrip: View {
    let ideas: [Idea]
    let open: (Idea) -> Void, all: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Button(action: all) { PartTitle(text: "Ideas waiting", count: "\(ideas.count)") }.buttonStyle(.plain).help("Opens Ideas.").padding(.bottom, 5)
            ForEach(ideas.prefix(5)) { idea in
                Button { open(idea) } label: {
                    HStack(spacing: 10) {
                        Text(idea.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                        Spacer(minLength: 0)
                        Text(idea.tag).font(.system(size: 11)).foregroundStyle(.quiet).fixedSize()
                    }
                    .padding(.horizontal, 10).frame(height: 35)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 13, style: .continuous).strokeBorder(.white.opacity(0.14)))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).help(idea.title)
            }
        }
    }
}

extension Idea {
    /// What there is to it, in two words.
    var tag: String {
        if hasScript { return "Script ready" }
        if let n = linked[.clips]?.count { return n == 1 ? "1 clip linked" : "\(n) clips linked" }
        if let n = linked[.takes]?.count { return n == 1 ? "1 take linked" : "\(n) takes linked" }
        return addedBy.map { "From \($0)" } ?? "Idea"
    }

    /// The line under its title.
    func about(_ now: Date = Date()) -> String {
        if hasScript { return "Script ready" }
        func n(_ kind: Link, _ one: String) -> String? { linked[kind].map { "\($0.count) \(one)\($0.count == 1 ? "" : "s")" } }
        let has = [n(.clips, "clip"), n(.takes, "take")].compactMap { $0 }
        if !has.isEmpty { return has.joined(separator: " and ") + " linked" }
        if let addedBy { return "Added by \(addedBy), \(Home.day(added, now: now))" }
        return thought.isEmpty ? "Only a title" : "Only the thought"
    }
}
