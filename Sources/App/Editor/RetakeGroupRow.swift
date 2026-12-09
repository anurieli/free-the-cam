import Document
import Editing
import SwiftUI

/// All the tries at one line, as one row: how many there were, which one stays, and each try to hear.
/// Before it is cut it is a find with Cut and Don't cut. After, it is in Already cut with Undo.
struct RetakeGroupRow: View {
    @ObservedObject var edit: EditorModel
    let group: Retakes.Group
    /// It is cut already.
    let done: Bool
    /// The try that was heard last. It offers Keep this one.
    @State private var heard: String?

    init(edit: EditorModel, group: Retakes.Group, done: Bool, heard: String? = nil) {
        self.edit = edit
        self.group = group
        self.done = done
        _heard = State(initialValue: heard)
    }

    var body: some View {
        let ids = group.cuts.map(\.id), picked = ids.contains { edit.picked.contains(.cut($0)) }
        VStack(alignment: .leading, spacing: 6) {
            Text(group.title).font(.system(size: 13, weight: .semibold)).fixedSize(horizontal: false, vertical: true)
            if let better = group.better {
                Text("An earlier try may be better: \(better)").font(.system(size: 11)).foregroundStyle(.orange).lineLimit(3).fixedSize(horizontal: false, vertical: true)
            }
            VStack(alignment: .leading, spacing: 5) { ForEach(group.tries) { line($0) } }
            Flow(spacing: 6) {
                if done {
                    Button("Undo") { edit.putBack(ids) }.howTo("Undo a cut", "Takes every try of this line that was cut out of the video again, as one undo step. They go back to the list of finds.")
                } else {
                    Button("Cut") { edit.accept(ids) }.howTo("Cut it or not", "Takes the tries that are not kept out of the video.")
                    Button("Don't cut") { edit.dontCut(ids) }.howTo("Cut it or not", "All of these stay in the video, and they are not found again. Show declined, in the gear, brings them back.")
                }
            }
        }
        .controlSize(.small).focusable(false)
        .padding(8)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 6))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(picked ? Color.white : done ? .clear : .orange, style: .init(lineWidth: 2, dash: done || picked ? [] : [5, 4])))
        .contentShape(Rectangle())
        .onTapGesture { edit.pick(group, add: NSEvent.modifierFlags.contains(.command)) }
        .onHover { edit.hoveredTries = $0 ? group.ranges : [] }
        .onDisappear { edit.hoveredTries = [] }
        .accessibilityElement(children: .contain)
        .accessibilityLabel(group.title)
    }

    /// One try: play, what was said, and Kept on the one that stays.
    private func line(_ t: Retakes.Try) -> some View {
        let said = edit.spoken(t.range.start, t.range.end), words = said.isEmpty ? "\u{2026}" : "\u{201C}\(said)\u{201D}"
        let cutOut = done && !t.kept
        return VStack(alignment: .leading, spacing: 4) {
            HStack(alignment: .top, spacing: 6) {
                Image(systemName: "play.fill").font(.system(size: 9)).frame(width: 12, height: 15).foregroundStyle(heard == t.id ? Color.white : .secondary)
                (Text(t.kept ? "Kept " : "").fontWeight(.semibold) + Text(words).strikethrough(cutOut, color: .red))
                    .font(.system(size: 12)).foregroundStyle(t.kept ? Color.green : .primary)
                    .lineLimit(2).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
            .onTapGesture { hear(t) }
            .help("Plays this try.")
            .accessibilityElement(children: .combine)
            .accessibilityLabel((t.kept ? "Kept: " : "Try: ") + said)
            .accessibilityAddTraits(.isButton)
            if heard == t.id, !t.kept, let id = t.cut {
                Button("Keep this one") { heard = nil; edit.keepInstead(id) }
                    .howTo("Keep this one", "This try stays, and the one that stayed is cut instead. Undo brings it back.")
                    .padding(.leading, 18)
            }
        }
    }

    private func hear(_ t: Retakes.Try) {
        edit.pick(group)
        heard = t.id
        // A try that is cut out of the video plays from the original recording, then the video is as it was.
        if done && !t.kept { edit.playOriginal(t.range) } else { edit.play(t.range) }
    }
}
