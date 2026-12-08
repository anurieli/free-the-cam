import Document
import Editing
import SwiftUI

extension Note.Tag {
    var label: String {
        switch self {
        case .photo: return "Photo"
        case .logo: return "Logo"
        case .headline: return "Headline"
        case .text: return "Text"
        case .broll: return "B-roll"
        }
    }

    var color: Color {
        switch self {
        case .photo: return .teal
        case .logo: return .orange
        case .headline: return .pink
        case .text: return .gray
        case .broll: return .indigo
        }
    }
}

extension Note {
    /// A note without an end lasts until the take ends.
    func shows(at t: Double) -> Bool { t >= start && (end.map { t < $0 } ?? true) }

    /// Which row each note is on, so none overlap on the timeline.
    static func rows(_ notes: [Note], length: Double) -> [(note: Note, row: Int)] {
        var ends: [Double] = []
        return notes.sorted { $0.start < $1.start }.map { n in
            let row = ends.firstIndex { $0 <= n.start } ?? ends.count
            if row == ends.count { ends.append(0) }
            ends[row] = n.end ?? max(length, n.start)
            return (n, row)
        }
    }

    static let smallest = 0.04

    /// A corner (0 or 1 across, 0 or 1 down) dragged to a place in the frame.
    mutating func resize(corner gx: Int, _ gy: Int, to p: CGPoint) {
        let px = min(max(Double(p.x), 0), 1), py = min(max(Double(p.y), 0), 1)
        let x2 = x + width, y2 = y + height
        if gx == 0 { x = min(px, x2 - Self.smallest); width = x2 - x } else { width = max(px - x, Self.smallest) }
        if gy == 0 { y = min(py, y2 - Self.smallest); height = y2 - y } else { height = max(py - y, Self.smallest) }
    }
}

/// Where the picture is, in a view this big.
func pictureRect(_ frame: CGSize, in size: CGSize) -> CGRect {
    guard frame.width > 0, frame.height > 0 else { return .zero }
    let k = min(size.width / frame.width, size.height / frame.height)
    let w = frame.width * k, h = frame.height * k
    return CGRect(x: (size.width - w) / 2, y: (size.height - h) / 2, width: w, height: h)
}

/// Under the other layers: a click plays or pauses, a double-click starts a note.
struct NoteClicks: View {
    @ObservedObject var edit: EditorModel
    /// Before the first click of two. That one plays or pauses right away, without waiting for a second.
    @State private var first: (when: Date, playing: Bool, at: Double?) = (.distantPast, false, nil)

    var body: some View {
        GeometryReader { geo in
            Color.clear.contentShape(Rectangle())
                .simultaneousGesture(SpatialTapGesture(count: 2).onEnded { g in
                    guard edit.blurTool == nil, edit.typing == nil else { return }
                    let v = pictureRect(edit.frameSize, in: geo.size)
                    guard v.width > 1, v.contains(g.location) else { return }
                    edit.pause()
                    if !first.playing, let at = first.at { edit.seek(at) }
                    edit.addNote(x: (g.location.x - v.minX) / v.width, y: (g.location.y - v.minY) / v.height, playing: first.playing)
                })
                .simultaneousGesture(TapGesture().onEnded {
                    guard edit.typing == nil else { return }
                    if Date().timeIntervalSince(first.when) > NSEvent.doubleClickInterval { first = (Date(), edit.playing, edit.head.inside == 0 ? edit.head.time : nil) }
                    guard Date().timeIntervalSince(edit.notedAt) > 0.4 else { return }
                    switch edit.selection {
                    case .blur?, .note?: edit.clearSelection()
                    default: edit.togglePlay()
                    }
                })
        }
    }
}

/// Over the picture: the notes that are on now, to move, resize and type into.
struct NoteLayer: View {
    @ObservedObject var edit: EditorModel

    var body: some View {
        GeometryReader { geo in
            let v = pictureRect(edit.frameSize, in: geo.size)
            if v.width > 1, !edit.original {
                NoteSet(edit: edit, head: edit.head, v: v)
                    .frame(width: geo.size.width, height: geo.size.height, alignment: .topLeading)
                    .coordinateSpace(name: "notes")
            }
        }
    }
}

/// Watches only the playhead, so the rest of the editor isn't redrawn as it moves.
private struct NoteSet: View {
    @ObservedObject var edit: EditorModel
    @ObservedObject var head: Playhead
    let v: CGRect

    var body: some View {
        let t = head.recorded, typing = edit.typing
        ZStack(alignment: .topLeading) {
            ForEach(edit.timeline.notes ?? []) { n in
                if typing?.id == n.id {
                    NoteBox(edit: edit, note: n, v: v, typing: true)
                } else if n.shows(at: t) {
                    NoteBox(edit: edit, note: n, v: v, typing: false)
                }
            }
            if let typing, edit.typingNew { NoteBox(edit: edit, note: typing, v: v, typing: true) }
            if (edit.timeline.notes ?? []).filter({ $0.shows(at: t) }).count >= 2 {
                Button { edit.clearScreen() } label: {
                    Text("Clear screen").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 10).padding(.vertical, 4).background(.black.opacity(0.8), in: Capsule())
                        .overlay(Capsule().stroke(.white.opacity(0.6), lineWidth: 1))
                }
                .buttonStyle(.plain).focusable(false)
                .fixedSize()
                .position(x: v.maxX - 54, y: v.minY + 18)
                .howTo("Clear screen")
            }
        }
    }
}

private struct NoteBox: View {
    @ObservedObject var edit: EditorModel
    let note: Note
    let v: CGRect
    let typing: Bool
    @State private var over = false

    private var on: Bool { edit.selection == .note(note.id) }
    private var rect: CGRect { CGRect(x: v.minX + note.x * v.width, y: v.minY + note.y * v.height, width: note.width * v.width, height: note.height * v.height) }
    private var color: Color { note.tag?.color ?? .yellow }
    private static let corners = [(0, 0), (1, 0), (0, 1), (1, 1)]

    private func place(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - v.minX) / v.width, y: (p.y - v.minY) / v.height) }

    var body: some View {
        let r = rect
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.8))
            RoundedRectangle(cornerRadius: 6).stroke(on || typing ? .white : color, style: StrokeStyle(lineWidth: on ? 2 : 1.5, dash: on ? [] : [5, 3]))
            if typing {
                NoteField(edit: edit, text: note.text)
            } else {
                Text(note.text).font(.system(size: max(10, min(20, r.height * 0.4)), weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(3).minimumScaleFactor(0.6)
                    .padding(.horizontal, 6).padding(.vertical, 3)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
            if let tag = note.tag {
                Text(tag.label).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 1).background(tag.color, in: Capsule())
                    .offset(x: 4, y: -7).allowsHitTesting(false)
            }
        }
        .frame(width: r.width, height: r.height)
        .contentShape(Rectangle())
        .overlay { if on, !typing { handles(r) } }
        .overlay(alignment: .topTrailing) {
            if (on || over) && !typing {
                Button { edit.endNote(note.id) } label: {
                    Image(systemName: "xmark").font(.system(size: 9, weight: .heavy)).foregroundStyle(.white)
                        .frame(width: 18, height: 18).background(.red, in: Circle())
                }
                .buttonStyle(.plain).focusable(false)
                .offset(x: 6, y: -6)
                .howTo("End a note")
            }
        }
        .position(x: r.midX, y: r.midY)
        .onHover { over = $0 }
        .gesture(typing ? nil : DragGesture(minimumDistance: 3, coordinateSpace: .named("notes"))
            .onChanged { g in
                edit.selection = .note(note.id)
                edit.dragNote(note.id) {
                    $0.x = min(max($0.x + g.translation.width / v.width, 0), 1 - $0.width)
                    $0.y = min(max($0.y + g.translation.height / v.height, 0), 1 - $0.height)
                }
            }
            .onEnded { _ in edit.endDrag("Move Note") })
        .onTapGesture(count: 2) { if !typing { edit.editNote(note.id) } }
        .onTapGesture { if !typing { edit.selection = .note(note.id) } }
        .pointer(typing ? nil : .move)
        .contextMenu { if !typing { NoteMenu(edit: edit, id: note.id) } }
        .howTo("Note")
    }

    private func handles(_ r: CGRect) -> some View {
        ZStack {
            ForEach(Self.corners.indices, id: \.self) { i in
                let (gx, gy) = Self.corners[i]
                Circle().fill(.white).frame(width: 10, height: 10).shadow(radius: 2)
                    .frame(width: 18, height: 18).contentShape(Rectangle())
                    .highPriorityGesture(DragGesture(minimumDistance: 0, coordinateSpace: .named("notes"))
                        .onChanged { g in
                            let p = place(g.location)
                            edit.dragNote(note.id) { $0.resize(corner: gx, gy, to: p) }
                        }
                        .onEnded { _ in edit.endDrag("Resize Note") })
                    .pointer(.resize(Double(gx), Double(gy)))
                    .position(x: gx == 0 ? 0 : r.width, y: gy == 0 ? 0 : r.height)
            }
        }
    }
}

/// Return or clicking away keeps the words, Esc does not.
private struct NoteField: View {
    let edit: EditorModel
    @State var text: String
    @FocusState private var focused: Bool
    @State private var clicks: Any?

    var body: some View {
        TextField("Write a note", text: $text)
            .textFieldStyle(.plain).font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
            .focused($focused)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .onSubmit { edit.finishNote(text) }
            .onExitCommand { edit.cancelNote() }
            .onChange(of: focused) { _, now in if !now { edit.finishNote(text) } }
            .onAppear {
                focused = true
                clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                    let hit = event.window?.contentView.flatMap { $0.hitTest($0.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) }
                    if !(hit is NSText || hit is NSTextField) { DispatchQueue.main.async { edit.finishNote(text) } }
                    return event
                }
            }
            .onDisappear { if let clicks { NSEvent.removeMonitor(clicks) } }
            .howTo("Note")
    }
}

struct NoteMenu: View {
    let edit: EditorModel
    let id: UUID

    var body: some View {
        let tag = edit.note(id)?.tag
        Button("Edit Text") { edit.editNote(id) }.howTo("Note")
        Button("End Here") { edit.endNote(id) }.howTo("End a note")
        Divider()
        ForEach(Note.Tag.allCases, id: \.self) { t in
            Button { edit.tagNote(id, t) } label: { if tag == t { Label(t.label, systemImage: "checkmark") } else { Text(t.label) } }.howTo("Tag a note")
        }
        Button { edit.tagNote(id, nil) } label: { if tag == nil { Label("None", systemImage: "checkmark") } else { Text("None") } }.howTo("Tag a note")
        Divider()
        Button("Delete Note") { edit.deleteNote(id) }.howTo("Delete a note")
    }
}
