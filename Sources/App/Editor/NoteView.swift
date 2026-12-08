import Document
import Editing
import SwiftUI

extension Note.Tag {
    var label: String {
        switch self {
        case .photo: return "Photo"
        case .screenshot: return "Screenshot"
        case .logo: return "Logo"
        case .graphic: return "Graphic"
        case .headline: return "Headline"
        case .text: return "Text"
        case .broll: return "B-roll"
        case .sound: return "Sound"
        case .zoom: return "Zoom"
        }
    }

    /// One plain sentence, for a tooltip.
    var tip: String {
        switch self {
        case .photo: return "Put a photo here."
        case .screenshot: return "Show a web page, article or app."
        case .logo: return "Show a logo here."
        case .graphic: return "Show a drawing, chart or animation here."
        case .headline: return "Big words on the screen."
        case .text: return "Smaller words on the screen, such as a name or a caption."
        case .broll: return "Show other video here while you keep talking."
        case .sound: return "Add music or a sound effect here."
        case .zoom: return "Move in on something."
        }
    }

    /// Dark enough for white words on it.
    var color: Color {
        switch self {
        case .photo: return Color(red: 0.0, green: 0.5, blue: 0.55)
        case .screenshot: return Color(red: 0.15, green: 0.4, blue: 0.85)
        case .logo: return Color(red: 0.8, green: 0.4, blue: 0.0)
        case .graphic: return Color(red: 0.55, green: 0.3, blue: 0.8)
        case .headline: return Color(red: 0.85, green: 0.2, blue: 0.45)
        case .text: return Color(red: 0.4, green: 0.4, blue: 0.45)
        case .broll: return Color(red: 0.3, green: 0.3, blue: 0.8)
        case .sound: return Color(red: 0.15, green: 0.55, blue: 0.25)
        case .zoom: return Color(red: 0.6, green: 0.4, blue: 0.2)
        }
    }
}

/// What None means, for a tooltip.
let noTagTip = "Just a note. It still comes with the export, and whoever edits decides."

extension Optional where Wrapped == Note.Tag {
    var tipText: String { map(\.tip) ?? noTagTip }
}

/// Words in a note and on its bar. Typing and the finished note use the same, so the typed words don't move.
enum NoteText {
    static func size(_ picture: CGFloat) -> CGFloat { max(10, min(20, picture * 0.045)) }
    static func font(_ picture: CGFloat) -> NSFont { .systemFont(ofSize: size(picture), weight: .semibold) }
    static let padding = CGSize(width: 6, height: 3)

    /// How tall the box has to be for these words, with its padding.
    static func height(_ text: String, width: CGFloat, picture: CGFloat) -> CGFloat {
        let inner = max(width - padding.width * 2, 8)
        let words = text.isEmpty ? "A" : text
        let box = (words as NSString).boundingRect(with: CGSize(width: inner, height: CGFloat.greatestFiniteMagnitude), options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: [.font: font(picture)])
        // The field rounds each line up, so count the lines.
        let one = max(ceil(NSLayoutManager().defaultLineHeight(for: font(picture))), (size(picture) * 1.235).rounded())
        let lines = max(1, (box.height / NSLayoutManager().defaultLineHeight(for: font(picture))).rounded())
        return lines * one + padding.height * 2 + 2
    }

    /// One line that fits, with an ellipsis if it doesn't.
    static func line(_ text: String, width: CGFloat, size: CGFloat = 11) -> String {
        let one = text.replacingOccurrences(of: "\n", with: " ")
        let font = NSFont.systemFont(ofSize: size, weight: .semibold)
        func wide(_ s: String) -> CGFloat { (s as NSString).size(withAttributes: [.font: font]).width }
        guard wide(one) > width else { return one }
        var lo = 0, hi = one.count
        while lo < hi {
            let mid = (lo + hi + 1) / 2
            if wide(String(one.prefix(mid)) + "\u{2026}") <= width { lo = mid } else { hi = mid - 1 }
        }
        return lo == 0 ? "" : String(one.prefix(lo)).trimmingCharacters(in: .whitespaces) + "\u{2026}"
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
                if let typing, typing.id == n.id {
                    NoteBox(edit: edit, note: typing, v: v, typing: true)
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
    /// What is typed so far. The box is as tall as it needs to be for it.
    @State private var draft: String

    init(edit: EditorModel, note: Note, v: CGRect, typing: Bool) {
        self.edit = edit
        self.note = note
        self.v = v
        self.typing = typing
        _draft = State(initialValue: note.text)
    }

    private var on: Bool { edit.selection == .note(note.id) }
    private var twoLines: Bool { v.width < 510 }
    /// The room the tags take, with a little space.
    private var chips: CGSize { twoLines ? CGSize(width: 270, height: 44) : CGSize(width: 500, height: 26) }
    /// No room under it for the tags.
    private var above: Bool { rect.maxY + chips.height > v.maxY }

    /// Taller if the words need it, and inside the picture.
    private var rect: CGRect {
        let w = note.width * v.width
        var h = note.height * v.height, y = v.minY + note.y * v.height
        h = min(max(h, NoteText.height(typing ? draft : note.text, width: w, picture: v.height)), v.height)
        y = max(v.minY, min(y, v.maxY - h))
        return CGRect(x: v.minX + note.x * v.width, y: y, width: w, height: h)
    }
    private var color: Color { note.tag?.color ?? .yellow }
    private static let corners = [(0, 0), (1, 0), (0, 1), (1, 1)]

    private func place(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - v.minX) / v.width, y: (p.y - v.minY) / v.height) }

    var body: some View {
        let r = rect
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.8))
            RoundedRectangle(cornerRadius: 6).stroke(on || typing ? .white : color, style: StrokeStyle(lineWidth: on ? 2 : 1.5, dash: on ? [] : [5, 3]))
            if typing {
                NoteField(edit: edit, text: $draft, picture: v.height, height: r.height / v.height)
            } else {
                Text(note.text).font(.system(size: NoteText.size(v.height), weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, NoteText.padding.width).padding(.vertical, NoteText.padding.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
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
        .overlay(alignment: above ? .top : .bottom) {
            if on || typing {
                TagChips(tag: note.tag, twoLines: twoLines) { edit.tagNote(note.id, $0) }
                    .offset(x: min(max(r.midX, v.minX + chips.width / 2), max(v.maxX - chips.width / 2, v.midX)) - r.midX, y: above ? -chips.height : chips.height)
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

/// Return or clicking away keeps the words, Esc does not. Option or Shift Return starts a new line.
private struct NoteField: View {
    let edit: EditorModel
    @Binding var text: String
    let picture: CGFloat
    /// How tall the box is, as a share of the frame.
    let height: Double
    @FocusState private var focused: Bool
    @State private var clicks: Any?

    var body: some View {
        TextField("Write a note", text: $text, axis: .vertical)
            .lineLimit(1...40)
            .textFieldStyle(.plain).font(.system(size: NoteText.size(picture), weight: .semibold)).foregroundStyle(.white)
            .focused($focused)
            .padding(.horizontal, NoteText.padding.width).padding(.vertical, NoteText.padding.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onSubmit { edit.finishNote(text, height: height) }
            .onExitCommand { edit.cancelNote() }
            .onChange(of: focused) { _, now in if !now { edit.finishNote(text, height: height) } }
            .onAppear {
                focused = true
                clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                    let hit = event.window?.contentView.flatMap { $0.hitTest($0.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) }
                    if !(hit is NSText || hit is NSTextField) { DispatchQueue.main.async { edit.finishNote(text, height: height) } }
                    return event
                }
            }
            .onDisappear { if let clicks { NSEvent.removeMonitor(clicks) } }
            .howTo("Note")
    }
}

/// What a note asks for, one click each, with a tooltip on every one. A tag is set the moment the mouse goes down, so typing a note goes on.
struct TagChips: View {
    let tag: Note.Tag?
    var twoLines = false
    let pick: (Note.Tag?) -> Void

    var body: some View {
        let all: [Note.Tag?] = Note.Tag.allCases.map { Optional($0) } + [nil]
        VStack(spacing: 3) {
            ForEach(twoLines ? [0..<5, 5..<all.count] : [0..<all.count], id: \.lowerBound) { line in
                HStack(spacing: 3) { ForEach(line, id: \.self) { chip(all[$0]) } }
            }
        }
        .fixedSize()
        .padding(3).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 11))
    }

    private func chip(_ t: Note.Tag?) -> some View {
        let on = tag == t
        return Text(t?.label ?? "None").font(.system(size: 10, weight: .bold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(on ? (t?.color ?? Color.gray) : (t?.color ?? Color.gray).opacity(0.35), in: Capsule())
            .overlay(Capsule().stroke(.white, lineWidth: on ? 1.5 : 0))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !on { pick(t) } })
            .help(t.tipText)
            .accessibilityLabel(t?.label ?? "None")
    }
}

/// The same menu on the picture and on the Notes row.
struct NoteMenu: View {
    let edit: EditorModel
    let id: UUID

    var body: some View {
        let tag = edit.note(id)?.tag
        if edit.canEndNoteHere(id) { Button("End Here") { edit.endNoteHere(id) }.howTo("End a note") }
        Button("Edit Text") { edit.editNote(id) }.howTo("Note")
        Button("Duplicate") { edit.duplicateNote(id) }.howTo("Duplicate a note")
        Divider()
        // A menu may not show a tooltip, so each item says it in the item too.
        ForEach(Note.Tag.allCases, id: \.self) { t in
            Button { edit.tagNote(id, t) } label: { if tag == t { Label(t.label + ": " + t.tip, systemImage: "checkmark") } else { Text(t.label + ": " + t.tip) } }.help(t.tip).howTo("Tag a note")
        }
        Button { edit.tagNote(id, nil) } label: { if tag == nil { Label("None: " + noTagTip, systemImage: "checkmark") } else { Text("None: " + noTagTip) } }.help(noTagTip).howTo("Tag a note")
        Divider()
        Button("Delete Note") { edit.deleteNote(id) }.howTo("Delete a note")
    }
}

/// All the words of a note, on white, over its bar. It shows after a moment and never takes a click.
struct NoteTip: View {
    let note: Note
    /// Where the mouse came onto the row, and how wide the row is.
    let at: Double, width: Double
    @State private var shown = false

    private static let font = NSFont.systemFont(ofSize: 13)

    /// As wide as its words need, up to 320 and what fits in the row.
    static func cardWidth(_ text: String, row: Double) -> Double {
        let box = (text as NSString).boundingRect(with: CGSize(width: 304, height: CGFloat.greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: [.font: font])
        return min(max(ceil(box.width) + 20, 220), 320, max(row - 8, 80))
    }

    var body: some View {
        let w = Self.cardWidth(note.text, row: width)
        VStack(alignment: .leading, spacing: 4) {
            if let tag = note.tag {
                Text(tag.label).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1).background(tag.color, in: Capsule())
            }
            Text(note.text).font(.system(size: 13)).foregroundStyle(.black).fixedSize(horizontal: false, vertical: true)
            Text("Double-click to edit. Cmd or Shift and drag to move it. Right-click for more.").fixedSize(horizontal: false, vertical: true).font(.system(size: 10)).foregroundStyle(.gray)
        }
        .padding(8)
        .frame(width: w, alignment: .leading)
        .background(RoundedRectangle(cornerRadius: 6).fill(.white).shadow(color: .black.opacity(0.35), radius: 4, y: 2))
        .overlay(RoundedRectangle(cornerRadius: 6).stroke(.black.opacity(0.25), lineWidth: 1))
        .padding(.leading, min(max(at - w / 2, 4), max(width - w - 4, 4)))
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(false)
        .task(id: note.id) {
            shown = false
            try? await Task.sleep(for: .milliseconds(200))
            shown = true
        }
    }
}
