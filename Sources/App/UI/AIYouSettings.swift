import AppKit
import Assist
import SwiftUI

/// In the AI settings: what the AI is told about the person, the instructions it follows for each action, and what it learns from their edits.
/// Closed, it is three lines.
struct AIYouSettings: View {
    let guide: AIGuide
    let learning: Learning
    @AppStorage(AIGuide.aboutKey) private var about = ""
    @AppStorage(Learning.key) private var learn = true
    @State private var aboutOpen: Bool
    @State private var instructionsOpen: Bool
    @State private var editing: AIAction?
    @State private var draft = ""
    @State private var edited: Set<AIAction> = []
    @State private var kept = 0
    @State private var asking = false

    init(guide: AIGuide = .live, learning: Learning = .live, aboutOpen: Bool = false, instructionsOpen: Bool = false, editing: AIAction? = nil) {
        self.guide = guide
        self.learning = learning
        _aboutOpen = State(initialValue: aboutOpen)
        _instructionsOpen = State(initialValue: instructionsOpen || editing != nil)
        _editing = State(initialValue: editing)
        _draft = State(initialValue: editing.map { guide.instructions($0).text } ?? "")
        _edited = State(initialValue: Set(AIAction.allCases.filter { guide.isEdited($0) }))
        _kept = State(initialValue: learning.all().count)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureGroup(isExpanded: $aboutOpen) { aboutYou.padding(.top, 6) } label: { Text("About you").font(.system(size: 13, weight: .semibold)) }
            DisclosureGroup(isExpanded: $instructionsOpen) { instructions.padding(.top, 6) } label: {
                HStack(spacing: 6) {
                    Text("Instructions").font(.system(size: 13, weight: .semibold))
                    if !edited.isEmpty { Text("\(edited.count) edited").font(.system(size: 11)).foregroundStyle(.secondary) }
                }
            }
            learning_
        }
        .onAppear { refresh() }
    }

    private func refresh() {
        edited = Set(AIAction.allCases.filter { guide.isEdited($0) })
        kept = learning.all().count
    }

    // MARK: About you

    private var aboutYou: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack(alignment: .topLeading) {
                TextEditor(text: $about).font(.system(size: 12)).scrollContentBackground(.hidden).padding(4)
                    .onChange(of: about) { _, new in if new.count > AIGuide.aboutLimit { about = String(new.prefix(AIGuide.aboutLimit)) } }
                    .accessibilityLabel("About you")
                if about.isEmpty {
                    Text("For example: I say \u{201C}basically\u{201D} on purpose, never cut my jokes, and Free the Cam is spelled like that.")
                        .font(.system(size: 12)).foregroundStyle(.tertiary).padding(9).allowsHitTesting(false)
                }
            }
            .frame(height: 84).background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
            .howTo("Tell the AI about you")
            Text("Sent with every AI action. Write your habits, what to never cut and words the transcript gets wrong. It goes to the AI you picked, along with your transcript. Apple's AI doesn't use it.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }

    // MARK: Instructions

    private var instructions: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("What the AI is told to look for. Only the instructions can be changed. How it answers stays the same, so an edit can't break it.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                .howTo("Edit the AI's instructions")
            ForEach(AIAction.allCases, id: \.self) { action in row(action) }
        }
    }

    private func row(_ action: AIAction) -> some View {
        let open = editing == action, changed = edited.contains(action)
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 6) {
                        Text(action.title).font(.system(size: 13))
                        if changed { Text("edited").font(.system(size: 10, weight: .semibold)).padding(.horizontal, 5).padding(.vertical, 1).background(Color.white.opacity(0.15), in: Capsule()) }
                    }
                    Text(action.detail).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 8)
                if changed { Button("Reset to default") { reset(action) }.howTo("Edit the AI's instructions", "Puts back the instructions that came with the app.") }
                Button(open ? "Done" : "Edit") { toggle(action) }.howTo("Edit the AI's instructions", "Shows the instructions so you can change them. Your change is used the next time it runs.")
            }
            .controlSize(.small)
            if open {
                TextEditor(text: $draft).font(.system(size: 12)).scrollContentBackground(.hidden).padding(4).frame(height: 150)
                    .background(Color.black.opacity(0.25), in: RoundedRectangle(cornerRadius: 6))
                    .onChange(of: draft) { _, new in
                        guide.save(new, for: action)
                        edited = Set(AIAction.allCases.filter { guide.isEdited($0) })
                    }
                    .accessibilityLabel("\(action.title) instructions")
            }
        }
    }

    private func toggle(_ action: AIAction) {
        if editing == action {
            if draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { draft = action.standard }
            editing = nil
        } else {
            draft = guide.instructions(action).text
            editing = action
        }
    }

    private func reset(_ action: AIAction) {
        guide.reset(action)
        if editing == action { draft = action.standard }
        refresh()
    }

    // MARK: Learning

    private var learning_: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle("Learn from my edits", isOn: $learn).font(.system(size: 13, weight: .semibold)).howTo("Learn from my edits")
            Text(learn ? "Your decisions are kept on this Mac: what the AI cut that you kept or put back, what you cut yourself, which try you chose, and words you add to Words to get right. A few of them, with the words they are about, go to the AI you picked along with your transcript. Only words, never video or sound."
                 : "Off. Nothing is saved and nothing is sent.")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack(spacing: 8) {
                Button("Show") { reveal() }.howTo("Learn from my edits", "Shows the file of your decisions in Finder.")
                Button("Clear") { asking = true }.disabled(kept == 0).howTo("Learn from my edits", "Deletes what was learned from your edits. Your videos and cuts are not touched.")
                Text(kept == 0 ? "Nothing kept yet" : "\(kept) kept").font(.system(size: 11)).foregroundStyle(.secondary)
            }
            .controlSize(.small)
        }
        .confirmationDialog("Clear what was learned from your edits?", isPresented: $asking) {
            Button("Clear", role: .destructive) { learning.clear(); refresh() }
            Button("Cancel", role: .cancel) {}
        } message: {
            Text("The file of your decisions on this Mac, with the older ones kept beside it, goes to the Trash. Your videos and cuts are not touched.")
        }
    }

    private func reveal() {
        if FileManager.default.fileExists(atPath: learning.file.path) { NSWorkspace.shared.activateFileViewerSelecting([learning.file]) } else {
            try? FileManager.default.createDirectory(at: learning.file.deletingLastPathComponent(), withIntermediateDirectories: true)
            NSWorkspace.shared.open(learning.file.deletingLastPathComponent())
        }
    }
}
