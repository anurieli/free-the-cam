import Document
import Editing
import SwiftUI

/// What None means, for a tooltip.
let noTagTip = "Just a note. It still comes with the export, and whoever edits decides."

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

extension Note.Placement {
    /// A small mark for the note's corner.
    var symbol: String {
        switch self {
        case .full: "arrow.up.left.and.arrow.down.right"
        case .beside: "rectangle.lefthalf.inset.filled"
        case .on: "person.crop.square"
        }
    }
}

extension Note {
    /// A note without an end lasts until the take ends.
    func shows(at t: Double) -> Bool { t >= start && (end.map { t < $0 } ?? true) }

    /// An export shows it longer than it is, because it is shorter than the shortest note the person set. Never one without an end.
    func isShort(_ minimum: Double, length: Double) -> Bool {
        guard minimum > 0, let end, start < length else { return false }
        return end - start < minimum - 0.001
    }

    /// Where an export has it end: as long as the shortest note, but not past the end of the take.
    func exportedEnd(_ minimum: Double, length: Double) -> Double? {
        guard let end, isShort(minimum, length: length) else { return nil }
        return min(start + minimum, length)
    }

    /// A new one around a place in the frame, kept inside it, and not exactly on top of one that shows then.
    static func new(at start: Double, x: Double, y: Double, beside others: [Note]) -> Note {
        var n = Note(start: start, x: 0, y: 0)
        n.x = min(max(x - n.width / 2, 0), 1 - n.width)
        n.y = min(max(y - n.height / 2, 0), 1 - n.height)
        for _ in 0..<12 where others.contains(where: { $0.shows(at: start) && abs($0.x - n.x) < 0.01 && abs($0.y - n.y) < 0.01 }) {
            n.x = n.x + 0.03 > 1 - n.width ? max(0, n.x - 0.06) : n.x + 0.03
            n.y = n.y + 0.03 > 1 - n.height ? max(0, n.y - 0.06) : n.y + 0.03
        }
        return n
    }

    /// With these words, and as tall as they need. nil: there are none, so there is no note.
    func saying(_ words: String, height: Double?) -> Note? {
        let words = words.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !words.isEmpty else { return nil }
        var n = self
        n.text = words
        n.fit(height: height)
        return n
    }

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
                    case .blur?, .note?, .layer?: edit.clearSelection()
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
                    NoteBox(edit: edit, note: typing, v: v, typing: true, canEnd: edit.canEndNoteHere(n.id))
                } else if n.shows(at: t) {
                    NoteBox(edit: edit, note: n, v: v, typing: false, canEnd: edit.canEndNoteHere(n.id))
                }
            }
            if let typing, edit.typingNew { NoteBox(edit: edit, note: typing, v: v, typing: true, canEnd: false) }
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
    @ObservedObject var kits: NoteKitStore
    let note: Note
    let v: CGRect
    let typing: Bool
    /// The playhead is past its start, so it can end there.
    let canEnd: Bool
    @State private var over = false
    /// What is typed so far. The box is as tall as it needs to be for it.
    @State private var draft: String

    init(edit: EditorModel, note: Note, v: CGRect, typing: Bool, canEnd: Bool) {
        self.edit = edit
        kits = edit.kits
        self.note = note
        self.v = v
        self.typing = typing
        self.canEnd = canEnd
        _draft = State(initialValue: note.text)
    }

    private var on: Bool { edit.selection == .note(note.id) }
    private var twoLines: Bool { v.width < 580 }
    /// The room the tags and the placements take, with a little space. A link in the small field takes less.
    private var chips: CGSize {
        if edit.linkNote == note.id { return CGSize(width: LinkField.width, height: 32) }
        return NoteChips.size(tags: kits.kit.tags.count, twoLines: twoLines)
    }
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
    private var color: Color { kits.kit.color(note.tag) }
    private static let corners = [(0, 0), (1, 0), (0, 1), (1, 1)]

    private func place(_ p: CGPoint) -> CGPoint { CGPoint(x: (p.x - v.minX) / v.width, y: (p.y - v.minY) / v.height) }

    var body: some View {
        let r = rect
        ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 6).fill(.black.opacity(0.8))
            RoundedRectangle(cornerRadius: 6).stroke(on || typing ? .white : color, style: StrokeStyle(lineWidth: on ? 2 : 1.5, dash: on ? [] : [5, 3]))
            if typing {
                NoteField(text: $draft, picture: v.height) { edit.finishNote(draft, height: r.height / v.height) } drop: { edit.cancelNote() }
            } else {
                Text(note.text).font(.system(size: NoteText.size(v.height), weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, NoteText.padding.width).padding(.vertical, NoteText.padding.height)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .clipped()
            }
            HStack(spacing: 3) {
                if let tag = note.tag {
                    Text(kits.kit.label(tag)).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                        .padding(.horizontal, 5).padding(.vertical, 1).background(color, in: Capsule())
                }
                // Small marks, so the badges never run into the X: where it goes, and a link.
                if note.placement != nil || note.link != nil {
                    HStack(spacing: 3) {
                        if let place = note.placement { Image(systemName: place.symbol) }
                        if note.link != nil { Image(systemName: "link") }
                    }
                    .font(.system(size: 9, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2).background(.gray.opacity(0.85), in: Capsule())
                }
            }
            .offset(x: 4, y: -7).allowsHitTesting(false)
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
                Group {
                    if edit.linkNote == note.id {
                        LinkField(edit: edit, id: note.id, link: note.link)
                    } else {
                        NoteChips(kit: kits.kit, note: note, twoLines: twoLines, pick: { edit.tagNote(note.id, $0) }, place: { edit.placeNote(note.id, $0) }, style: { edit.styleNote(note.id, $0) }, use: {
                            if typing { edit.finishNote(draft, height: r.height / v.height) }
                            edit.useTransitions([note.id])
                        }, link: {
                            // The words are kept, and the small field takes the typing.
                            if typing { edit.finishNote(draft, height: r.height / v.height) }
                            edit.editLink(note.id)
                        }, end: .init(name: "End here", on: canEnd, tip: canEnd ? "The note stops where the playhead is, and is kept." : "Play or move to where the note should stop, then click End here.") {
                            if typing { edit.finishNote(draft, height: r.height / v.height) }
                            edit.endNoteHere(note.id)
                        })
                    }
                }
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
struct NoteField: View {
    @Binding var text: String
    let picture: CGFloat
    var help = "Note"
    /// Clicks there, from the top left of the window, leave it open.
    var stays: (CGPoint) -> Bool = { _ in false }
    let keep: () -> Void
    let drop: () -> Void
    @FocusState private var focused: Bool
    @State private var clicks: Any?

    var body: some View {
        TextField("Write a note", text: $text, axis: .vertical)
            .lineLimit(1...40)
            .textFieldStyle(.plain).font(.system(size: NoteText.size(picture), weight: .semibold)).foregroundStyle(.white)
            .focused($focused)
            .padding(.horizontal, NoteText.padding.width).padding(.vertical, NoteText.padding.height)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .onSubmit(keep)
            .onExitCommand(perform: drop)
            .onChange(of: focused) { _, now in if !now { keep() } }
            .onAppear {
                focused = true
                clicks = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .keyDown]) { event in
                    if event.type == .keyDown { return Self.newLine(event) ? nil : event }
                    let hit = event.window?.contentView.flatMap { $0.hitTest($0.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) }
                    let at = event.locationInWindow, tall = event.window?.contentView?.bounds.height ?? 0
                    if !(hit is NSText || hit is NSTextField), !stays(CGPoint(x: at.x, y: tall - at.y)) { DispatchQueue.main.async(execute: keep) }
                    return event
                }
            }
            .onDisappear { if let clicks { NSEvent.removeMonitor(clicks) } }
            .howTo(help)
    }

    /// Shift Enter makes a new line. macOS only does it with Option, and would keep the note.
    static func newLine(_ event: NSEvent) -> Bool {
        guard event.keyCode == 36, event.modifierFlags.intersection([.shift, .option, .command, .control]) == .shift, let words = event.window?.firstResponder as? NSTextView else { return false }
        words.insertNewlineIgnoringFieldEditor(nil)
        return true
    }
}

/// What a note asks for, one click each, with a tooltip on every one. A tag is set the moment the mouse goes down, so typing a note goes on.
struct TagChips: View {
    let kit: NoteKit
    let tag: Note.Tag?
    var twoLines = false
    let pick: (Note.Tag?) -> Void

    /// How many chips are in a line.
    static func perLine(twoLines: Bool) -> Int { twoLines ? 6 : 11 }

    var body: some View {
        let all: [Note.Tag?] = kit.tags.map { Note.Tag($0.id) } + [nil], size = Self.perLine(twoLines: twoLines)
        VStack(alignment: .leading, spacing: 3) {
            ForEach(Array(stride(from: 0, to: all.count, by: size)), id: \.self) { from in
                HStack(spacing: 3) { ForEach(Array(from..<min(from + size, all.count)), id: \.self) { chip(all[$0]) } }
            }
        }
        .fixedSize()
    }

    private func chip(_ t: Note.Tag?) -> some View {
        let on = tag == t, color = kit.color(t) == .yellow ? Color.gray : kit.color(t), name = t.map { kit.label($0) } ?? "None"
        return Text(name).font(.system(size: 10, weight: .bold)).foregroundStyle(.white).lineLimit(1)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(on ? color : color.opacity(0.35), in: Capsule())
            .overlay(Capsule().stroke(.white, lineWidth: on ? 1.5 : 0))
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !on { pick(t) } })
            .help(kit.tip(t))
            .accessibilityLabel(name)
    }
}

/// The tags, and under them where the picture goes and the link, in one dark strip. Each is set the moment the mouse goes down.
struct NoteChips: View {
    let kit: NoteKit
    let note: Note
    var twoLines = false
    let pick: (Note.Tag?) -> Void
    let place: (Note.Placement?) -> Void
    /// On a Transition note, which is always the whole film, the styles are where the places are on the others.
    let style: (FilmTransition) -> Void
    /// Puts the transition on the film now. nil: not here.
    var use: (() -> Void)?
    /// nil: not here.
    var link: (() -> Void)?
    var end: End?

    /// The button that ends the note at this moment.
    struct End {
        let name: String, on: Bool, tip: String
        let act: () -> Void
    }

    /// The room the strip takes, with a little space.
    static func size(tags: Int, twoLines: Bool) -> CGSize {
        let lines = Int((Double(tags + 1) / Double(TagChips.perLine(twoLines: twoLines))).rounded(.up))
        return CGSize(width: twoLines ? 320 : 570, height: (lines <= 1 ? 26.0 : Double(lines) * 22) + (twoLines ? 45 : 25))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            TagChips(kit: kit, tag: note.tag, twoLines: twoLines, pick: pick)
            HStack(spacing: 3) {
                if note.isTransition {
                    ForEach(FilmTransition.allCases, id: \.self) { s in chip(s.name, s.meaning, note.look == s) { style(s) } }
                } else {
                    ForEach(Note.Placement.allCases, id: \.self) { p in chip(p.name, p.meaning, note.placement == p) { place(p) } }
                    chip(Note.Placement.youDecide, Note.Placement.youDecideMeaning, note.placement == nil) { place(nil) }
                }
                if !twoLines { line; more }
            }
            // A small picture has no room for it all in one row.
            if twoLines { HStack(spacing: 3) { more } }
        }
        .fixedSize()
        .padding(3).background(.black.opacity(0.7), in: RoundedRectangle(cornerRadius: 11))
    }

    private var line: some View { Rectangle().fill(.white.opacity(0.35)).frame(width: 1, height: 12).padding(.horizontal, 2) }

    @ViewBuilder private var more: some View {
        if note.isTransition {
            if let use { chip("Use now", "Puts it on the film, from where this note starts to where it ends. The note goes away. Undo brings it back.", false, symbol: "checkmark", use) }
        } else if let link { chip("Link", note.link ?? "Add the web address of an article or photo to show here.", note.link != nil, symbol: "link", link) }
        if let end {
            if link != nil { line }
            NoteEndButton(end: end)
        }
    }

    private func chip(_ name: String, _ tip: String, _ on: Bool, symbol: String? = nil, _ act: @escaping () -> Void) -> some View {
        HStack(spacing: 3) {
            if let symbol { Image(systemName: symbol).font(.system(size: 9, weight: .bold)) }
            Text(name).font(.system(size: 10, weight: .bold)).lineLimit(1)
        }
        .foregroundStyle(on ? Color.black : Color.white)
        .padding(.horizontal, 6).padding(.vertical, 2)
        .background(on ? Color.white : Color.white.opacity(0.18), in: Capsule())
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 0).onChanged { _ in if !on || symbol != nil { act() } })
        .help(tip)
        .accessibilityLabel(name)
    }
}

/// Ends a note at this moment. Not the keyboard's, so typing and the recording keys are left alone.
struct NoteEndButton: View {
    let end: NoteChips.End

    var body: some View {
        Button(action: end.act) {
            HStack(spacing: 3) {
                Image(systemName: "stop.fill").font(.system(size: 8, weight: .bold))
                Text(end.name).font(.system(size: 10, weight: .bold)).lineLimit(1)
            }
            .foregroundStyle(.white).padding(.horizontal, 7).padding(.vertical, 2)
            .background(Kit.stop, in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).focusable(false).fixedSize()
        .disabled(!end.on).opacity(end.on ? 1 : 0.45)
        .help(end.tip)
    }
}

/// One small line for a note's link, in place of the chips. Enter keeps it, Esc leaves it as it was, and empty takes it off.
struct LinkField: View {
    let edit: EditorModel
    let id: UUID
    let link: String?
    @State private var text: String
    @State private var bad = false
    @State private var over = false
    @FocusState private var focused: Bool

    static let width: CGFloat = 330

    init(edit: EditorModel, id: UUID, link: String?) {
        self.edit = edit
        self.id = id
        self.link = link
        _text = State(initialValue: link ?? "")
    }

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "link").font(.system(size: 11, weight: .bold)).foregroundStyle(.white)
            TextField("Web address of the article or photo", text: $text)
                .textFieldStyle(.plain).font(.system(size: 12)).foregroundStyle(.white)
                .focused($focused)
                .onSubmit { keep() }
                .onExitCommand { over = true; edit.closeLink() }
                .onChange(of: text) { _, _ in bad = false }
                .onChange(of: focused) { _, now in if !now, !over { keep(quiet: true) } }
                .help("Paste the web address of the article or photo to show here. Empty takes the link off.")
            if bad { Text("Not a web address").font(.system(size: 10, weight: .bold)).foregroundStyle(.red.opacity(0.9)).fixedSize() }
        }
        .padding(.horizontal, 10).padding(.vertical, 6)
        .frame(width: Self.width)
        .background(.black.opacity(0.85), in: Capsule())
        .overlay(Capsule().stroke(bad ? Color.red : Color.white.opacity(0.6), lineWidth: 1).allowsHitTesting(false))
        .onAppear { focused = true }
    }

    private func keep(quiet: Bool = false) {
        if edit.setLink(id, text) { over = true; return }
        if quiet { over = true; edit.closeLink() } else { bad = true }
    }
}

/// The same menu on the picture and on the Notes row.
struct NoteMenu: View {
    let edit: EditorModel
    let id: UUID

    var body: some View {
        let tag = edit.note(id)?.tag, place = edit.note(id)?.placement, link = edit.note(id)?.link, kit = edit.kits.kit
        if edit.canEndNoteHere(id) { Button("End Here") { edit.endNoteHere(id) }.howTo("End a note") }
        Button("Edit Text") { edit.editNote(id) }.howTo("Note")
        Button("Duplicate") { edit.duplicateNote(id) }.howTo("Duplicate a note")
        Divider()
        // A menu may not show a tooltip, so each item says it in the item too.
        ForEach(kit.tags) { t in
            let words = t.name + ": " + t.meaning
            Button { edit.tagNote(id, Note.Tag(t.id)) } label: { if tag?.rawValue == t.id { Label(words, systemImage: "checkmark") } else { Text(words) } }.help(t.meaning).howTo("Tag a note")
        }
        Button { edit.tagNote(id, nil) } label: { if tag == nil { Label("None: " + noTagTip, systemImage: "checkmark") } else { Text("None: " + noTagTip) } }.help(noTagTip).howTo("Tag a note")
        Divider()
        if let n = edit.note(id), n.isTransition {
            Button("Use Transition Now") { edit.useTransitions([id]) }.howTo("Transition")
            Menu("Transition Style") {
                ForEach(FilmTransition.allCases, id: \.self) { s in
                    Button { edit.styleNote(id, s) } label: { if n.look == s { Label(s.name + ": " + s.meaning, systemImage: "checkmark") } else { Text(s.name + ": " + s.meaning) } }.help(s.meaning)
                }
            }.howTo("Transition")
        }
        // A menu may not show a tooltip, so each item says it in the item too.
        Menu("Where It Goes") {
            ForEach(Note.Placement.allCases, id: \.self) { p in
                Button { edit.placeNote(id, p) } label: { if place == p { Label(p.name + ": " + p.meaning, systemImage: "checkmark") } else { Text(p.name + ": " + p.meaning) } }.help(p.meaning)
            }
            Button { edit.placeNote(id, nil) } label: { if place == nil { Label(Note.Placement.youDecide + ": " + Note.Placement.youDecideMeaning, systemImage: "checkmark") } else { Text(Note.Placement.youDecide + ": " + Note.Placement.youDecideMeaning) } }
        }.howTo("Where a note goes")
        Button(link == nil ? "Add Link..." : "Change Link...") { edit.editLink(id) }.howTo("Link a note")
        if link != nil { Button("Remove Link") { edit.setLink(id, "") }.howTo("Link a note") }
        Divider()
        Button("Delete Note") { edit.deleteNote(id) }.howTo("Delete a note")
    }
}

/// All the words of a note, on white, over its bar. It shows after a moment and never takes a click.
struct NoteTip: View {
    let note: Note
    let kit: NoteKit
    /// How long the take is, to tell if the note is shorter than the shortest.
    var length: Double = .infinity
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
                Text(kit.label(tag)).font(.system(size: 10, weight: .bold)).foregroundStyle(.white)
                    .padding(.horizontal, 6).padding(.vertical, 1).background(kit.color(tag), in: Capsule())
            }
            Text(note.text).font(.system(size: 13)).foregroundStyle(.black).fixedSize(horizontal: false, vertical: true)
            if note.isTransition { Label(note.look.name, systemImage: "rectangle.split.1x2").font(.system(size: 11)).foregroundStyle(.black.opacity(0.7)) }
            else if let place = note.placement { Label(place.name, systemImage: "rectangle.on.rectangle").font(.system(size: 11)).foregroundStyle(.black.opacity(0.7)) }
            if let link = note.link { Label(link, systemImage: "link").font(.system(size: 11)).foregroundStyle(.black.opacity(0.7)).lineLimit(1).truncationMode(.middle) }
            if note.isShort(kit.minimumNoteLength, length: length) {
                Text("Short note: it will last \(kit.minimumText) in exports. This note itself is not changed.").font(.system(size: 11, weight: .medium)).foregroundStyle(.black.opacity(0.75)).fixedSize(horizontal: false, vertical: true)
            }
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
