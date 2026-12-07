import AppKit
import Document
import Editing
import SwiftUI
import Transcription

/// What the Items panel lists, one kind at a time.
enum ItemKind: String, CaseIterable {
    case suggested, agents, cuts, words, fillers, pauses, repeats, blurs, stars, parts

    /// What its cuts are called.
    var why: String { self == .repeats ? "Repeat" : self == .fillers ? "Filler" : label }

    var label: String { self == .parts ? "Added parts" : self == .agents ? "Edited by Claude" : rawValue.capitalized }
    var color: Color {
        switch self {
        case .blurs: return .purple
        case .stars: return .yellow
        case .parts: return .blue
        case .suggested: return .orange
        default: return .red
        }
    }

    init(_ cut: Timeline.Cut) {
        if cut.fill != nil { self = .parts } else if cut.hint?.done == true { self = .agents } else {
            switch cut.why {
            case "Words": self = .words
            case "Filler": self = .fillers
            case "Pause": self = .pauses
            case "Repeat": self = .repeats
            case "Suggested": self = .suggested
            default: self = .cuts
            }
        }
    }
}

enum ItemID: Hashable { case cut(UUID), blur(UUID), star(Double) }

struct Item: Identifiable, Equatable {
    let id: ItemID
    let start: Double
    let title: String, detail: String
    /// nil: it can't be turned off.
    var on: Bool?
    /// It was found for you, and isn't cut yet.
    var suggestion: Timeline.Cut?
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
                return Item(id: .cut(cut.id), start: cut.start, title: said.isEmpty ? cut.why : "\u{201C}\(said)\u{201D}",
                            detail: "\(clockText(cut.start)), \(String(format: "%.1f s", cut.fill?.length ?? cut.end - cut.start))" + (cut.hint?.done == true ? ". \(cut.hint?.reason ?? "")" : ""),
                            on: cut.settled == true ? nil : cut.on, suggestion: cut.isSuggestion ? cut : nil)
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
                Flow(spacing: 5, line: 5) { ForEach(ItemKind.allCases.filter { $0 != .agents || edit.kind == .agents || edit.count(.agents) > 0 }, id: \.self) { chip($0) } }
                Divider()
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        tools
                        let items = edit.items(edit.kind)
                        if items.isEmpty { Text(empty).font(.callout).foregroundStyle(.secondary) } else {
                            picking(items)
                            let blurs = edit.pickedBlurs
                            if !blurs.isEmpty { BlurSettings(edit: edit, blurs: blurs) }
                            LazyVStack(spacing: 6) { ForEach(items) { item in if let cut = item.suggestion { suggestion(item, cut) } else { row(item) } } }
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

    /// Ways to make more of this kind.
    @ViewBuilder private var tools: some View {
        Group {
            switch edit.kind {
            case .suggested:
                if case .ready = edit.words {
                    CleanUpTools(edit: edit, cleaner: edit.cleaner)
                    all(.suggested)
                } else {
                    Button("Make transcript first") { panel = "transcript" }.howTo("Make transcript")
                }
            case .agents:
                Flow {
                    if edit.count(.agents) > 0 { Button("Undo all of these") { edit.undoAgents() }.howTo("Edited by Claude", "Puts back everything in this list. Undo cuts it again.") }
                    AISettingsButton.gear
                }
            case .cuts, .words: EmptyView()
            case .fillers:
                if case .ready = edit.words {
                    FillerTools(edit: edit, cleaner: edit.fillerFinder)
                    all(.fillers)
                } else {
                    Button("Make transcript first") { panel = "transcript" }.howTo("Make transcript")
                }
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
                        Button("Find repeats") {
                            let n = edit.findRepeats(.init(within: within, alike: alike))
                            model.say(n == 0 ? "Nothing said twice was found" : "Found \(n) to cut. Nothing is cut yet.")
                        }
                        .howTo("Find repeats")
                        Button { rules = true } label: { Image(systemName: "gearshape") }
                            .howTo("Find repeats", "How close together, and how alike, two tries have to be.").accessibilityLabel("Repeat settings")
                            .popover(isPresented: $rules, arrowEdge: .leading) {
                                VStack(alignment: .leading, spacing: 12) {
                                    Stepper("Within \(Int(within)) seconds", value: $within, in: 10...300, step: 10)
                                    Stepper("\(Int((alike * 100).rounded()))% the same words", value: $alike, in: 0.5...1, step: 0.05)
                                    AISettingsButton { Text("AI settings...") }
                                }
                                .padding(16)
                            }
                    }
                    all(.repeats)
                } else {
                    Button("Make transcript first") { panel = "transcript" }.howTo("Make transcript")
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

    /// Every suggestion of a kind at once.
    @ViewBuilder private func all(_ kind: ItemKind) -> some View {
        let ids = edit.suggestions(kind)
        if !ids.isEmpty {
            Flow {
                Button("Cut all suggested (\(ids.count))") {
                    edit.accept(ids)
                    model.say("Cut \(ids.count). Undo brings them back.")
                }
                .howTo("Check a suggestion", "Cuts every suggestion in this list. Undo brings them all back.")
                Button("Keep all") { edit.dismiss(ids) }.howTo("Check a suggestion", "Cuts none of them and clears the list.")
            }
        }
    }

    private func suggestion(_ item: Item, _ cut: Timeline.Cut) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                play(.init(start: cut.start, end: cut.end), "Plays what would be cut.")
                VStack(alignment: .leading, spacing: 1) {
                    Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(5).fixedSize(horizontal: false, vertical: true)
                    Text("\(item.detail). \(cut.hint?.by.map { "\($0): " } ?? "")\(cut.hint?.reason ?? "")").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            if let keep = cut.hint?.keep {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    play(keep, "Plays the one that stays.")
                    Text("Stays: \u{201C}\(edit.spoken(keep.start, keep.end))\u{201D}").font(.system(size: 12)).foregroundStyle(.green).fixedSize(horizontal: false, vertical: true)
                }
            }
            Flow(spacing: 6) {
                Button("Cut it") { edit.accept([cut.id]) }.howTo("Check a suggestion", "Cuts this part. Undo brings it back.")
                Button("Keep it") { edit.dismiss([cut.id]) }.howTo("Check a suggestion", "Takes this off the list and cuts nothing.")
                if cut.hint?.keep != nil { Button("Keep this one instead") { edit.keepInstead(cut.id) }.howTo("Check a suggestion", "This one stays, and the other one is suggested to be cut.") }
            }
            .controlSize(.small)
        }
        .focusable(false)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(edit.picked.contains(item.id) ? Color.white : .orange, style: .init(lineWidth: 1.5, dash: [5, 4])))
        .contentShape(Rectangle())
        .onTapGesture { edit.pick(item.id); edit.pause(); edit.seek(max(0, item.start - 1.5)) }
    }

    private func play(_ r: Timeline.Range, _ help: String) -> some View {
        Button { edit.play(r) } label: { Image(systemName: "play.fill") }.buttonStyle(.plain).howTo("Check a suggestion", help).accessibilityLabel(help)
    }

    private var empty: String {
        switch edit.kind {
        case .suggested: return "Clean up reads what you said and suggests what to cut. You decide about each one."
        case .cuts: return "No cuts yet. Press I where a bad part starts and O where it ends."
        case .words: return "No words cut yet. Click Transcript above and delete words."
        case .agents: return "What Claude cut by itself is listed here. Nothing yet."
        case .fillers: return "Find fillers looks for ums and words that say nothing. You decide about each one."
        case .pauses: return "No pauses cut yet."
        case .repeats: return "Find repeats looks for sentences you said more than once, and suggests which to cut."
        case .blurs: return "No blurs yet. Press B and drag over what to hide."
        case .stars: return "No stars yet. Press K at a moment you like."
        case .parts: return "Nothing added yet. Insert adds a part where you are, and Record over replaces one."
        }
    }

    private func picking(_ items: [Item]) -> some View {
        let n = edit.picked.count
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Toggle(n == 0 ? "Select all" : "\(n) selected", isOn: Binding(get: { n == items.count }, set: { edit.pickAll($0) }))
                    .howTo("Pick one or many", "Selects all of these, or none.")
                Spacer(minLength: 0)
            }
            if n > 0 {
                Flow(spacing: 6) {
                    if edit.pickedCanToggle {
                        Button("Turn on") { edit.setPicked(on: true) }.howTo("Turn one off", "Uses the ones you selected.")
                        Button("Turn off") { edit.setPicked(on: false) }.howTo("Turn one off", "Leaves them in the list, but not in the video.")
                    }
                    if n == 1, case let .cut(id)? = edit.picked.first, let cut = edit.timeline.cuts.first(where: { $0.id == id }), cut.fill != nil, !cut.isInsert, cut.settled != true {
                        Button("Go back to the original") { edit.restore(id) }.help("Plays what you recorded first.")
                        Button("Delete the original") { edit.deleteOriginal(of: id) }.help("Keeps only the new part. Undo brings the original back.")
                    }
                    if edit.kind == .blurs, n == 1, case let .blur(id)? = edit.picked.first {
                        Button("Duplicate") { edit.duplicateBlur(id) }.howTo("Duplicate a blur")
                    }
                    Button(isCut ? "Put back" : "Delete") { edit.removePicked() }
                        .howTo("Pick one or many", isCut ? "Puts them back in the video. Undo cuts them again." : "Removes the ones you selected. Undo brings them back.")
                }
                .controlSize(.small)
            }
        }
        .font(.system(size: 13)).focusable(false)
    }

    private var isCut: Bool { ![.blurs, .stars, .parts].contains(edit.kind) }

    private func row(_ item: Item) -> some View {
        let picked = edit.picked.contains(item.id)
        return HStack(spacing: 8) {
            Toggle("", isOn: Binding(get: { picked }, set: { _ in edit.pick(item.id, add: true) })).labelsHidden()
                .howTo("Pick one or many", "Select this one too.")
                .accessibilityLabel("Select \(item.title), \(item.detail)")
            VStack(alignment: .leading, spacing: 1) {
                Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(2)
                Text(item.detail).font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary).lineLimit(edit.kind == .agents ? 3 : 1).minimumScaleFactor(0.7)
            }
            .opacity(item.on == false ? 0.5 : 1)
            Spacer(minLength: 0)
            if let on = item.on, case let .cut(id) = item.id {
                Toggle("", isOn: Binding(get: { on }, set: { edit.setCut(id, on: $0) })).labelsHidden().toggleStyle(.switch).controlSize(.mini)
                    .howTo("Turn one off", edit.kind == .parts ? "Off leaves this part out." : "Off plays this part again.")
            }
        }
        .focusable(false)
        .padding(8)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(picked ? Color.white : .clear, lineWidth: 2))
        .contentShape(Rectangle())
        .onTapGesture {
            let keys = NSEvent.modifierFlags
            edit.pick(item.id, add: keys.contains(.command), through: keys.contains(.shift))
            if !keys.contains(.command), !keys.contains(.shift) {
                edit.pause()
                if case .cut = item.id { edit.seek(max(0, item.start - 1.5)) } else { edit.seek(item.start) }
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
