import AppKit
import Document
import SwiftUI

/// The two files Claude reads before it adds overlays: the person's instructions, and the lessons from every earlier round.
struct OverlaySettings: View {
    var folder: TrainingFolder = .standard

    var body: some View {
        LabeledContent("Your instructions") {
            Button("Open") { open(folder.overlayInstructions) }.help(HelpCatalog.tip("Overlay instructions"))
        }
        Text("How you want overlays made: captions, logos, graphics, sound. Claude reads it first every time. It is yours to change.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        LabeledContent("Lessons") {
            Button("Open") { open(folder.overlayLessons) }.help(HelpCatalog.tip("Overlay lessons"))
        }
        Text("Every note you give Claude on a result is added here, so the next video never needs the same note twice. It is part of your Training data, on the Learning page.")
            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
    }

    private func open(_ file: URL) {
        folder.ensureOverlays()
        NSWorkspace.shared.open(file)
    }
}
