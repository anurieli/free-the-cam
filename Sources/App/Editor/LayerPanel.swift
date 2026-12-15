import Document
import Editing
import Render
import SwiftUI

/// What the panel beside the words shows. One thing at a time.
enum Inspector: Equatable { case layers }

struct InspectorPanel: View {
    @ObservedObject var edit: EditorModel

    var body: some View {
        Group {
            switch edit.inspector {
            case .layers?: LayerPanel(edit: edit)
            case nil: EmptyView()
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .buttonStyle(.pill)
        .glass()
    }
}

extension EditorModel {
    var showsInspector: Bool { inspector == .layers && timeline.layers?.contains { $0.isUsable } == true && !original }
}

/// The words, and the panel beside them. In a narrow window the panel takes their place while something is selected.
struct WithInspector<Content: View>: View {
    @ObservedObject var edit: EditorModel
    let gap: Double
    @ViewBuilder let content: Content

    var body: some View {
        GeometryReader { geo in
            let wide = geo.size.width >= 560, side = min(340, geo.size.width * 0.44)
            HStack(spacing: gap) {
                if wide || !edit.showsInspector || edit.selectedLayer == nil { content }
                if edit.showsInspector, wide { InspectorPanel(edit: edit).frame(width: side) } else if edit.showsInspector, edit.selectedLayer != nil { InspectorPanel(edit: edit) }
            }
        }
    }
}

/// The selected layer's settings, and what each job added.
struct LayerPanel: View {
    @ObservedObject var edit: EditorModel

    var body: some View {
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 12) {
                if let l = edit.selectedLayer, l.kind != nil {
                    LayerSettings(edit: edit, layer: l).id(l.id)
                } else {
                    HStack {
                        Text("Layers").font(.kit(.title))
                        Spacer()
                        Button { edit.inspector = nil } label: { Image(systemName: "xmark") }.buttonStyle(.round(22)).focusable(false).help("Closes this panel. Click a layer to open it again.").accessibilityLabel("Close")
                    }
                    Text("Click one in the words, under the timeline or on the picture to change it.").font(.kit(.small)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
                }
                KitLine()
                ForEach(LayerOwner.all(edit.timeline)) { owner in LayerCounts(edit: edit, owner: owner) }
            }
        }
        .howTo("Layers")
    }
}

/// Who added layers. A job's id means nothing to a person, so jobs are counted.
struct LayerOwner: Identifiable {
    let id: String, name: String, layers: [Layer]
    var isYou: Bool { id == Layer.you }

    static func all(_ t: Timeline) -> [LayerOwner] {
        let owners = t.layerOwners, jobs = owners.filter { $0.by != Layer.you }.map(\.by)
        return owners.compactMap { o in
            let known = o.layers.filter(\.isUsable).filter { $0.kind != nil }
            guard !known.isEmpty else { return nil }
            let name = o.by == Layer.you ? "Added by you" : jobs.count == 1 ? "Added by Claude" : "Added by Claude, job \((jobs.firstIndex(of: o.by) ?? 0) + 1)"
            return .init(id: o.by, name: name, layers: known)
        }
    }
}

private struct OwnerHeader: View {
    let owner: LayerOwner
    var body: some View {
        HStack(spacing: 8) { Text(owner.name).font(.kit(.row)); CountPill(owner.layers.count) }.help(owner.isYou ? "Copies you made." : "Job \(owner.id)")
    }
}

private struct TakeBack: View {
    let edit: EditorModel, owner: LayerOwner
    var body: some View {
        Button(owner.layers.count == 1 ? "Take back this one" : "Take back all \(owner.layers.count)") { edit.takeBack(job: owner.id) }.focusable(false)
            .howTo("Layers", owner.isYou ? "Removes the copies you made. Undo brings them back." : "Removes everything this job added that is still there. Your cuts, and what you added, stay. Undo brings them back.")
    }
}

struct LayerCounts: View {
    let edit: EditorModel, owner: LayerOwner

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            OwnerHeader(owner: owner)
            ForEach(Layer.Kind.allCases.filter { k in owner.layers.contains { $0.kind == k } }, id: \.self) { kind in
                HStack(spacing: 8) {
                    RoundedRectangle(cornerRadius: 3).fill(kind.color).frame(width: 9, height: 9)
                    Text(kind.row).font(.kit(.small))
                    Spacer()
                    CountPill(owner.layers.filter { $0.kind == kind }.count)
                }
            }
            TakeBack(edit: edit, owner: owner)
        }
    }
}

/// In Items: every layer by who added it, with one button that takes back all of a job's.
struct LayersInItems: View {
    @ObservedObject var edit: EditorModel

    var body: some View {
        let owners = LayerOwner.all(edit.timeline)
        if !owners.isEmpty {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(owners) { owner in
                    OwnerHeader(owner: owner)
                    ForEach(owner.layers, id: \.id) { l in row(l) }
                    TakeBack(edit: edit, owner: owner)
                }
                KitLine()
            }
            .howTo("Layers")
        }
    }

    private func row(_ l: Layer) -> some View {
        let on = edit.selection == .layer(l.id), kind = l.kind ?? .graphic
        return Button { edit.selectLayer(l.id) } label: {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(kind.color).frame(width: 9, height: 9)
                Text(Layer.clock(l.start)).monospacedDigit().foregroundStyle(.quiet)
                Text(l.kind == .zoom ? "Zoom \(l.label)" : l.label).lineLimit(1)
                Spacer(minLength: 4)
                if edit.missing(l) != nil { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Kit.amber).help(edit.missing(l) ?? "") }
                Text(kind.title).foregroundStyle(.quiet)
            }
            .font(.kit(.small)).padding(.horizontal, 8).frame(height: 26).plate(Kit.Corner.small, on: on).contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .contextMenu { LayerMenu(edit: edit, id: l.id) }
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct LayerSettings: View {
    @ObservedObject var edit: EditorModel
    let layer: Layer
    @State private var words = ""
    @FocusState private var typing: Bool

    private var kind: Layer.Kind { layer.kind ?? .graphic }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                RoundedRectangle(cornerRadius: 3).fill(kind.color).frame(width: 10, height: 10)
                Text(kind.title).font(.kit(.title))
                Text(layer.when).font(.kit(.body)).monospacedDigit().foregroundStyle(.quiet)
                Spacer(minLength: 0)
                Button { edit.clearSelection() } label: { Image(systemName: "xmark") }.buttonStyle(.round(22)).focusable(false).help("Selects nothing.").accessibilityLabel("Close")
            }
            if let why = edit.missing(layer) {
                VStack(alignment: .leading, spacing: 6) {
                    Text(why).font(.kit(.small)).foregroundStyle(Kit.amber).fixedSize(horizontal: false, vertical: true)
                    Button("Look again") { edit.findMissingLayers() }.focusable(false).help("Looks for its file again, such as after you connected a drive.")
                }
            }
            switch kind {
            case .zoom:
                slide("How far", layer.amount, 1...3, "\(String(format: "%.1f", layer.amount))x", "Change Zoom") { $0.amount = $1 }
                note("Drag the picture to choose what it's on.")
            case .caption:
                HStack(spacing: 10) {
                    name("Words")
                    TextField("Words", text: $words).focused($typing).kitField()
                        .onSubmit(save)
                        .onChange(of: typing) { if !typing { save() } }
                        .onChange(of: layer.words) { if !typing { words = layer.words ?? "" } }
                        .onAppear { words = layer.words ?? "" }
                        .onDisappear(perform: save)
                }
                HStack(alignment: .top, spacing: 10) {
                    name("Style").frame(height: 28)
                    Flow(spacing: 6, line: 6) {
                        ForEach(styles, id: \.self) { s in
                            Button(s) { edit.changeLayer(layer.id, "Change Style") { $0.style = s } }.buttonStyle(.pill(on: (layer.style ?? CaptionStyle(nil).rawValue) == s)).focusable(false)
                        }
                    }
                }
                size
                enter
                if layer.asset != nil, !layer.clipIsCurrent { note("The app writes these words itself now, since they changed. Ask Claude to make its animation again if you want it back.") }
            case .broll:
                if let clip = clipLength, clip > layer.length + 0.05 {
                    slide("Shown part", layer.from, 0...(clip - layer.length), "from \(Layer.clock(layer.from))", "Slide B-roll", "Which part of the clip shows. It stays as long as it is.") { $0.from = $1 }
                }
                size
                enter
                if edit.media?.layerMedia(layer)?.isSmall == true { note("You see a small copy. The export uses the original, and says so if its drive isn't connected.") }
            case .picture:
                size
                enter
            case .graphic:
                size
                enter
                note("What's inside was made by Claude. To change it, ask Claude: it makes this one clip again.")
            case .sound:
                slide("Volume", layer.volume, 0...1, "\(Int((layer.volume * 100).rounded()))%", "Change Volume") { $0.volume = $1 }
            }
            HStack(spacing: 8) {
                Button("Delete") { edit.deleteLayer(layer.id) }.help("Removes it from the video. Undo brings it back.")
                Button("Duplicate") { edit.duplicateLayer(layer.id) }.help("A copy right after it.")
            }
            .focusable(false)
        }
    }

    private var styles: [String] {
        let known = CaptionStyle.allCases.map(\.rawValue)
        // Claude's own, so it can be picked again.
        return known + Set([layer.style, layer.madeWith.style].compactMap { $0 }).subtracting(known).sorted()
    }

    private var clipLength: Double? { edit.media?.layerMedia(layer)?.length }

    private func save() {
        let new = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !new.isEmpty, let now = edit.timeline.layer(layer.id), now.words != new else { return }
        edit.changeLayer(layer.id, "Change Words") { $0.words = new }
    }

    private var size: some View {
        slide("Size", layer.box.width, min(0.05, layer.box.width)...max(1, layer.box.width), "\(Int((layer.box.width * 100).rounded()))%", "Resize \(kind.title)", "How wide it is. Drag it on the picture to move it.") { $0.box = $0.box.scaled(to: $1) }
    }

    private var enter: some View {
        HStack(alignment: .top, spacing: 10) {
            name("Comes in").frame(height: 24)
            Flow(spacing: 4, line: 4) {
                ForEach(Layer.Enter.allCases, id: \.self) { e in
                    Button(e.title) { edit.changeLayer(layer.id) { $0.enter = e } }.buttonStyle(.pill(on: layer.enter == e)).controlSize(.small).focusable(false)
                }
            }
        }
    }

    private func name(_ text: String) -> some View { Text(text).font(.kit(.small)).foregroundStyle(.quiet).frame(width: 66, alignment: .leading) }
    private func note(_ text: String) -> some View { Text(text).font(.kit(.small)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }

    /// Shows while it's dragged, and is one undo.
    private func slide(_ title: String, _ value: Double, _ range: ClosedRange<Double>, _ shown: String, _ step: String, _ help: String? = nil, _ set: @escaping (inout Layer, Double) -> Void) -> some View {
        HStack(spacing: 10) {
            name(title)
            Slider(value: Binding(get: { min(max(value, range.lowerBound), range.upperBound) }, set: { new in edit.dragLayer(layer.id) { $0.changeLayer(layer.id) { set(&$0, new) } } }), in: range) { down in
                if !down { edit.endDrag(step) }
            }
            .controlSize(.small).accessibilityLabel(title)
            Text(shown).font(.kit(.small)).monospacedDigit().foregroundStyle(.quiet).frame(minWidth: 38, alignment: .trailing)
        }
        .help(help ?? title)
    }
}
