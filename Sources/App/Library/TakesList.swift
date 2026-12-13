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

    private enum Ask: Equatable { case newProject, projectFor([TakeItem]), renameProject(String), rename(TakeItem) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Flow(spacing: 6) {
                Menu {
                    Button(TakeLibrary.unsorted) { go(nil) }
                    ForEach(library.projects, id: \.self) { name in Button(name) { go(name) } }
                    Divider()
                    Button("New Project...") { ask(.newProject, "") }
                    if let name = library.current { Button("Rename Project...") { ask(.renameProject(name), name) } }
                } label: {
                    if fit < 0.8 { Text(library.shownName) } else { Label(library.shownName, systemImage: "folder") }
                }
                .howTo("Projects", library.current == nil ? "Unsorted: takes that aren't in a project. In Finder, it's the folder Inbox.ftc. Click to pick a project." : "Pick a project. New takes are saved in it.")
                Button { ask(.newProject, "") } label: { Image(systemName: "plus") }.howTo("Projects", "New project")
                Menu { projectMenu } label: { Image(systemName: "ellipsis") }
                    .menuIndicator(.hidden).fixedSize()
                    .howTo("Project menu").accessibilityLabel("More for this project")
                Menu { ImportMenu(model: model) } label: { Text("Import") }
                    .fixedSize().howTo("Import a video")
            }
            .contextMenu { projectMenu }
            .focusable(false)
            .controlSize(fit < 0.8 ? .small : .regular)
            .disabled(model.state != .idle)
            .padding([.horizontal, .top], 12)

            if !model.pickedTakes.isEmpty { pickedBar }
            ScrollView {
                VStack(spacing: 8) {
                    if model.state != .idle, model.over == nil { live }
                    ForEach(library.shown) { row($0) }
                    if library.shown.isEmpty, model.state == .idle {
                        Text("No takes in \(library.shownName) yet. Press R to record one. It shows up here, and you can click it to edit. Or drag a video in.")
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

    private var pickedBar: some View {
        Flow {
            Text("\(model.pickedTakes.count) selected").font(.system(size: 13, weight: .semibold)).fixedSize()
            Button("Select all") { model.pickAll() }.fixedSize().howTo("Select several takes", "Selects every take in this project.")
            Button { model.askTrash(model.pickedTakes) } label: { Image(systemName: "trash") }.howTo("Trash a take", "Moves the selected takes to the Trash. Asks first.")
            Menu { takeMenu(model.pickedTakes) } label: { Image(systemName: "ellipsis") }.menuIndicator(.hidden).fixedSize().howTo("Take menu").accessibilityLabel("More for the selected takes")
            Button { model.pickNone() } label: { Image(systemName: "xmark") }.howTo("Select several takes", "Selects none.").accessibilityLabel("Select none")
        }
        .controlSize(.small).focusable(false)
        .padding(.horizontal, 12)
    }

    /// Like in Finder: Cmd adds one, Shift adds everything up to it.
    private func click(_ take: TakeItem) {
        let keys = NSEvent.modifierFlags
        if keys.contains(.shift) || keys.contains(.command) { return model.pick(take, range: keys.contains(.shift)) }
        model.pickNone()
        model.openEditor(take)
    }

    private func go(_ project: String?) {
        model.pickNone()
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
        case .newProject, .projectFor, nil: return "New project"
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
            case let .projectFor(takes): model.move(takes, to: try library.addProject(text, open: false))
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
        let open = model.edit?.take.id == take.id, picked = model.picked.contains(take.id)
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
                .onTapGesture { click(take) }
            Text(facts(take)).font(.system(size: 12)).foregroundStyle(.secondary)
            Text((take.folder.path as NSString).abbreviatingWithTildeInPath)
                .font(.system(size: 11)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.head).help(take.movie.path)
            if let problem = model.takeProblems[take.name] {
                Text(problem).font(.system(size: 12)).foregroundStyle(.yellow)
            }
            status(take)
            if take.misfit == nil, !take.waiting.isEmpty {
                Button { model.startLineUp(take) } label: { Label("Waiting for camera file", systemImage: "sdcard") }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.yellow).focusable(false)
                    .howTo("Attach the camera file", "Its real picture is on your camera's card. Click to pick the file.")
            }
            if let host = model.waiting(for: take) {
                Button { model.attach(take.movie, to: host) } label: { Label("Attach to \(host.title)", systemImage: "paperclip") }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(.yellow).focusable(false).lineLimit(2)
                    .howTo("Attach the camera file", "Makes this the picture of the take you filmed it with. It isn't copied again.")
            }
            footage(take)
            Flow {
                Button("Reveal in Finder") { model.reveal(take) }.help("Shows the video file in Finder.")
                Button { model.askTrash(model.withPicked(take)) } label: { Image(systemName: "trash") }.howTo("Trash a take", picked ? "Moves the selected takes to the Trash. Asks first." : "Moves this take and its edits to the Trash. Asks first.")
                Menu { takeMenu(model.withPicked(take)) } label: { Image(systemName: "ellipsis") }
                    .menuIndicator(.hidden).fixedSize()
                    .howTo("Take menu").accessibilityLabel("More for this take")
            }
            .controlSize(.small).focusable(false)
        }
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(picked ? Color.accentColor.opacity(0.35) : Color.control, in: RoundedRectangle(cornerRadius: 8))
        .accessibilityAddTraits(picked ? .isSelected : [])
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(open || picked ? Color.accentColor : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture { click(take) }
        .howTo("Open a take", "Click to play and edit. Cmd-click to select several. Right-click for more.")
        .contextMenu { takeMenu(model.withPicked(take)) }
        .onDrag {
            let item = NSItemProvider()
            item.registerDataRepresentation(forTypeIdentifier: Self.dragged, visibility: .ownProcess) { $0(Data(take.movie.path.utf8), nil); return nil }
            return item
        }
        .modifier(CameraDrop(on: !take.waiting.isEmpty) { model.attach($0, to: take) })
    }

    static let dragged = "local.recorder.take"

    /// A video, or an imported take, dropped on a take that's waiting for one.
    private struct CameraDrop: ViewModifier {
        let on: Bool
        let use: (URL) -> Void
        @State private var over = false

        func body(content: Content) -> some View {
            if on {
                content
                    .overlay { if over { RoundedRectangle(cornerRadius: 8).stroke(.yellow, lineWidth: 3).allowsHitTesting(false) } }
                    .onDrop(of: [TakesList.dragged, "public.file-url"], isTargeted: $over) { items in
                        guard let item = items.first else { return false }
                        if item.hasItemConformingToTypeIdentifier(TakesList.dragged) {
                            _ = item.loadDataRepresentation(forTypeIdentifier: TakesList.dragged) { data, _ in
                                if let path = data.map({ String(decoding: $0, as: UTF8.self) }) { Task { @MainActor in use(URL(fileURLWithPath: path)) } }
                            }
                        } else {
                            _ = item.loadObject(ofClass: URL.self) { url, _ in if let url { Task { @MainActor in use(url) } } }
                        }
                        return true
                    }
            } else {
                content
            }
        }
    }

    /// For one take, or for all that are selected.
    @ViewBuilder private func takeMenu(_ takes: [TakeItem]) -> some View {
        let many = takes.count > 1
        if let take = takes.first, !many {
            Button("Edit") { model.openEditor(take) }
            Button("Rename...") { ask(.rename(take), take.title) }
            if let edit = model.edit, edit.take.id == take.id { PictureMenu(model: model, edit: edit) } else {
                Button("Flip Picture") { model.flip(take) }.help(HelpCatalog.tip("Flip the picture"))
                Button("Replace Picture with Camera File...") { model.startLineUp(take) }.help(HelpCatalog.tip("Replace the picture"))
                Button("Add Second Camera...") { model.startLineUp(take, second: true) }.help(HelpCatalog.tip("Second camera"))
            }
            if !take.waiting.isEmpty { Button("Stop Waiting for a Camera File") { model.stopWaiting(take) }.help("Keeps the picture it has.") }
            Divider()
        }
        Button("Reveal in Finder") { model.reveal(takes) }
        Button(many ? "Copy Paths" : "Copy Path") { AppModel.copy(takes.map(\.movie.path).joined(separator: "\n")) }
        if let take = takes.first, !many { ExportsMenu(model: model, take: take) }
        Divider()
        Button(many ? "Save \(takes.count) Videos to Media..." : "Save to Media...") { model.saveToMedia(takes) }.help(HelpCatalog.tip("Save to Media"))
        if model.hasFootage { Button("Send to Footage") { model.sendToFootage(takes) }.disabled(takes.allSatisfy { model.isInFootage($0.name) }) }
        Menu("Move to Project") {
            Button(TakeLibrary.unsorted) { model.move(takes, to: nil) }.disabled(takes.allSatisfy { $0.project == nil })
            ForEach(library.projects, id: \.self) { name in
                Button(name) { model.move(takes, to: name) }.disabled(takes.allSatisfy { $0.project == name })
            }
            Divider()
            Button("New Project...") { ask(.projectFor(takes), "") }
        }
        .disabled(model.state != .idle)
        Divider()
        if let take = takes.first, !many { Button(model.picked.contains(take.id) ? "Unselect" : "Select") { model.pick(take) } }
        Button("Select All") { model.pickAll() }
        Divider()
        Button(many ? "Move \(takes.count) Takes to Trash..." : "Move to Trash...") { model.askTrash(takes) }
            .help("With their edits. You can get them back from the Trash.")
    }

    @ViewBuilder private var projectMenu: some View {
        let name = library.current
        ImportMenu(model: model)
        Divider()
        Button("Reveal in Finder") { model.revealProject(name) }
        Button("Save All Videos to Media...") { model.saveToMedia(library.shown) }.disabled(library.shown.isEmpty)
        if model.hasFootage { Button("Send Project to Footage") { model.sendToFootage(library.shown) }.disabled(library.shown.isEmpty) }
        Menu("Move All Takes to") {
            Button(TakeLibrary.unsorted) { model.move(library.shown, to: nil) }.disabled(name == nil)
            ForEach(library.projects, id: \.self) { other in Button(other) { model.move(library.shown, to: other) }.disabled(other == name) }
            Divider()
            Button("New Project...") { ask(.projectFor(library.shown), "") }
        }
        .disabled(library.shown.isEmpty)
        Divider()
        Button("New Project...") { ask(.newProject, "") }
        if let name {
            Button("Rename Project...") { ask(.renameProject(name), name) }
            Divider()
            Button("Move Project to Trash...") { model.askTrash(project: name) }
        }
    }

    @ViewBuilder private func footage(_ take: TakeItem) -> some View {
        switch model.footageStatus[take.name] {
        case .waiting?, .running?:
            HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Sending to Footage") }.font(.system(size: 12)).foregroundStyle(.secondary)
        case let .failed(why)?:
            Text("Not sent to Footage: \(why)").font(.system(size: 12)).foregroundStyle(.red).lineLimit(6).help(why)
        default:
            if model.isInFootage(take.name) {
                Label("In Footage", systemImage: "film.stack").font(.system(size: 12)).foregroundStyle(.secondary).howTo("Send to Footage", "Footage has a copy of this take.")
            }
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

/// Sends the open take to Footage, or says it's there.
struct FootageButton: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: TakeLibrary
    let take: TakeItem

    var body: some View {
        let status = model.footageStatus[take.name]
        if model.hasFootage {
            if status == .waiting || status == .running {
                HStack(spacing: 6) { ProgressView().controlSize(.mini); Text("Sending").fixedSize() }.foregroundStyle(.secondary)
            } else if model.isInFootage(take.name) {
                Label("In Footage", systemImage: "film.stack").fixedSize().foregroundStyle(.secondary).howTo("Send to Footage", "Footage has a copy of this take.")
            } else {
                Button { model.sendToFootage([take]) } label: { Label("Send to Footage", systemImage: "film.stack").fixedSize() }
                    .focusable(false).howTo("Send to Footage")
            }
        }
    }
}
