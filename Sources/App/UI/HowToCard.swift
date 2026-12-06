import SwiftUI

/// Drawn over the window rather than as a sheet, so the hotkeys keep working.
struct HowToOverlay: View {
    @ObservedObject var model: AppModel
    @AppStorage("helpSection") private var picked = ""

    private var shown: HelpSection { HelpCatalog.sections.first { $0.title == picked } ?? HelpCatalog.sections[0] }

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).contentShape(Rectangle()).onTapGesture { model.showHelp = false }
            VStack(spacing: 0) {
                HStack {
                    Text("How to use Free the Cam").font(.system(size: 24, weight: .bold))
                    Spacer()
                    Toggle("Show when Free the Cam opens", isOn: $model.helpOnOpen).focusable(false)
                    Button { model.showHelp = false } label: {
                        HStack(spacing: 6) { Text("Close"); KeyCap("Esc") }
                    }
                    .focusable(false)
                }
                .padding(20)
                Divider()
                HStack(alignment: .top, spacing: 0) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(HelpCatalog.sections, id: \.title) { section in
                            Button { picked = section.title } label: {
                                Text(section.title).font(.system(size: 15, weight: .medium))
                                    .padding(.horizontal, 12).padding(.vertical, 8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(section.title == shown.title ? Color.control : .clear, in: RoundedRectangle(cornerRadius: 6))
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).focusable(false)
                        }
                    }
                    .padding(16)
                    .frame(width: 200)
                    Divider()
                    ScrollView { HowToSection(section: shown).padding(24) }
                }
            }
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: 860, maxHeight: 760)
            .padding(32)
        }
    }
}

private struct HowToSection: View {
    let section: HelpSection

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(section.title).font(.system(size: 20, weight: .bold))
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
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func body(_ text: String) -> some View {
        Text(text).font(.system(size: 15)).foregroundStyle(.white.opacity(0.75))
            .fixedSize(horizontal: false, vertical: true)
    }
}
