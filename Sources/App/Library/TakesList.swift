import Document
import Editing
import SwiftUI

struct TakesList: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: TakeLibrary
    @Environment(\.fit) private var fit
    @State private var asking: Ask?
    @State private var text = ""
    /// The project to go to, after being asked about unused parts in this one.
    @State private var leaving: Destination?

    private struct Destination { let project: String?, unused: [TakeItem] }

    private enum Ask: Equatable { case newProject, renameProject(String), rename(TakeItem) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                Menu {
                    Button(TakeLibrary.inbox) { go(nil) }
                    ForEach(library.projects, id: \.self) { name in Button(name) { go(name) } }
                    Divider()
                    Button("New Project...") { ask(.newProject, "") }
                    if let name = library.current { Button("Rename Project...") { ask(.renameProject(name), name) } }
                } label: {
                    if fit < 0.8 { Text(library.current ?? TakeLibrary.inbox) } else { Label(library.current ?? TakeLibrary.inbox, systemImage: "folder") }
                }
                .howTo("Projects", "Pick a project. New takes are saved in it.")
                Button { ask(.newProject, "") } label: { Image(systemName: "plus") }.howTo("Projects", "New project")
            }
            .focusable(false)
            .controlSize(fit < 0.8 ? .small : .regular)
            .disabled(model.state != .idle)
            .padding([.horizontal, .top], 12)

            ScrollView {
                VStack(spacing: 8) {
                    if model.state != .idle { live }
                    ForEach(library.shown) { row($0) }
                    if library.shown.isEmpty, model.state == .idle {
                        Text("No takes in \(library.current ?? TakeLibrary.inbox) yet. Press R to record one. It shows up here, and you can click it to edit.")
                            .font(.callout).foregroundStyle(.secondary).padding(.top, 8)
                    }
                }
                .padding(.horizontal, 10)
            }
            Footer(clock: model.clock, used: sizeText(library.bytes)).font(.system(size: 12)).foregroundStyle(.secondary).padding([.horizontal, .bottom], 12)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.panel)
        .alert(question, isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } })) {
            TextField("Name", text: $text)
            Button("Save") { answer() }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog(
            "Clean up unused parts before you go?",
            isPresented: Binding(get: { leaving != nil }, set: { if !$0 { leaving = nil } }), presenting: leaving
        ) { to in
            Button("Move to Trash", role: .destructive) { model.cleanUp(to.unused); library.current = to.project }
            Button("Keep Them") { library.current = to.project }
            Button("Cancel", role: .cancel) {}
        } message: { to in
            Text("\(to.unused.count) \(to.unused.count == 1 ? "part" : "parts") you deleted or undid, \(sizeText(to.unused.reduce(0) { $0 + $1.bytes })). Nothing uses them.")
        }
    }

    private func go(_ project: String?) {
        let unused = library.unusedInProject()
        if unused.isEmpty || project == library.current { library.current = project } else { leaving = .init(project: project, unused: unused) }
    }

    private struct Footer: View {
        @ObservedObject var clock: ClockModel
        let used: String

        var body: some View { Text("\(used) here" + (clock.freeSpace.map { "   \(sizeText($0)) free" } ?? "")) }
    }

    private struct LiveTime: View {
        @ObservedObject var clock: ClockModel

        var body: some View { SteadyText(text: clockText(clock.time), widest: clockText(0)).monospacedDigit() }
    }

    private var question: String {
        switch asking {
        case .newProject, nil: return "New project"
        case .renameProject: return "Rename project"
        case .rename: return "Rename take"
        }
    }

    private func ask(_ what: Ask, _ start: String) {
        text = start
        asking = what
    }

    private func answer() {
        guard let asking else { return }
        model.attempt {
            switch asking {
            case .newProject: try library.addProject(text)
            case let .renameProject(name): try model.renameProject(name, to: text)
            case let .rename(take): try model.rename(take, to: text)
            }
        }
    }

    private var live: some View {
        HStack(spacing: 8) {
            Circle().fill(model.state == .paused ? Color.yellow : .red).frame(width: 12, height: 12)
            Text(model.state == .paused ? "Paused" : model.state == .finishing ? "Saving" : "Recording")
            Spacer()
            LiveTime(clock: model.clock)
        }
        .font(.system(size: 14, weight: .semibold))
        .padding(12)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 8))
    }

    private func row(_ take: TakeItem) -> some View {
        let open = model.edit?.take.id == take.id
        return VStack(alignment: .leading, spacing: 5) {
            ZStack {
                Color.black
                if let picture = library.pictures[take.id] { Image(nsImage: picture).resizable().scaledToFit() }
            }
            .frame(height: 112 * fit)
            .overlay(alignment: .bottomTrailing) {
                Text(clockText(take.length)).font(.system(size: 12, weight: .bold)).monospacedDigit()
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4)).padding(5)
            }
            .clipShape(RoundedRectangle(cornerRadius: 5))
            Text(take.title).font(.system(size: 14, weight: .semibold)).lineLimit(2).help(take.title)
                .onTapGesture(count: 2) { ask(.rename(take), take.title) }
                .onTapGesture { model.openEditor(take) }
            Text(facts(take)).font(.system(size: 12)).foregroundStyle(.secondary)
            Text((take.folder.path as NSString).abbreviatingWithTildeInPath)
                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head).help(take.movie.path)
            if let problem = model.takeProblems[take.name] {
                Text(problem).font(.system(size: 12)).foregroundStyle(.yellow)
            }
            status(take)
            Flow {
                Button("Reveal in Finder") { model.reveal(take) }.help("Shows the video file in Finder.")
                Button { model.trash(take) } label: { Image(systemName: "trash") }.howTo("Trash a take", "Moves this take and its edits to the Trash.")
            }
            .controlSize(.small).focusable(false)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(open ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture { model.openEditor(take) }
        .howTo("Open a take", "Click to play and edit. Right-click for more.")
        .contextMenu {
            Button("Edit") { model.openEditor(take) }
            Button("Rename...") { ask(.rename(take), take.title) }
            Menu("Move to Project") {
                Button(TakeLibrary.inbox) { model.move(take, to: nil) }.disabled(take.project == nil)
                ForEach(library.projects, id: \.self) { name in
                    Button(name) { model.move(take, to: name) }.disabled(take.project == name)
                }
            }
            Divider()
            Button("Reveal in Finder") { model.reveal(take) }
            Button("Copy Path") {
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(take.movie.path, forType: .string)
            }
            Divider()
            Button("Move to Trash") { model.trash(take) }.help("The take and its edits. You can get them back from the Trash.")
        }
    }

    private func facts(_ take: TakeItem) -> String {
        var out = [sizeText(take.bytes)]
        if take.width > 0 { out.append("\(take.width)x\(take.height)") }
        if take.cuts > 0 { out.append("\(take.cuts) \(take.cuts == 1 ? "cut" : "cuts")") }
        if take.stars > 0 { out.append("\(take.stars) \(take.stars == 1 ? "star" : "stars")") }
        return out.joined(separator: "   ")
    }

    @ViewBuilder private func status(_ take: TakeItem) -> some View {
        switch model.takeStatus[take.name] {
        case nil: EmptyView()
        case .waiting, .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text((model.takeAfter[take.name] ?? .nothing).busy)
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
        case .saved:
            Label((model.takeAfter[take.name] ?? .nothing).done, systemImage: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(.green)
        case .local:
            Label("Saved on this Mac", systemImage: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(.green)
        case let .failed(why):
            Text(why).font(.system(size: 12)).foregroundStyle(.red).lineLimit(8).help(why)
        }
    }
}
