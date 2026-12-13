import SwiftUI

/// What is typed in the card's search. Its own object, so typing measures only the card.
@MainActor
final class HelpSearch: ObservableObject {
    @Published var query = ""
}

/// Drawn over the window rather than as a sheet, so the hotkeys keep working.
struct HowToOverlay: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var search: HelpSearch
    @AppStorage("helpSection") private var picked = ""
    @Environment(\.fit) private var fit

    init(model: AppModel) {
        self.model = model
        search = model.helpSearch
    }

    private var shown: HelpSection { HelpCatalog.sections.first { $0.title == picked } ?? HelpCatalog.sections[0] }

    var body: some View {
        ZStack {
            Color.black.opacity(0.6).contentShape(Rectangle()).onTapGesture { model.showHelp = false }
            VStack(spacing: 0) {
                VStack(spacing: 10) {
                    HStack {
                        Text("How to use Free the Cam").font(.system(size: 24 * fit, weight: .bold))
                        Spacer()
                        Toggle("Show when Free the Cam opens", isOn: $model.helpOnOpen).focusable(false).help("Turn this off once you know your way around.")
                        Button { model.showHelp = false } label: {
                            HStack(spacing: 6) { Text("Close"); KeyCap("Esc") }
                        }
                        .focusable(false).help("Closes this card. The ? key opens it again.")
                    }
                    HStack(spacing: 10) {
                        HStack(spacing: 6) {
                            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                            TextField("Search how to", text: $search.query)
                                .textFieldStyle(.plain)
                                .onExitCommand { if search.query.isEmpty { model.showHelp = false } else { search.query = "" } }
                                .help("Finds a feature by what it is called, what it does or its key. Esc clears it.")
                            if !search.query.isEmpty {
                                Button { search.query = "" } label: { Image(systemName: "xmark.circle.fill") }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).focusable(false).help("Clears the search.")
                            }
                        }
                        .padding(.horizontal, 8).padding(.vertical, 5)
                        .background(Color.control, in: RoundedRectangle(cornerRadius: 7))
                        Button("Show Tour") { model.showTour() }
                            .focusable(false).help("A short walk around the window. It points at each part and says what it does.")
                    }
                }
                .padding(20)
                Divider()
                HStack(alignment: .top, spacing: 0) {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 2) {
                            ForEach(HelpCatalog.groups, id: \.self) { group in
                                if group != HelpCatalog.groups.first {
                                    Text(group.uppercased()).font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary)
                                        .padding(.horizontal, 12).padding(.top, 10).padding(.bottom, 2)
                                }
                                ForEach(HelpCatalog.sections.filter { $0.group == group }, id: \.title) { button($0) }
                            }
                        }
                    }
                    .padding(12)
                    .frame(width: 200)
                    Divider()
                    if search.query.trimmingCharacters(in: .whitespaces).isEmpty {
                        ScrollViewReader { proxy in
                            ScrollView {
                                HowToSection(section: shown, marked: model.helpEntry, go: go, notesTour: { model.runTour(.notes) }).padding(24)
                            }
                            .onAppear { if let entry = model.helpEntry { DispatchQueue.main.async { proxy.scrollTo(entry, anchor: .center) } } }
                            .onChange(of: model.helpEntry) { _, entry in
                                if let entry { DispatchQueue.main.async { proxy.scrollTo(entry, anchor: .center) } }
                            }
                        }
                    } else {
                        ScrollView { HowToResults(query: search.query, pick: { go($0) }).padding(24) }
                    }
                }
            }
            .background(Color.panel, in: RoundedRectangle(cornerRadius: 14))
            .frame(maxWidth: 860, maxHeight: 760)
            .padding(32 * fit * fit)
        }
    }

    /// Opens an entry, or a section, and leaves the search.
    private func go(_ name: String) {
        guard let (section, entry) = HelpCatalog.target(name) else { return }
        search.query = ""
        picked = section
        model.helpEntry = entry
    }

    private func button(_ section: HelpSection) -> some View {
        Button { search.query = ""; picked = section.title; model.helpEntry = nil } label: {
            Text(section.title).font(.system(size: 15 * max(fit, 0.85), weight: .medium))
                .padding(.horizontal, 12).padding(.vertical, 3)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(section.title == shown.title ? Color.control : .clear, in: RoundedRectangle(cornerRadius: 6))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
    }
}

/// What the search found. A click opens it where it is explained.
private struct HowToResults: View {
    let query: String
    let pick: (String) -> Void

    var body: some View {
        let found = HelpCatalog.search(query)
        VStack(alignment: .leading, spacing: 12) {
            Text(found.isEmpty ? "Nothing found for \u{201C}\(query)\u{201D}" : "\(found.count) found").font(.system(size: 14, weight: .semibold)).foregroundStyle(.secondary)
            ForEach(found, id: \.entry.name) { hit in
                Button { pick(hit.entry.name) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(hit.entry.name).font(.system(size: 15, weight: .semibold))
                            ForEach(hit.entry.keys, id: \.self) { KeyCap($0) }
                            Spacer(minLength: 6)
                            Text(hit.section).font(.system(size: 12)).foregroundStyle(.secondary)
                        }
                        Text(hit.entry.text).font(.system(size: 14)).foregroundStyle(.white.opacity(0.7)).lineLimit(2)
                            .multilineTextAlignment(.leading)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.control.opacity(0.5), in: RoundedRectangle(cornerRadius: 8))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusable(false)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }
}

private struct HowToSection: View {
    let section: HelpSection
    let marked: String?
    let go: (String) -> Void
    let notesTour: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(section.title).font(.system(size: 20, weight: .bold))
            if let note = section.note { body(note) }
            if section.title == "Notes" {
                Button("Show Notes Tour") { notesTour() }.focusable(false).help("A short walk through notes: adding, tags, links and sending them to Claude.")
            }
            if section.group == HelpCatalog.ai { AISettingsButton(page: .connections) { Text("Open AI settings") }.focusable(false).help("Opens the AI settings.") }
            ForEach(section.entries, id: \.name) { entry in
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(entry.name).font(.system(size: 15, weight: .semibold))
                        ForEach(entry.keys, id: \.self) { KeyCap($0) }
                        if entry.go != nil { Spacer(minLength: 4); Image(systemName: "chevron.right").foregroundStyle(.secondary) }
                    }
                    body(entry.text)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .onTapGesture { if let to = entry.go { go(to) } }
                .padding(entry.name == marked ? 10 : 0)
                .background(entry.name == marked ? Color.control : .clear, in: RoundedRectangle(cornerRadius: 8))
                .id(entry.name)
            }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func body(_ text: String) -> some View {
        Text(text).font(.system(size: 15)).foregroundStyle(.white.opacity(0.75))
            .fixedSize(horizontal: false, vertical: true)
    }
}
