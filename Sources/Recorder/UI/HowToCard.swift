import SwiftUI

/// Drawn over the window rather than as a sheet, so the hotkeys keep working.
struct HowToOverlay: View {
    @ObservedObject var model: AppModel

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).contentShape(Rectangle()).onTapGesture { model.showHelp = false }
            VStack(spacing: 0) {
                HStack {
                    Text("How to use Recorder").font(.system(size: 24, weight: .bold))
                    Spacer()
                    Toggle("Show when Recorder opens", isOn: $model.helpOnOpen).focusable(false)
                    Button { model.showHelp = false } label: {
                        HStack(spacing: 6) { Text("Close"); KeyCap("Esc") }
                    }
                    .focusable(false)
                }
                .padding(20)
                Divider()
                ScrollView { HowToContent().padding(24) }
            }
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: 1060)
            .padding(32)
        }
    }
}

struct HowToContent: View {
    var body: some View {
        let half = HelpCatalog.sections.count / 2
        HStack(alignment: .top, spacing: 36) {
            column(HelpCatalog.sections.prefix(half))
            column(HelpCatalog.sections.suffix(from: half))
        }
    }

    private func column(_ sections: ArraySlice<HelpSection>) -> some View {
        VStack(alignment: .leading, spacing: 28) {
            ForEach(sections, id: \.title) { section in
                VStack(alignment: .leading, spacing: 12) {
                    Text(section.title).font(.system(size: 19, weight: .bold))
                    if let note = section.note { body(note) }
                    ForEach(section.entries, id: \.name) { entry in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text(entry.name).font(.system(size: 15, weight: .semibold))
                                ForEach(entry.keys, id: \.self) { KeyCap($0) }
                            }
                            body(entry.text)
                        }
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func body(_ text: String) -> some View {
        Text(text).font(.system(size: 15)).foregroundStyle(.white.opacity(0.75))
            .fixedSize(horizontal: false, vertical: true)
    }
}
