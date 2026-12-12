import SwiftUI

/// Good or Bad, and why, above a script that was written here. Only between takes.
struct ScriptRatingBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject private var maker: ScriptMaker
    let script: URL
    let made: ScriptMaker.Made
    @State private var good: Bool?
    @State private var why = ""
    @FocusState private var typing: Bool
    @State private var naming = false
    @State private var name = ""
    /// Saving or adding to a style.
    @State private var styling = false

    init(model: AppModel, script: URL, made: ScriptMaker.Made) {
        self.model = model
        self.script = script
        self.made = made
        _maker = ObservedObject(wrappedValue: model.scriptMaker)
    }

    var body: some View {
        if model.state == .idle {
            HStack(spacing: 8) {
                rate(true)
                rate(false)
                TextField("Why?", text: $why)
                    .textFieldStyle(.roundedBorder).controlSize(.small)
                    .focused($typing)
                    .onSubmit { save() }
                    .onChange(of: typing) { was, now in if was, !now { save() } }
                if maker.working != nil || styling {
                    ProgressView().controlSize(.small)
                    if let working = maker.working { Text(working).font(.system(size: 12)).foregroundStyle(.secondary) }
                }
                menu
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .howTo("Rate a script")
            .task(id: script) {
                let rating = maker.rating(script)
                good = rating?.good
                why = rating?.why ?? ""
            }
            .alert("Save This Style", isPresented: $naming) {
                TextField("Name", text: $name)
                Button("Save") { saveStyle() }
                Button("Cancel", role: .cancel) {}
            } message: {
                Text("Name the style this script copied. It shows in the Style menu.")
            }
        }
    }

    private func rate(_ yes: Bool) -> some View {
        let on = good == yes
        return Button {
            good = yes
            save()
        } label: {
            Image(systemName: (yes ? "hand.thumbsup" : "hand.thumbsdown") + (on ? ".fill" : ""))
                .foregroundStyle(on ? Color.accentColor : .secondary)
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(yes ? "Good" : "Bad")
        .accessibilityAddTraits(on ? .isSelected : [])
    }

    private var menu: some View {
        Menu {
            Button("Generate Again") { again() }
            if made.copy != nil {
                Button("Save This Style...") {
                    name = ""
                    naming = true
                }
                Menu("Add to Style") {
                    ForEach(maker.styles) { style in Button(style.name) { add(to: style.name) } }
                }
                .disabled(maker.styles.isEmpty)
            }
        } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(maker.working != nil || styling)
            .accessibilityLabel("More")
    }

    /// Only once Good or Bad is picked. A why that did not change is not written again.
    private func save() {
        guard let good else { return }
        let text = why.trimmingCharacters(in: .whitespacesAndNewlines)
        if let now = maker.rating(script), now.good == good, now.why == text { return }
        do { try maker.rate(script, good: good, why: text) } catch { model.problem = error.localizedDescription }
    }

    private func again() {
        Task {
            if let url = await maker.again(script) {
                model.openRecent(url)
            } else if let problem = maker.problem {
                model.problem = problem
            }
        }
    }

    private func saveStyle() {
        style { try await maker.saveStyle(from: script, name: name) }
    }

    private func add(to style: String) {
        self.style { try await maker.addToStyle(style, from: script) }
    }

    private func style(_ work: @escaping @MainActor () async throws -> Void) {
        guard !styling else { return }
        styling = true
        Task {
            defer { styling = false }
            do { try await work() } catch { model.problem = error.localizedDescription }
        }
    }
}
