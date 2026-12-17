import Document
import Editing
import Render
import SwiftUI

extension EditorModel {
    var captions: [Layer] { (timeline.layers ?? []).filter { $0.isUsable && $0.kind == .caption } }
    var pictureAspect: Double {
        let s = frameSize == .zero ? frame.size(camera: CGSize(width: max(take.width, 1), height: max(take.height, 1))) : frameSize
        return s.width / max(s.height, 1)
    }

    func look(of l: Layer) -> CaptionLook { .init(show: l.showsWords ?? .word, size: l.textSize, style: l.style ?? CaptionStyle(nil).rawValue) }

    /// Captions for everything that is said, in one undo.
    func addCaptions(_ look: CaptionLook, at place: CaptionPlace = .bottom) {
        let new = timeline.captions(from: said, look: look, aspect: pictureAspect, length: length) { timeline.isCut($0) }
        guard !new.isEmpty else { return }
        find(place, for: new) { e, boxes in e.change("Add Captions") { $0.addLayers(new); $0.place(boxes) } }
    }

    /// Every caption in one look, in one undo. `place` nil: each stays around where it was.
    func lookOfAllCaptions(_ look: CaptionLook, at place: CaptionPlace? = nil) {
        let all = captions.map { l in var l = l; look.put(on: &l, aspect: pictureAspect); return l }, aspect = pictureAspect
        func put(_ e: EditorModel, _ boxes: [String: Layer.Box]) {
            e.change("Change All Captions") { t in
                for l in all { t.changeLayer(l.id) { look.put(on: &$0, aspect: aspect) } }
                t.place(boxes)
            }
        }
        guard let place else { return put(self, [:]) }
        find(place, for: all, then: put)
    }

    /// One caption, at once.
    func placeCaption(_ id: String, at place: CaptionPlace) {
        guard let l = captions.first(where: { $0.id == id }) else { return }
        find(place, for: [l]) { e, boxes in e.change("Move Caption") { $0.place(boxes) } }
    }

    func putAllCaptions(where id: String) { change("Put All Captions Here") { $0.putCaptions(where: id) } }

    /// Works out where they go. When the person has to be found first, that is done in the background, and what is done with it comes after.
    private func find(_ place: CaptionPlace, for new: [Layer], then go: @escaping (EditorModel, [String: Layer.Box]) -> Void) {
        let aspect = pictureAspect
        stopPlacing()
        guard place.needsFace, let media, media.hasPicture, timeline.pictureOn else { return go(self, Timeline.boxes(place, for: new, aspect: aspect)) }
        placing = 0
        laying.placing = Task { [weak self, faces = laying.faces, t = timeline] in
            let scenes = try? await faces.scenes(for: new, in: t, media) { done in Task { @MainActor [weak self] in if self?.placing != nil { self?.placing = done } } }
            // Not in the middle of something being dragged.
            while !Task.isCancelled, let self, !self.closed, !self.isSettled { try? await Task.sleep(for: .milliseconds(100)) }
            guard let self, !self.closed, !Task.isCancelled else { return }
            self.placing = nil
            go(self, Timeline.boxes(place, for: new, aspect: aspect, scenes: scenes ?? [:]))
        }
    }

    func stopPlacing() {
        laying.placing?.cancel()
        laying.placing = nil
        if placing != nil { placing = nil }
    }
}

/// In Overlays: pick how captions look and where they go, then one click puts them on the whole video.
struct CaptionMaker: View {
    @ObservedObject var edit: EditorModel
    @AppStorage("captionShow") private var show = CaptionShow.word.rawValue
    @AppStorage("captionSize") private var size = CaptionSize.medium.rawValue
    @AppStorage("captionStyle") private var style = CaptionStyle.editorial.rawValue
    @AppStorage("captionPlace") private var place = CaptionPlace.smart.rawValue
    /// For captions that are there already. Empty: they stay where they are, also the ones that were moved by hand.
    @State private var moveTo = ""

    private var look: CaptionLook { .init(show: .init(rawValue: show) ?? .word, size: .init(rawValue: size) ?? .medium, style: style) }

    var body: some View {
        let n = edit.captions.count
        VStack(alignment: .leading, spacing: 10) {
            Text("Captions").font(.headline)
            row("Show", CaptionShow.allCases.map { ($0.rawValue, $0.name) }, $show)
            row("Size", CaptionSize.allCases.map { ($0.rawValue, $0.name) }, $size)
            row("Style", CaptionStyle.allCases.filter { $0.accent != nil }.map { ($0.rawValue, $0.rawValue) }, $style)
            row("Place", CaptionPlace.allCases.map { ($0.rawValue, $0.name) }, n == 0 ? $place : $moveTo) { CaptionPlace(rawValue: $0)?.meaning }
                .howTo("Where captions go")
            if n > 0, moveTo.isEmpty { Text("They stay where they are until you pick a place.").font(.kit(.small)).foregroundStyle(.quiet) }
            if let done = edit.placing {
                HStack(spacing: 10) {
                    Text("Finding your face, \(Int(done * 100))%").font(.kit(.small)).monospacedDigit().foregroundStyle(.quiet)
                    Button("Stop") { edit.stopPlacing() }.buttonStyle(.pill).focusable(false).help("Nothing is changed.")
                }
                .frame(height: 28)
            } else {
                Button(n == 0 ? "Add Captions" : n == 1 ? "Change the Caption" : "Change All \(n) Captions") {
                    if n == 0 { edit.addCaptions(look, at: .init(rawValue: place) ?? .smart) } else { edit.lookOfAllCaptions(look, at: .init(rawValue: moveTo)) }
                    if !moveTo.isEmpty { (place, moveTo) = (moveTo, "") }
                }
                .buttonStyle(.pill).focusable(false).disabled(n == 0 && edit.said.isEmpty)
                .howTo("Captions", n == 0 && edit.said.isEmpty ? "Needs the transcript first. Open the words to make it." : nil)
            }
        }
        .onChange(of: edit.take.movie) { moveTo = "" }
    }

    private func row(_ title: String, _ all: [(tag: String, name: String)], _ picked: Binding<String>, about: @escaping (String) -> String? = { _ in nil }) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title).font(.kit(.small)).foregroundStyle(.quiet).frame(width: 40, alignment: .leading).frame(height: 28)
            Flow(spacing: 6, line: 6) {
                ForEach(all, id: \.tag) { one in
                    Button(one.name) { picked.wrappedValue = one.tag }.buttonStyle(.pill(on: picked.wrappedValue == one.tag)).focusable(false).help(about(one.tag) ?? "")
                }
            }
        }
    }
}
