import SwiftUI

/// Good or Bad, and why, above a script that was written here. Only between takes.
/// The caller keys it by the script, so a Why typed for one script is saved when another opens, and kept through a take.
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
    /// The saved style picked under Add to Style, waiting for Add or Cancel.
    @State private var adding: String?
    /// How many times Train on this was clicked for this script, since it opened.
    @State private var trained = 0

    init(model: AppModel, script: URL, made: ScriptMaker.Made) {
        self.model = model
        self.script = script
        self.made = made
        _maker = ObservedObject(wrappedValue: model.scriptMaker)
    }

    var body: some View {
        VStack(spacing: 0) {
            if model.state == .idle { bar }
        }
        // Once for this script, not each time a take ends, so a Why typed before a take is still there after it.
        .task {
            let rating = maker.rating(script)
            good = rating?.good
            why = rating?.why ?? ""
        }
        .onDisappear { save() }
        .alert("Save This Style", isPresented: $naming) {
            TextField("Name", text: $name)
            Button("Save") { saveStyle() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("Name the style this script copied. It shows in the Style menu.")
        }
        .alert("Add to \"\(adding ?? "")\"?", isPresented: Binding(get: { adding != nil }, set: { if !$0 { adding = nil } }), presenting: adding) { style in
            Button("Add") { add(to: style) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("The style is rewritten to cover this reel too. The old version goes to the Trash.")
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            rate(true)
            rate(false)
            TextField("Why?", text: $why)
                .textFieldStyle(.roundedBorder).controlSize(.small)
                .focused($typing)
                .onSubmit { save() }
                .onChange(of: typing) { was, now in if was, !now { save() } }
            Button { train() } label: {
                Label(trained > 0 ? "Saved" : "Train on this", systemImage: trained > 0 ? "checkmark" : "graduationcap")
            }
            .buttonStyle(.borderless).controlSize(.small)
            .howTo("Train on this")
            .accessibilityLabel("Train on this")
            if let working = maker.working {
                ProgressView().controlSize(.small)
                Text(working).font(.system(size: 12)).foregroundStyle(.secondary)
            }
            menu
        }
        .padding(.horizontal, 12).padding(.vertical, 6)
        .howTo("Rate a script")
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
                    ForEach(maker.styles) { style in Button(style.name) { adding = style.name } }
                }
                .disabled(maker.styles.isEmpty)
            }
        } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .disabled(maker.working != nil)
            .accessibilityLabel("More")
    }

    /// Only once Good or Bad is picked, and only between takes: nothing is written during one.
    /// A why that did not change is not written again.
    private func save() {
        guard model.state == .idle, let good else { return }
        let text = why.trimmingCharacters(in: .whitespacesAndNewlines)
        if let now = maker.rating(script), now.good == good, now.why == text { return }
        do { try maker.rate(script, good: good, why: text) } catch { model.problem = error.localizedDescription }
    }

    /// Saves the script as it is now, with the reason in the Why field. Only between takes: nothing is written during one.
    private func train() {
        guard model.state == .idle else { return }
        do {
            try maker.train(script, why: why)
            trained += 1
        } catch {
            model.problem = error.localizedDescription
        }
    }

    /// The script panel shows the write, and a problem.
    private func again() { model.startGenerating(again: script) }

    private func saveStyle() {
        style("Style saved") { try await maker.saveStyle(from: script, name: name) }
    }

    private func add(to style: String) {
        self.style("Style updated") { try await maker.addToStyle(style, from: script) }
    }

    /// Runs as the maker's one piece of work, so a take starting stops it. Says so when it is done.
    private func style(_ done: String, _ work: @escaping @MainActor () async throws -> Bool) {
        guard maker.working == nil else { return }
        Task {
            do {
                if try await work() { model.say(done) }
            } catch {
                model.problem = error.localizedDescription
            }
        }
    }
}
