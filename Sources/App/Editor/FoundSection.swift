import Assist
import Document
import Editing
import SwiftUI

/// One kind in Items: what was found and is not cut yet, and below it what is cut.
struct FoundSection: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel
    @ObservedObject var finder: Cleaner
    let kind: ItemKind
    @State private var open: Bool
    @State private var rules = false

    init(model: AppModel, edit: EditorModel, finder: Cleaner, kind: ItemKind, open: Bool = false) {
        self.model = model
        self.edit = edit
        self.finder = finder
        self.kind = kind
        _open = State(initialValue: open)
    }

    var body: some View {
        let pauses = kind == .pauses ? edit.remainingPauses() : [], found = kind == .pauses ? [] : edit.found(kind), rows = kind == .pauses ? [] : edit.foundRows(kind)
        let left = pauses.count + rows.count, cut = edit.cutRows(kind)
        VStack(alignment: .leading, spacing: 8) {
            header(left: left, found: found, pauses: pauses)
            FinderState(finder: finder)
            if left == 0 {
                Text(empty).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                LazyVStack(spacing: 6) {
                    if kind == .pauses {
                        ForEach(Array(pauses.enumerated()), id: \.offset) { PauseRow(edit: edit, pause: $0.element) }
                    } else {
                        ForEach(rows) { Listed(edit: edit, row: $0, done: false) }
                    }
                }
            }
            if !cut.isEmpty { alreadyCut(cut) }
        }
    }

    /// Cut all on the left, then the gear and Check again.
    private func header(left: Int, found: [Timeline.Cut], pauses: [Timeline.Pause]) -> some View {
        HStack(spacing: 8) {
            if left > 0 { Button("Cut all \(left)") { cutAll(found, pauses) }.howTo("Cut all") }
            Spacer(minLength: 0)
            Button { rules = true } label: { Image(systemName: "gearshape") }
                .buttonStyle(.borderless).focusable(false)
                .howTo(settingsHelp.0, settingsHelp.1).accessibilityLabel("\(kind.label) settings")
                .popover(isPresented: $rules, arrowEdge: .leading) { VStack(alignment: .leading, spacing: 12) { settings; declined }.padding(16).frame(width: 260) }
            Button { edit.lookAgain(kind) } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless).focusable(false)
                .disabled(finder.done != nil || edit.cleaner.done != nil)
                .help("Check again").accessibilityLabel("Check again")
                .howTo("Check again")
        }
        .controlSize(.small)
    }

    private func cutAll(_ found: [Timeline.Cut], _ pauses: [Timeline.Pause]) {
        if kind == .pauses { _ = edit.cutPauses(PauseRule(UserDefaults.standard)) } else { edit.accept(found.map(\.id)) }
    }

    private func alreadyCut(_ cut: [Retakes.Row]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Button { open.toggle() } label: {
                    HStack(spacing: 4) {
                        Image(systemName: open ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).frame(width: 10)
                        Text("Already cut (\(cut.count))").font(.system(size: 12, weight: .semibold))
                        Spacer(minLength: 0)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusable(false).howTo("Already cut")
                .accessibilityLabel("Already cut, \(cut.count)").accessibilityValue(open ? "Open" : "Closed")
                Button("Undo all") { edit.putBack(cut.flatMap { $0.cuts.map(\.id) }) }.controlSize(.small).focusable(false)
                    .howTo("Undo a cut", "Takes every cut in this list out of the video again, as one undo step. They go back to the list of what was found.")
            }
            if open { LazyVStack(spacing: 6) { ForEach(cut) { Listed(edit: edit, row: $0, done: true) } } }
        }
    }

    private var empty: String {
        switch kind {
        case .repeats: return "Nothing said twice is left to cut."
        case .pauses: return "No pauses this long are left to cut."
        case .fillers: return "No ums or filler words are left to cut."
        default: return "No other parts are left to cut."
        }
    }

    private var settingsHelp: (String, String) {
        switch kind {
        case .repeats: return ("Cut repeats", "How close together, and how alike, two tries have to be.")
        case .pauses: return ("Cut long pauses", "How long a silence has to be, and how much of it stays.")
        case .fillers: return ("How tight", "How many fillers to find, and whether breaths stay.")
        default: return ("Cut repeats", "Opens the settings for this list.")
        }
    }

    @ViewBuilder private var settings: some View {
        switch kind {
        case .repeats: RepeatSettings()
        case .pauses: PauseTools()
        case .fillers: FillerSettings()
        default: Text("Nothing to set here.").font(.callout).foregroundStyle(.secondary)
        }
    }

    /// Under every gear: bring back what was said no to.
    @ViewBuilder private var declined: some View {
        let n = edit.declinedCount(kind)
        if n > 0 {
            Button("Show declined (\(n))") { edit.showDeclined(kind); rules = false }.controlSize(.small)
                .howTo("Show declined", "Finds you said Don't cut to are not found again. This puts them back in the list.")
        }
    }

    /// A find that is not cut yet, or a cut that Undo takes back.
    private struct Listed: View {
        @ObservedObject var edit: EditorModel
        let row: Retakes.Row
        let done: Bool

        var body: some View {
            switch row {
            case let .one(cut): ItemRow(edit: edit, item: edit.item(cut), mode: done ? .cut : .plain)
            case let .group(group): RetakeGroupRow(edit: edit, group: group, done: done)
            }
        }
    }
}

/// A silence that is not cut yet.
struct PauseRow: View {
    @ObservedObject var edit: EditorModel
    let pause: Timeline.Pause

    var body: some View {
        let first = pause.places.first.map { place -> Double in
            switch place {
            case let .recording(r): return r.start
            case let .part(_, r): return r.start
            }
        } ?? 0
        VStack(alignment: .leading, spacing: 6) {
            VStack(alignment: .leading, spacing: 1) {
                Text("Pause").font(.system(size: 13, weight: .semibold))
                Text("\(clockText(first)), \(String(format: "%.1f s", pause.length))").font(.system(size: 12)).monospacedDigit().foregroundStyle(.secondary)
            }
            Flow(spacing: 6) {
                Button("Cut") { edit.cutPause(pause) }.howTo("Cut it or not", "Takes this pause out of the video.")
                Button("Don't cut") { edit.dontCut(pause) }.howTo("Cut it or not", "This pause stays in the video, and it is not found again. Show declined, in the gear, brings it back.")
            }
        }
        .controlSize(.small).focusable(false)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.orange, style: .init(lineWidth: 2, dash: [5, 4])))
        .contentShape(Rectangle())
        .onTapGesture {
            edit.pause()
            if case .recording? = pause.places.first { edit.hear(first) }
        }
    }
}

/// How far a look for what to cut is, and what came of it. Looks that run by themselves stay quiet.
struct FinderState: View {
    @ObservedObject var finder: Cleaner

    var body: some View {
        if finder.done != nil || !finder.note.isEmpty {
            VStack(alignment: .leading, spacing: 6) {
                if finder.done != nil {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text("Looking for what to cut...").font(.system(size: 12))
                        Spacer(minLength: 0)
                        Button("Stop") { finder.stop() }.controlSize(.small).howTo("Check again", "Stops looking. Nothing is cut.")
                    }
                }
                if !finder.note.isEmpty { Text(finder.note).font(.system(size: 12)).fixedSize(horizontal: false, vertical: true) }
            }
        }
    }
}

/// Under the gear of Repeats.
struct RepeatSettings: View {
    /// The line about Check again belongs to the gear under Repeats.
    var note = true
    @AppStorage("repeatWithin") private var within = 60.0
    @AppStorage("repeatAlike") private var alike = 0.7

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Stepper("Within \(Int(within)) seconds", value: $within, in: 10...300, step: 10)
            Stepper("\(Int((alike * 100).rounded()))% the same words", value: $alike, in: 0.5...1, step: 0.05)
            if note { Text("Click Check again to use these.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }
}

/// Under the gear of Fillers.
struct FillerSettings: View {
    var note = true
    @AppStorage("fillerStrength") private var strength = Fillers.Strength.normal.rawValue
    @AppStorage("keepBreaths") private var breaths = true

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Picker("", selection: $strength) {
                Text("Light").tag(Fillers.Strength.light.rawValue)
                Text("Normal").tag(Fillers.Strength.normal.rawValue)
                Text("Tight").tag(Fillers.Strength.tight.rawValue)
            }
            .pickerStyle(.segmented).labelsHidden().accessibilityLabel("How many fillers to cut").howTo("How tight")
            Toggle("Keep breaths", isOn: $breaths).howTo("Keep breaths")
            if note { Text("Click Check again to use these.").font(.system(size: 11)).foregroundStyle(.secondary) }
        }
    }
}
