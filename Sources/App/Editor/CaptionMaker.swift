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
    func addCaptions(_ look: CaptionLook) {
        let new = timeline.captions(from: said, look: look, aspect: pictureAspect, length: length) { timeline.isCut($0) }
        guard !new.isEmpty else { return }
        change("Add Captions") { $0.addLayers(new) }
    }

    /// Every caption in one look, in one undo. Each stays around where it was.
    func lookOfAllCaptions(_ look: CaptionLook) {
        let all = captions.map(\.id), aspect = pictureAspect
        change("Change All Captions") { t in for id in all { t.changeLayer(id) { look.put(on: &$0, aspect: aspect) } } }
    }
}

/// In Overlays: pick how captions look, then one click puts them on the whole video.
struct CaptionMaker: View {
    @ObservedObject var edit: EditorModel
    @AppStorage("captionShow") private var show = CaptionShow.word.rawValue
    @AppStorage("captionSize") private var size = CaptionSize.medium.rawValue
    @AppStorage("captionStyle") private var style = CaptionStyle.editorial.rawValue

    private var look: CaptionLook { .init(show: .init(rawValue: show) ?? .word, size: .init(rawValue: size) ?? .medium, style: style) }

    var body: some View {
        let n = edit.captions.count
        VStack(alignment: .leading, spacing: 10) {
            Text("Captions").font(.headline)
            row("Show", CaptionShow.allCases.map { ($0.rawValue, $0.name) }, $show)
            row("Size", CaptionSize.allCases.map { ($0.rawValue, $0.name) }, $size)
            row("Style", CaptionStyle.allCases.filter { $0.accent != nil }.map { ($0.rawValue, $0.rawValue) }, $style)
            Button(n == 0 ? "Add Captions" : n == 1 ? "Change the Caption" : "Change All \(n) Captions") { n == 0 ? edit.addCaptions(look) : edit.lookOfAllCaptions(look) }
                .buttonStyle(.pill).focusable(false).disabled(n == 0 && edit.said.isEmpty)
                .howTo("Captions", n == 0 && edit.said.isEmpty ? "Needs the transcript first. Open the words to make it." : nil)
        }
    }

    private func row(_ title: String, _ all: [(tag: String, name: String)], _ picked: Binding<String>) -> some View {
        HStack(alignment: .top, spacing: 10) {
            Text(title).font(.kit(.small)).foregroundStyle(.quiet).frame(width: 40, alignment: .leading).frame(height: 28)
            Flow(spacing: 6, line: 6) {
                ForEach(all, id: \.tag) { one in
                    Button(one.name) { picked.wrappedValue = one.tag }.buttonStyle(.pill(on: picked.wrappedValue == one.tag)).focusable(false)
                }
            }
        }
    }
}
