import Assist
import SwiftUI
import Transcription

/// The list, kept as the person edits it.
@MainActor
final class WordsList: ObservableObject {
    private let defaults: UserDefaults
    private let learning: Learning
    @Published private(set) var list: [WordToGetRight]

    init(defaults: UserDefaults = WordsToGetRight.home, learning: Learning = .live) {
        self.defaults = defaults
        self.learning = learning
        list = WordsToGetRight.load(defaults)
    }

    private func change(_ new: [WordToGetRight]) {
        list = new
        WordsToGetRight.save(new, to: defaults)
    }

    /// A word the person added or fixed is kept as a choice. One with nothing to correct, or one that was taken out, is not.
    private func learn(_ id: UUID) {
        guard let e = list.first(where: { $0.id == id }) else { return }
        let word = e.word.trimmingCharacters(in: .whitespacesAndNewlines), heard = e.alsoHeard.trimmingCharacters(in: .whitespacesAndNewlines), key = "word|\(id)"
        guard !word.isEmpty, !heard.isEmpty else { return learning.forget([key]) }
        learning.record([Decision(action: "words", choice: .word, words: word, other: heard, key: key)], step: "Words")
    }

    func add() { change(list + [WordToGetRight(word: "")]) }

    func remove(_ id: UUID) {
        change(list.filter { $0.id != id })
        learning.forget(["word|\(id)"])
    }

    func reset() {
        learning.forget(list.map { "word|\($0.id)" })
        change(WordsToGetRight.prefilled)
    }

    func setWord(_ id: UUID, _ text: String) {
        change(list.map { var e = $0; if e.id == id { e.word = text }; return e })
        learn(id)
    }

    /// Typing in it makes it the person's own, so it is replaced everywhere.
    func setAlsoHeard(_ id: UUID, _ text: String) {
        change(list.map { var e = $0; if e.id == id { e.alsoHeard = text; e.typed = !text.trimmingCharacters(in: .whitespaces).isEmpty }; return e })
        learn(id)
    }
}

/// In the AI settings, under Transcripts.
struct WordsSettings: View {
    @StateObject private var store: WordsList

    init(defaults: UserDefaults = WordsToGetRight.home, learning: Learning = .live) { _store = StateObject(wrappedValue: WordsList(defaults: defaults, learning: learning)) }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("The speech model sometimes mishears names. List the right word, and what it writes instead.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Text("Word or phrase").frame(width: 190, alignment: .leading)
                Text("Also heard as, with commas").frame(maxWidth: .infinity, alignment: .leading)
                Color.clear.frame(width: 24, height: 1)
            }
            .font(.caption).foregroundStyle(.secondary)
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(store.list) { entry in row(entry) }
                }
                .padding(.vertical, 1)
            }
            .frame(height: min(132, CGFloat(store.list.count) * 30))
            HStack {
                Button("Add word") { store.add() }.howTo("Words to get right", "Adds a row. Type the right word, and what the speech model writes instead.")
                Button("Reset to prefilled") { store.reset() }.help("Puts back the three words that came with the app, and takes out the rest.")
            }
            Text("Everything in Also heard as is replaced wherever it is heard, so leave out words you really use. The ones that came with the app are only replaced when the take's script has the right word.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    private func row(_ entry: WordToGetRight) -> some View {
        HStack(spacing: 8) {
            TextField("Word or phrase", text: Binding(get: { entry.word }, set: { store.setWord(entry.id, $0) }))
                .textFieldStyle(.roundedBorder).frame(width: 190).labelsHidden()
            TextField("Also heard as", text: Binding(get: { entry.alsoHeard }, set: { store.setAlsoHeard(entry.id, $0) }))
                .textFieldStyle(.roundedBorder).labelsHidden()
                .help(entry.typed || entry.alsoHeard.isEmpty ? "Replaced wherever it is heard." : "Came with the app. Replaced only when the take's script has the right word. Type in it to replace it everywhere.")
            Button { store.remove(entry.id) } label: { Image(systemName: "minus.circle") }
                .buttonStyle(.borderless).help("Takes this word out of the list.").accessibilityLabel("Delete \(entry.word)")
                .frame(width: 24)
        }
    }
}
