import AppKit
import Combine
import Document
import Editing
import SwiftUI
import Transcription

struct TranscriptPanel: View {
    let model: AppModel
    @ObservedObject var edit: EditorModel
    @State private var search = ""
    @State private var matches: [Range<Int>] = []
    @State private var match = 0
    @State private var fillers = false
    @AppStorage("editPanel") private var panel = "cuts"
    @AppStorage("transcript.size") private var size = 15.0
    private static let sizes = 9.0...40.0
    @FocusState private var searching: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            switch edit.words {
            case .waiting: hint("Opening...")
            case .working:
                HStack(spacing: 8) { ProgressView().controlSize(.small); hint("Listening to your take...") }
            case .ask:
                hint("Read your take as text, and cut it by deleting words. It happens on this Mac. The first time, the Mac downloads Apple's English speech model.")
                Button("Make transcript") { edit.transcribe() }.focusable(false).howTo("Make transcript")
            case let .failed(why):
                hint(why)
                Button("Try again") { edit.transcribe() }.focusable(false).howTo("Make transcript")
            case .ready(let words) where words.isEmpty: hint("No speech found in this take. Was the right mic picked?")
            case .ready(let words): tools(words)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func hint(_ text: String) -> some View { Text(text).font(.callout).foregroundStyle(.secondary) }

    @ViewBuilder private func tools(_ words: [Word]) -> some View {
        HStack(spacing: 8) {
            TextField("Search", text: $search)
                .textFieldStyle(.roundedBorder).focused($searching).howTo("Search")
                .onChange(of: search) {
                    matches = Transcript.find(search, in: words)
                    show(0)
                }
                .onSubmit { show(match + 1); searching = matches.count > 1 }
                .onExitCommand { search = ""; searching = false }
            TextSizeButtons(help: "Transcript text size", size: $size, range: Self.sizes, smaller: { resize(-1) }, larger: { resize(1) })
        }
        if !search.isEmpty { hint(matches.isEmpty ? "Not found" : "\(match + 1) of \(matches.count). Return for the next one.") }
        Flow {
            Button("Clean up...") {
                edit.show(.suggested)
                panel = "cuts"
            }
            .howTo("Clean up")
            Button("Remove filler words...") { fillers = true }
                .howTo("Remove filler words")
                .popover(isPresented: $fillers, arrowEdge: .leading) { FillerList(edit: edit, words: words) { fillers = false } }
        }
        .focusable(false)
        TranscriptText(edit: edit, words: words, size: size)
        Text("Click a word to go there. Select words and press Delete to cut them. Click a cut word to put it back.")
            .font(.system(size: 11)).foregroundStyle(.secondary)
    }

    private func resize(_ way: Double) {
        size = min(max(size + way * (size < 16 || size == 16 && way < 0 ? 1 : 2), Self.sizes.lowerBound), Self.sizes.upperBound)
    }

    private func show(_ n: Int) {
        guard !matches.isEmpty else { return }
        match = n % matches.count
        edit.wordPick = matches[match]
        edit.goToPick()
    }
}

struct FillerList: View {
    let edit: EditorModel
    let words: [Word]
    let close: () -> Void
    @State private var on: Set<Int> = []
    @State private var found: [Transcript.Filler] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(found.isEmpty ? "No filler words found" : "Cut these?").font(.headline)
            if !found.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(found) { filler in
                            Toggle(isOn: Binding(get: { on.contains(filler.id) }, set: { if $0 { on.insert(filler.id) } else { on.remove(filler.id) } })) {
                                line(filler)
                            }
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(300, CGFloat(found.count) * 26))
            }
            HStack {
                Spacer()
                Button(found.isEmpty ? "Close" : "Cancel", action: close)
                if !found.isEmpty {
                    Button("Cut \(on.count)") {
                        edit.cut(found.filter { on.contains($0.id) }.map(\.words), why: "Filler")
                        close()
                    }
                    .disabled(on.isEmpty)
                }
            }
        }
        .padding(16).frame(width: 340)
        .onAppear {
            found = Transcript.fillers(in: words).filter { f in !f.words.allSatisfy { edit.timeline.isCut(words[$0]) } }
            on = Set(found.filter(\.sure).map(\.id))
        }
    }

    private func line(_ f: Transcript.Filler) -> Text {
        func text(_ r: Range<Int>) -> String { words[r].map(\.text).joined(separator: " ") }
        let before = max(0, f.words.lowerBound - 3)..<f.words.lowerBound, after = f.words.upperBound..<min(words.count, f.words.upperBound + 3)
        return Text(text(before) + " ").foregroundStyle(.secondary) + Text(text(f.words)).bold() + Text(" " + text(after)).foregroundStyle(.secondary)
    }
}

/// The words, as text that can be selected but not typed in.
struct TranscriptText: NSViewRepresentable {
    @ObservedObject var edit: EditorModel
    let words: [Word]
    let size: Double

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeNSView(context: Context) -> NSScrollView {
        let scroll = NSScrollView()
        let storage = NSTextStorage(), layout = NSLayoutManager()
        let box = NSTextContainer(size: NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude))
        storage.addLayoutManager(layout)
        layout.addTextContainer(box)
        context.coordinator.storage = storage
        let text = WordsView(frame: .zero, textContainer: box)
        text.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: .greatestFiniteMagnitude)
        text.isEditable = false
        text.isVerticallyResizable = true
        text.autoresizingMask = .width
        text.drawsBackground = false
        text.textContainerInset = NSSize(width: 2, height: 6)
        text.textContainer?.widthTracksTextView = true
        text.delegate = context.coordinator
        text.setAccessibilityLabel("Transcript")
        scroll.documentView = text
        scroll.hasVerticalScroller = true
        scroll.drawsBackground = false
        context.coordinator.view = text
        return scroll
    }

    func updateNSView(_ scroll: NSScrollView, context: Context) { context.coordinator.update(edit, words, size) }

    @MainActor
    final class Coordinator: NSObject, NSTextViewDelegate {
        weak var view: WordsView?
        /// The view does not keep it.
        var storage: NSTextStorage?
        private weak var edit: EditorModel?
        private var words: [Word] = []
        private var places: [NSRange] = []
        private var timeline: Timeline?
        private var current: Int?
        private var size = 0.0
        private var follow: AnyCancellable?
        private var updating = false

        func update(_ edit: EditorModel, _ words: [Word], _ size: Double) {
            guard let view else { return }
            updating = true
            defer { updating = false }
            if self.edit !== edit {
                self.edit = edit
                timeline = nil
                follow = edit.head.$time.sink { [weak self] _ in MainActor.assumeIsolated { self?.moved() } }
                view.onClick = { [weak self] in self?.clicked($0) }
            }
            if self.words != words {
                self.words = words
                let all = NSMutableString()
                places = words.enumerated().map { i, word in
                    if i > 0 { all.append(word.start - words[i - 1].end > 0.8 || word.cut != words[i - 1].cut ? "\n\n" : " ") }
                    let at = all.length
                    all.append(word.text)
                    return NSRange(location: at, length: all.length - at)
                }
                view.textStorage?.setAttributedString(NSAttributedString(string: all as String))
                timeline = nil
                current = nil
            }
            if timeline?.cuts != edit.timeline.cuts || self.size != size {
                let resized = self.size != 0 && self.size != size
                timeline = edit.timeline
                self.size = size
                paint()
                // Keep the place, or the text jumps.
                if resized, let current, current < places.count { view.scrollRangeToVisible(places[current]) }
            }
            let want = edit.wordPick.map(range) ?? NSRange(location: min(view.selectedRange().location, view.string.utf16.count), length: 0)
            if view.selectedRange() != want {
                view.setSelectedRange(want)
                if edit.wordPick != nil { view.scrollRangeToVisible(want) }
            }
        }

        private func range(_ picked: Range<Int>) -> NSRange {
            guard !picked.isEmpty, picked.upperBound <= places.count else { return NSRange(location: 0, length: 0) }
            return NSUnionRange(places[picked.lowerBound], places[picked.upperBound - 1])
        }

        private func paint() {
            guard let storage = view?.textStorage, let timeline else { return }
            storage.beginEditing()
            storage.setAttributes([.font: NSFont.systemFont(ofSize: size), .foregroundColor: NSColor.labelColor], range: NSRange(location: 0, length: storage.length))
            for (word, place) in zip(words, places) where timeline.isCut(word) {
                storage.addAttributes([.foregroundColor: NSColor.tertiaryLabelColor, .strikethroughStyle: NSUnderlineStyle.single.rawValue], range: place)
            }
            storage.endEditing()
            mark(current)
        }

        private func mark(_ index: Int?) {
            guard let view, let layout = view.layoutManager else { return }
            layout.removeTemporaryAttribute(.backgroundColor, forCharacterRange: NSRange(location: 0, length: view.string.utf16.count))
            if let index, index < places.count {
                layout.addTemporaryAttribute(.backgroundColor, value: NSColor.systemGreen.withAlphaComponent(0.45), forCharacterRange: places[index])
            }
        }

        private func moved() {
            let new = edit?.currentWord
            guard new != current, new ?? 0 < places.count else { return }
            current = new
            mark(new)
            if let new, edit?.playing == true { view?.scrollRangeToVisible(places[new]) }
        }

        private func clicked(_ character: Int) {
            guard let edit, let i = places.firstIndex(where: { NSLocationInRange(character, $0) }) else { return }
            let word = words[i]
            if edit.timeline.isCut(word) { edit.restoreWord(i) }
            edit.go(to: word)
        }

        func textViewDidChangeSelection(_ notification: Notification) {
            guard !updating, let view, let edit else { return }
            let r = view.selectedRange()
            let hit = r.length == 0 ? [] : places.indices.filter { NSIntersectionRange(places[$0], r).length > 0 }
            let picked = hit.first.map { $0..<hit.last! + 1 }
            if edit.wordPick != picked { edit.wordPick = picked }
        }
    }
}

/// Keys go to the editor as usual. See `AppModel.ours`.
final class WordsView: NSTextView {
    var onClick: ((Int) -> Void)?

    override func mouseDown(with event: NSEvent) {
        super.mouseDown(with: event)  // returns when the mouse is let go
        guard selectedRange().length == 0, event.clickCount == 1, let layout = layoutManager, let box = textContainer else { return }
        var p = convert(event.locationInWindow, from: nil)
        p.x -= textContainerOrigin.x
        p.y -= textContainerOrigin.y
        let glyph = layout.glyphIndex(for: p, in: box)
        guard layout.boundingRect(forGlyphRange: NSRange(location: glyph, length: 1), in: box).contains(p) else { return }
        onClick?(layout.characterIndexForGlyph(at: glyph))
    }
}
