import Document
import SwiftUI

/// A note being typed on the live picture. Its time and place are those of the double-click, however long the typing takes.
@MainActor
final class TakeNoteDraft: ObservableObject {
    /// Its tag and where it goes can be picked while typing.
    @Published var note: Note
    @Published var text = ""

    init(_ note: Note) { self.note = note }

    /// Where the box is on a picture this big: as tall as the words need, up to a share of it, and inside it.
    func rect(in v: CGRect) -> CGRect {
        let w = min(max(note.width * v.width, 200), v.width)
        let h = NoteText.box(note, text, width: w, picture: v.height)
        return CGRect(x: max(v.minX, min(v.minX + note.x * v.width, v.maxX - w)), y: max(v.minY, min(v.minY + note.y * v.height, v.maxY - h)), width: w, height: h)
    }

    enum Key { case take, drop, nothing, box }

    /// Who gets a key while a note is open. Stop and Restart still work. Everything else is the box's,
    /// and until the box has the keyboard, what is typed must not mark, pause or restart the take.
    nonisolated static func key(_ modifiers: NSEvent.ModifierFlags, _ code: UInt16, _ key: String, inBox: Bool) -> Key {
        if modifiers.intersection([.command, .control, .option]) == .command, [".", "r"].contains(key) { return .take }
        if inBox || !modifiers.isDisjoint(with: [.command, .control]) { return .box }
        return code == 53 ? .drop : .nothing
    }

    /// Where in the frame a double-click makes a note, as shares of it. nil: outside the picture, or on the floating box, which is dragged.
    nonisolated static func place(_ p: CGPoint, in picture: CGRect, floating: CGRect?) -> CGPoint? {
        guard picture.width > 1, picture.height > 1, picture.contains(p), floating?.contains(p) != true else { return nil }
        return CGPoint(x: (p.x - picture.minX) / picture.width, y: (p.y - picture.minY) / picture.height)
    }

    /// Dragged so that its box, which was here when the drag began, is this far from there.
    func move(_ by: CGSize, from r: CGRect, in v: CGRect) {
        let at = NotePlace.moved(r, by, in: v)
        (note.x, note.y) = (min(at.x, 1 - note.width), min(at.y, 1 - note.height))
    }

    /// What is kept. The height is for the note's own width, which a small picture shows wider.
    func kept(on v: CGRect?) -> Note? {
        note.saying(text, height: v.flatMap { $0.height > 1 ? NoteText.box(note, text, width: note.width * $0.width, picture: $0.height) / $0.height : nil })
    }
}

enum NotePlace {
    /// Where a box's top left is after a drag, as shares of the picture, with the box inside it.
    static func moved(_ r: CGRect, _ by: CGSize, in v: CGRect) -> CGPoint {
        CGPoint(x: (max(v.minX, min(r.minX + by.width, v.maxX - r.width)) - v.minX) / v.width, y: (max(v.minY, min(r.minY + by.height, v.maxY - r.height)) - v.minY) / v.height)
    }
}

extension Note {
    /// Ended at this moment of the take. nil: nothing was recorded since it started.
    func ended(at t: Double) -> Note? {
        guard t > start + 0.05 else { return nil }
        var n = self
        n.end = t
        return n
    }
}

/// Over the live picture while a take is being recorded. Only on this screen, never in the video.
struct TakeNoteLayer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var scene: SceneModel

    var body: some View {
        if model.isTaking, let v = scene.picture, v.width > 1 {
            ZStack {
                ForEach(model.liveNotes.filter { $0.end == nil }) { n in TakeNoteChip(note: n, v: v, move: { model.moveTakeNote(n.id, to: $0, done: $1) }) { model.endTakeNote(n.id) } }
                if let draft = model.typingNote {
                    TakeNoteBox(draft: draft, kits: .shared, v: v) { model.keepTakeNote(draft) } drop: { model.dropTakeNote(draft) } end: { model.endTakeNote(typing: draft) }
                        .id(draft.note.id)
                }
            }
            .coordinateSpace(name: "notes")
        }
    }
}

/// The box to type in, with the tags, where it goes and End now under it, as in the editor.
struct TakeNoteBox: View {
    @ObservedObject var draft: TakeNoteDraft
    @ObservedObject var kits: NoteKitStore
    let v: CGRect
    let keep: () -> Void
    let drop: () -> Void
    let end: () -> Void
    /// The strip under the box, in the window.
    @State private var strip = CGRect.zero
    @State private var place = CGRect.zero
    /// Where the box was when a drag of it began.
    @State private var from: CGRect?

    var body: some View {
        let r = draft.rect(in: v), twoLines = v.width < 580, room = NoteChips.size(tags: kits.kit.tags.count, twoLines: twoLines)
        let above = r.maxY + room.height > v.maxY, words = !draft.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        NoteField(text: $draft.text, picture: v.height, help: "Add a note while recording", stays: { strip.contains($0) || place.insetBy(dx: -NoteFrame.outside, dy: -NoteFrame.outside).contains($0) }, keep: keep, drop: drop)
            .frame(width: r.width, height: r.height)
            .glass(Kit.Corner.small)
            .background { GeometryReader { geo in Color.clear.onAppear { place = geo.frame(in: .global) }.onChange(of: geo.frame(in: .global)) { _, now in place = now } } }
            .overlay {
                NoteFrame(inside: r.minY - v.minY < NoteFrame.outside).gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("notes"))
                    .onChanged { g in
                        let was = from ?? r
                        from = was
                        draft.move(g.translation, from: was, in: v)
                    }
                    .onEnded { _ in from = nil })
            }
            .position(x: r.midX, y: r.midY)
        NoteChips(kit: kits.kit, note: draft.note, twoLines: twoLines, pick: { draft.note.tag = $0 }, place: { draft.note.placement = $0 }, style: { draft.note.transition = $0 },
                  end: .init(name: "End now", on: words, tip: words ? "The note stops at this moment of the take, and is kept. Recording goes on." : "Write the note first.", act: end))
            .background { GeometryReader { geo in Color.clear.onAppear { strip = geo.frame(in: .global) }.onChange(of: geo.frame(in: .global)) { _, now in strip = now } } }
            .position(x: min(max(r.midX, v.minX + room.width / 2), max(v.maxX - room.width / 2, v.midX)), y: above ? r.minY - room.height / 2 : r.maxY + room.height / 2)
    }
}

/// A note that is still on: its words in one small line where it is, until End now.
struct TakeNoteChip: View {
    let note: Note
    let v: CGRect
    /// To here, as shares of the picture, and whether the drag is over.
    var move: (CGPoint, Bool) -> Void = { _, _ in }
    let end: () -> Void
    @State private var from: CGRect?

    static let size = CGSize(width: 220, height: 26)

    private var rect: CGRect {
        CGRect(x: max(v.minX, min(v.minX + note.x * v.width, v.maxX - Self.size.width)), y: max(v.minY, min(v.minY + note.y * v.height, v.maxY - Self.size.height)), width: Self.size.width, height: Self.size.height)
    }

    var body: some View {
        HStack(spacing: 6) {
            Text(NoteText.line(note.text, width: 120)).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white).lineLimit(1).fixedSize()
            NoteEndButton(end: .init(name: "End now", on: true, tip: "The note stops at this moment of the take, and is kept. Recording goes on. Without it, the note lasts until the take ends.", act: end))
        }
        .padding(.leading, 9).padding(.trailing, 5).frame(height: Self.size.height)
        .glass(Self.size.height / 2)
        .fixedSize()
        .contentShape(Capsule())
        .pointer(.move)
        .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named("notes"))
            .onChanged { g in
                let was = from ?? rect
                from = was
                move(NotePlace.moved(was, g.translation, in: v), false)
            }
            .onEnded { g in
                move(NotePlace.moved(from ?? rect, g.translation, in: v), true)
                from = nil
            })
        .frame(width: Self.size.width, alignment: .leading)
        .position(x: rect.midX, y: rect.midY)
    }
}
