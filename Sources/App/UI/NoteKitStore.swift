import Document
import Foundation
import SwiftUI

/// The person's tags and template for notes, from the app's settings. Its own object, so the screens that show tags change when it does.
@MainActor
final class NoteKitStore: ObservableObject {
    let defaults: UserDefaults
    @Published var kit: NoteKit {
        didSet { if kit != oldValue { kit.save(to: defaults) } }
    }

    /// `defaults` is where it is saved. Tests give their own, never the person's.
    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        kit = NoteKit.load(defaults)
    }

    /// The app's. Under test it is a store of its own, so the person's settings are never read or changed.
    static let shared: NoteKitStore = {
        guard NSClassFromString("XCTestCase") != nil else { return NoteKitStore() }
        let name = "test-notes-" + UUID().uuidString
        return NoteKitStore(defaults: UserDefaults(suiteName: name) ?? .standard)
    }()

    // MARK: Changes the settings make

    func add() { kit.addTag() }
    func delete(_ id: String) { kit.deleteTag(id) }
    func move(_ id: String, by step: Int) {
        guard let i = kit.tags.firstIndex(where: { $0.id == id }) else { return }
        kit.moveTag(from: i, to: i + step)
    }
    func resetTags() { kit.resetTags() }
    func setMinimum(_ seconds: Double) { kit.minimumNoteLength = min(max(seconds.isFinite ? seconds : NoteKit.defaultMinimum, 0), NoteKit.longestMinimum) }
    /// nil: the starter again.
    func setTemplate(_ text: String?) { kit.template = text }
}

/// The words of the notes for the whole video, as typed. Not in the editor's own object, so typing does not redraw the editor.
@MainActor
final class GeneralNotes: ObservableObject {
    @Published var text = ""
    /// This take has words of its own, and not the template's.
    @Published var own = false
}

extension NoteTag {
    var swiftColor: Color {
        let n = UInt32(color, radix: 16) ?? 0x666673
        return Color(red: Double(n >> 16 & 255) / 255, green: Double(n >> 8 & 255) / 255, blue: Double(n & 255) / 255)
    }
}

extension NoteKit {
    /// The tag's color, yellow for a note with no tag, and gray for an id nothing knows.
    func color(_ tag: Note.Tag?) -> Color {
        guard let tag else { return .yellow }
        return self.tag(tag.rawValue)?.swiftColor ?? .gray
    }

    func label(_ tag: Note.Tag) -> String { name(tag.rawValue) }
    func tip(_ tag: Note.Tag?) -> String { tag.map { meaning($0.rawValue) } ?? noTagTip }
}
