import AppKit
import Document
import Editing
import SwiftUI
import Transcription

/// What the Items panel lists, one kind at a time.
enum ItemKind: String, CaseIterable {
    case repeats, pauses, fillers, cuts, slips, blurs, stars, parts

    /// What was taken out of the video. The others are what was put in.
    static let cutting: [ItemKind] = [.repeats, .pauses, .fillers, .cuts, .slips]
    var isCut: Bool { Self.cutting.contains(self) }

    /// What its cuts are called.
    var why: String { self == .repeats ? "Repeat" : self == .fillers ? "Filler" : self == .pauses ? "Pause" : label }

    var label: String { self == .cuts ? "My cuts" : self == .parts ? "Added parts" : rawValue.capitalized }
    var color: Color {
        switch self {
        case .blurs: return .purple
        case .stars: return .yellow
        case .parts: return .blue
        default: return .red
        }
    }

    init(_ cut: Timeline.Cut) {
        if cut.fill != nil { self = .parts } else {
            switch cut.why {
            case "Filler": self = .fillers
            case "Pause": self = .pauses
            case "Repeat": self = .repeats
            default: self = cut.hint == nil ? .cuts : .slips
            }
        }
    }
}

enum ItemID: Hashable { case cut(UUID), blur(UUID), star(Double) }

struct Item: Identifiable, Equatable {
    let id: ItemID
    let start: Double
    let title: String, detail: String
    var cut: Timeline.Cut?
}

extension EditorModel {
    func items(_ kind: ItemKind) -> [Item] {
        switch kind {
        case .blurs:
            return timeline.hidden.sorted { $0.start < $1.start }.map {
                Item(id: .blur($0.id), start: $0.start, title: "Blur", detail: "\(clockText($0.start)) to \(clockText($0.end))")
            }
        case .stars: return timeline.stars.map { Item(id: .star($0), start: $0, title: "Star", detail: clockText($0)) }
        default:
            return timeline.cuts.filter { $0.gone != true && ItemKind($0) == kind }.sorted { $0.start < $1.start }.map { cut in
                let said = cut.fill == nil ? spoken(cut.start, cut.end) : ""
                var detail = "\(clockText(cut.start)), \(String(format: "%.1f s", cut.fill?.length ?? cut.end - cut.start))"
                if let hint = cut.hint, !hint.reason.isEmpty { detail += ". \(hint.by.map { "\($0): " } ?? "")\(hint.reason)" }
                return Item(id: .cut(cut.id), start: cut.start, title: said.isEmpty ? cut.why : "\u{201C}\(said)\u{201D}", detail: detail, cut: cut)
            }
        }
    }

    func count(_ kind: ItemKind) -> Int {
        switch kind {
        case .blurs: return timeline.hidden.count
        case .stars: return timeline.stars.count
        default: return timeline.cuts.filter { $0.gone != true && ItemKind($0) == kind }.count
        }
    }

    /// What was said there, if there is a transcript.
    func spoken(_ start: Double, _ end: Double) -> String {
        guard case let .ready(words) = words else { return "" }
        return words.filter { $0.cut == nil && ($0.start + $0.end) / 2 >= start && ($0.start + $0.end) / 2 < end }.map(\.text).joined(separator: " ")
    }
}

/// The right side of the editor.
struct ItemsPanel: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel
    @AppStorage("editPanel") private var panel = "cuts"
    @AppStorage("pauseLength") private var pause = 1.0
    @AppStorage("repeatWithin") private var within = 60.0
    @AppStorage("repeatAlike") private var alike = 0.7
    @State private var rules = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("", selection: $panel) {
                Text("Items").tag("cuts")
                Text("Transcript").tag("transcript")
            }
            .pickerStyle(.segmented).labelsHidden().focusable(false)
            .howTo("Pick a type", "Items lists your cuts, blurs, stars and more. Transcript lets you cut by deleting words.")
            if let problem = edit.problem { Text(problem).font(.system(size: 13)).foregroundStyle(.yellow) }
            if panel == "transcript" {
                TranscriptPanel(model: model, edit: edit)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if case .ready = edit.words { CleanUpTools(edit: edit, cleaner: edit.cleaner) } else { transcriptFirst }
                        Divider()
                        Flow(spacing: 5, line: 5) { ForEach(ItemKind.cutting.filter { $0 != .slips || edit.kind == .slips || edit.count(.slips) > 0 }, id: \.self) { chip($0) } }
                        Flow(spacing: 5, line: 5) { ForEach(ItemKind.allCases.filter { !$0.isCut }, id: \.self) { chip($0) } }
                        Divider()
                        tools
                        let items = edit.items(edit.kind)
                        if items.isEmpty { Text(empty).font(.callout).foregroundStyle(.secondary) } else {
                            all(items)
                            let blurs = edit.pickedBlurs
                            if !blurs.isEmpty { BlurSettings(edit: edit, blurs: blurs) }
                            LazyVStack(spacing: 6) { ForEach(items) { row($0) } }
                        }
                    }
                }
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.panel)
        .onChange(of: edit.selection) { _, new in if case .blur? = new { panel = "cuts" } }
        .onChange(of: panel) { edit.clearPicks() }
    }

    private func chip(_ kind: ItemKind) -> some View {
        let on = edit.kind == kind, n = edit.count(kind)
        return Button { edit.show(kind) } label: {
            HStack(spacing: 4) {
                Circle().fill(kind.color).frame(width: 7, height: 7)
                Text(kind.label)
                if n > 0 { Text("\(n)").monospacedDigit().opacity(0.7) }
            }
            .font(.system(size: 12, weight: .semibold)).lineLimit(1).fixedSize()
            .foregroundStyle(on ? Color.black : .white.opacity(n > 0 ? 1 : 0.55))
            .padding(.horizontal, 8).padding(.vertical, 4)
            .background(on ? Color.white : .control, in: Capsule())
            .contentShape(Capsule())
        }
        .buttonStyle(.plain).focusable(false)
        .howTo("Pick a type")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var transcriptFirst: some View {
        Button("Make transcript first") { panel = "transcript" }.focusable(false).howTo("Make transcript", "Clean up reads your transcript. Make one first.")
    }

    /// Ways to make more of this kind.
    @ViewBuilder private var tools: some View {
        Group {
            switch edit.kind {
            case .cuts, .slips: EmptyView()
            case .fillers: if case .ready = edit.words { FillerTools(edit: edit, cleaner: edit.fillerFinder) }
            case .pauses:
                Flow {
                    Button("Cut long pauses") {
                        let n = edit.cutPauses(atLeast: pause)
                        model.say(n == 0 ? "No long pauses found" : "Cut \(n) \(n == 1 ? "pause" : "pauses")")
                    }
                    .howTo("Cut long pauses").disabled(edit.peaks.isEmpty)
                    Picker("", selection: $pause) {
                        ForEach([0.5, 1, 2, 3], id: \.self) { Text("\($0.formatted()) s").tag($0) }
                    }
                    .labelsHidden().frame(width: 76).howTo("Cut long pauses", "How long a pause has to be.")
                }
            case .repeats:
                if case .ready = edit.words {
                    Flow {
                        Button("Cut repeats") {
                            let n = edit.cutRepeats(.init(within: within, alike: alike))
                            model.say(n == 0 ? "Nothing said twice was found" : "Cut \(n) \(n == 1 ? "repeat" : "repeats")")
                        }
                        .howTo("Cut repeats")
                        Button { rules = true } label: { Image(systemName: "gearshape") }
                            .howTo("Cut repeats", "How close together, and how alike, two tries have to be.").accessibilityLabel("Repeat settings")
                            .popover(isPresented: $rules, arrowEdge: .leading) {
                                VStack(alignment: .leading, spacing: 12) {
                                    Stepper("Within \(Int(within)) seconds", value: $within, in: 10...300, step: 10)
                                    Stepper("\(Int((alike * 100).rounded()))% the same words", value: $alike, in: 0.5...1, step: 0.05)
                                    AISettingsButton { Text("AI settings...") }
                                }
                                .padding(16)
                            }
                    }
                }
            case .blurs: BlurButton(edit: edit, title: "Add a blur")
            case .stars: Button("Star this spot") { edit.star() }.howTo("Star")
            case .parts:
                Flow {
                    Button("Insert here") { model.insertHere() }.howTo("Insert")
                    CleanUp(model: model, library: model.library, takes: [edit.take])
                }
            }
        }
        .focusable(false)
    }

    /// Every cut of a kind at once.
    @ViewBuilder private func all(_ items: [Item]) -> some View {
        let cuts = edit.kind.isCut ? items.compactMap(\.cut) : [], waiting = cuts.filter { !$0.on }, claude = edit.agentCuts
        Flow(spacing: 6) {
            if waiting.count > 1 { Button("Cut all \(waiting.count)") { edit.accept(waiting.map(\.id)) }.howTo("Cut it or not", "Cuts the ones in this list that aren't cut yet.") }
            if cuts.count > 1 { Button("Don't cut any") { edit.dontCut(cuts.map(\.id)) }.howTo("Cut it or not", "All of these stay in the video. Undo cuts them again.") }
            if edit.kind.isCut, claude > 0 { Button("Undo Claude's cuts (\(claude))") { edit.undoAgents() }.howTo("Cuts by Claude", "Everything Claude cut by itself stays in the video. Undo cuts it again.") }
        }
        .controlSize(.small).focusable(false)
    }

    private func play(_ r: Timeline.Range, _ help: String) -> some View {
        Button { edit.play(r) } label: { Image(systemName: "play.fill") }.buttonStyle(.plain).howTo("Cut it or not", help).accessibilityLabel(help)
    }

    private var empty: String {
        switch edit.kind {
        case .cuts: return "No cuts yet. Press I where a bad part starts and O where it ends."
        case .slips: return "Other parts that Clean up or Claude cut are listed here."
        case .fillers: return "No ums or filler words cut yet."
        case .pauses: return "No pauses cut yet."
        case .repeats: return "Nothing you said twice is cut yet."
        case .blurs: return "No blurs yet. Press B and drag over what to hide."
        case .stars: return "No stars yet. Press K at a moment you like."
        case .parts: return "Nothing added yet. Insert adds a part where you are, and Record over replaces one."
        }
    }

    private func row(_ item: Item) -> some View {
        let picked = edit.picked.contains(item.id), cut = item.cut?.fill == nil ? item.cut : nil, waiting = cut?.on == false
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 8) {
                if let cut, waiting { play(.init(start: cut.start, end: cut.end), "Plays this part.") }
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 13, weight: .semibold)).strikethrough(cut != nil && !waiting, color: .red).lineLimit(3)
                    Text(item.detail).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).lineLimit(3)
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                if let cut {
                    VStack(alignment: .trailing, spacing: 4) {
                        if waiting { Button("Cut it") { edit.accept([cut.id]) }.howTo("Cut it or not", "Takes this part out of the video.") }
                        Button("Don't cut") { edit.dontCut([cut.id]) }.howTo("Cut it or not", "This part stays in the video. Undo cuts it again.")
                    }
                    .fixedSize()
                } else {
                    Button { edit.remove([item.id]) } label: { Image(systemName: "trash") }
                        .help("Deletes this. Undo brings it back.").accessibilityLabel("Delete \(item.title), \(item.detail)")
                }
            }
            if let cut, let keep = cut.hint?.keep {
                Text("Stays: \u{201C}\(edit.spoken(keep.start, keep.end))\u{201D}").font(.system(size: 12)).foregroundStyle(.green).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                Flow(spacing: 6) {
                    play(keep, "Plays the one that stays.")
                    Button("Keep this one instead") { edit.keepInstead(cut.id) }.howTo("Cut it or not", "This one stays, and the other one is cut.")
                }
            }
            if let part = item.cut, part.fill != nil {
                Flow(spacing: 6) {
                    if !part.on { Button("Use this part") { edit.accept([part.id]) }.help("Puts this part in the video again.") }
                    if picked, edit.picked.count == 1, !part.isInsert, part.settled != true {
                        Button("Go back to the original") { edit.restore(part.id) }.help("Plays what you recorded first.")
                        Button("Delete the original") { edit.deleteOriginal(of: part.id) }.help("Keeps only the new part. Undo brings the original back.")
                    }
                }
            }
            if case let .blur(id) = item.id, picked, edit.picked.count == 1 { Button("Duplicate") { edit.duplicateBlur(id) }.howTo("Duplicate a blur") }
        }
        .controlSize(.small).focusable(false)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(picked ? Color.white : waiting ? .orange : .clear, style: .init(lineWidth: 2, dash: waiting && !picked ? [5, 4] : [])))
        .contentShape(Rectangle())
        .onTapGesture {
            let keys = NSEvent.modifierFlags
            edit.pick(item.id, add: keys.contains(.command), through: keys.contains(.shift))
            if !keys.contains(.command), !keys.contains(.shift) {
                edit.pause()
                if cut == nil { edit.seek(item.start) } else { edit.hear(item.start) }
            }
        }
    }
}

/// Every shape of blur, and the list of them.
struct BlurButton: View {
    @ObservedObject var edit: EditorModel
    var title = "Blur"
    var all: (() -> Void)?

    var body: some View {
        Menu {
            ForEach(Blur.Shape.allCases, id: \.self) { s in Button { edit.startBlur(s) } label: { Label(s.label, systemImage: s.icon) }.help(HelpCatalog.tip(s == .drawn ? "Draw it" : "Blur")) }
            if let all {
                Divider()
                Button("Blur Settings") { all() }
            }
        } label: { Label(title, systemImage: "eye.slash") }
        .fixedSize().focusable(false).disabled(edit.frameSize == .zero)
        .howTo("Blur")
    }
}
