import Interop
import SwiftUI

/// The question before anything is moved or deleted. Its button is the only place that says yes to Footage.
struct LibraryConfirm: View {
    @ObservedObject var library: LibraryModel
    let asked: LibraryQuestion

    var body: some View {
        VStack(alignment: .leading, spacing: Kit.Space.m) {
            Text(asked.title).font(.system(size: 18, weight: .semibold)).accessibilityAddTraits(.isHeader)
            ForEach(asked.lines, id: \.self) { Text($0).font(.kit(.body)).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true) }
            ScrollView {
                VStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(asked.items.enumerated()), id: \.offset) { Text($0.element).font(.kit(.body)).lineLimit(1).truncationMode(.middle) }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(10)
            }
            .frame(height: min(200, Double(asked.items.count) * 21 + 20)).plate()
            Text(asked.total).font(.kit(.row))
            HStack {
                Spacer()
                Button("Cancel") { library.question = nil }.buttonStyle(.pill)
                Button(asked.button) { library.answer(asked, PersonConfirmed(clickedIn: asked.title)) }.buttonStyle(asked.red ? PillStyle(tint: Kit.stop) : PillStyle(on: true))
            }
        }
        .padding(20).frame(width: 500).floatingGlass()
        .accessibilityElement(children: .contain)
    }
}
