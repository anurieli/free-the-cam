import Ideas
import SwiftUI

/// What Claude knows how to do, from the skills folder.
struct SkillsView: View {
    @ObservedObject var content: ContentModel
    let actions: ContentActions
    var now: Date?
    @State private var search = ""
    @State private var open: String?
    @State private var byDate = false
    @State private var all = false

    static func found(_ skills: [Skill], _ search: String, byDate: Bool) -> [(group: String?, skills: [Skill])] {
        let words = search.split(separator: " "), shown = skills.filter { s in words.allSatisfy { w in [s.name, s.id, s.description].contains { $0.localizedCaseInsensitiveContains(w) } } }
        return Dictionary(grouping: shown, by: \.group).map { (group: $0, skills: byDate ? $1.sorted { $0.changed > $1.changed } : $1) }.sorted { ($0.group ?? "") < ($1.group ?? "") }
    }

    private var skill: Skill? { content.skills.first { $0.file.path == open } ?? content.skills.first }

    var body: some View {
        let groups = Self.found(content.skills, search, byDate: byDate)
        VStack(alignment: .leading, spacing: Kit.gap) {
            RoomHead(line: "What Claude knows how to do with your videos", title: "Skills") {
                HStack(spacing: 10) {
                    SearchField(prompt: "Search skills", text: $search)
                    PillMenu { Button("By name") { byDate = false }; Button("Last changed first") { byDate = true } } face: { Text(byDate ? "Last changed first" : "By name") }.fixedSize()
                }
                .padding(.top, 12)
            }
            ContentProblem(content: content)
            GeometryReader { geo in
                HStack(alignment: .top, spacing: Kit.gap) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(groups, id: \.group) { g in
                                if let name = g.group { Text(name).font(.kit(.row)).padding(.horizontal, 12).padding(.vertical, 5).readingGlass(13).padding(.top, 6).accessibilityAddTraits(.isHeader) }
                                LazyVGrid(columns: [GridItem(.adaptive(minimum: 190), spacing: 10)], spacing: 10) { ForEach(g.skills, id: \.file) { card($0) } }
                            }
                            if groups.isEmpty { Text("No skill has those words.").font(.kit(.body)).padding(14).readingGlass(16) }
                        }
                    }
                    .scrollIndicators(.never)
                    if let skill { page(skill).frame(width: min(400, geo.size.width * 0.4)).frame(maxHeight: .infinity) }
                }
            }
        }
        .onAppear { content.follow() }
        .onChange(of: open) { _, _ in all = false }
    }

    private func card(_ s: Skill) -> some View {
        let on = s.file == skill?.file
        return Button { open = s.file.path } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(s.name).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Text(s.about).font(.kit(.small)).foregroundStyle(.quiet).lineLimit(2).multilineTextAlignment(.leading)
                Spacer(minLength: 4)
                Text(s.lessons.isEmpty ? "Changed \(Home.day(s.changed, now: now ?? Date()))" : s.lessons.count == 1 ? "1 lesson" : "\(s.lessons.count) lessons").font(.system(size: 11.5)).foregroundStyle(.quiet)
            }
            .padding(.horizontal, 15).padding(.vertical, 12).frame(maxWidth: .infinity, minHeight: 108, maxHeight: 108, alignment: .topLeading)
            .readingGlass(16, on: on).contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }

    private func page(_ s: Skill) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text(s.name).font(.system(size: 30, weight: .light)).tracking(-0.6).fixedSize(horizontal: false, vertical: true)
                Text(s.description).font(.kit(.small)).lineSpacing(3).foregroundStyle(.quiet).textSelection(.enabled).padding(.top, 6)
                Flow(spacing: 8, line: 8) {
                    if content.starter != nil { Button("Use it") { if content.start(.init(sentence: "Use the skill \(s.name)", skill: s)) { actions.say(Home.started) } }.buttonStyle(.mainPill).help("Starts a job with this skill. Claude asks you what it needs.") }
                    Button("Edit") { NSWorkspace.shared.open(s.file) }.buttonStyle(.pill).help("Opens the skill's file in your editor.")
                    Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([s.file]) }.buttonStyle(.pill)
                }
                .padding(.top, 14)
                if !s.lessons.isEmpty {
                    PartTitle(text: "Lessons from your notes", count: "\(s.lessons.count)").padding(.top, 22).padding(.bottom, 4)
                    ForEach(Array(s.lessons.prefix(all ? .max : 8).enumerated()), id: \.offset) { _, l in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(l.text).font(.kit(.body)).lineSpacing(3).lineLimit(all ? nil : 4).textSelection(.enabled)
                            if let d = l.date { Text(Home.day(d, now: now ?? Date()).capitalizedFirst).font(.system(size: 11.5)).foregroundStyle(.quiet) }
                        }
                        .padding(.vertical, 10).frame(maxWidth: .infinity, alignment: .leading)
                        .overlay(alignment: .bottom) { Rectangle().fill(.white.opacity(0.13)).frame(height: 1) }
                    }
                    if !all, s.lessons.count > 8 || s.lessons.contains(where: { $0.text.count > 160 }) { Button("Show all") { all = true }.buttonStyle(.pill).padding(.top, 10) }
                }
                // Only jobs that really ran.
                if let jobs = content.jobs, case let past = jobs.last(skill: s.id), !past.isEmpty {
                    PartTitle(text: "Last jobs").padding(.top, 18).padding(.bottom, 4)
                    ForEach(past.prefix(5)) { j in
                        Button { jobs.open(j.id) } label: { HStack { Text(j.title).lineLimit(1); Spacer(minLength: 8); Text(Home.day(j.date, now: now ?? Date()).capitalizedFirst).foregroundStyle(.quiet) }.font(.kit(.small)).padding(.vertical, 6).contentShape(Rectangle()) }.buttonStyle(.plain)
                    }
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 22).frame(maxWidth: .infinity, alignment: .leading)
        }
        .scrollIndicators(.never).readingGlass()
        .id(s.file)
    }
}

/// Looks for a finished video, from the styles folder.
struct StylesView: View {
    @ObservedObject var content: ContentModel
    let actions: ContentActions
    var now: Date?

    var body: some View {
        VStack(alignment: .leading, spacing: Kit.gap) {
            RoomHead(line: "Looks taken from videos you liked", title: "Styles") {}
            ContentProblem(content: content)
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 340), spacing: Kit.gap)], spacing: Kit.gap) { ForEach(content.styles) { card($0) } }
            }
            .scrollIndicators(.never)
        }
        .onAppear { content.follow() }
    }

    private func card(_ s: Style) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(s.name).font(.system(size: 30, weight: .light)).tracking(-0.6).lineLimit(2).fixedSize(horizontal: false, vertical: true)
            Text(s.about).font(.system(size: 13.5)).lineSpacing(5).lineLimit(5).padding(.top, 12)
            Text(Self.from(s, now ?? Date())).font(.kit(.small)).foregroundStyle(.quiet).lineLimit(2).padding(.top, 16)
            Spacer(minLength: 18)
            // Always one row, so the cards stay even.
            HStack(spacing: 8) {
                if content.starter != nil { Button("Use this style") { if content.start(.init(sentence: "Make an edit in the style \(s.name)", style: s)) { actions.say(Home.started) } }.buttonStyle(.mainPill).help("Starts an edit in this style. Claude asks you which take.") }
                Button("Open") { NSWorkspace.shared.open(s.file) }.buttonStyle(.pill).help("Opens the style's file.")
                if let url = s.source.flatMap(WebLink.url) { Button("Watch") { NSWorkspace.shared.open(url) }.buttonStyle(.pill).help("Opens the video it came from: \(url.absoluteString)") }
            }
            .fixedSize()
        }
        .padding(.horizontal, 26).padding(.vertical, 24).frame(maxWidth: .infinity, minHeight: 280, alignment: .topLeading).readingGlass()
    }

    static func from(_ s: Style, _ now: Date) -> String {
        let day = Home.day(s.date, now: now)
        guard let source = s.source else { return "Added \(day)" }
        return "From \(WebLink.url(source).map(WebLink.label) ?? source), \(day)"
    }
}
