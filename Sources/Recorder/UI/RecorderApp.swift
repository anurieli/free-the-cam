import AppKit
import SwiftUI

struct RecorderApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    private let model = AppModel.shared

    var body: some Scene {
        Window("Free the Cam", id: "main") {
            ContentView(model: model, prompter: model.prompter)
                .preferredColorScheme(.dark)
                .frame(minWidth: 1180, minHeight: 720)
        }
        .defaultSize(width: 1500, height: 920)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("New Script...") { model.newScript() }.keyboardShortcut("n")
                Button("Edit Script...") { model.editScript() }.keyboardShortcut("e")
                Button("Open Script...") { model.openScript() }.keyboardShortcut("o")
                RecentScriptsMenu(model: model, scripts: model.scripts)
                Button("Close Script") { model.closeScript() }
            }
            CommandGroup(replacing: .undoRedo) {
                Button("Undo") { model.menuUndo() }.keyboardShortcut("z")
                Button("Redo") { model.menuRedo() }.keyboardShortcut("z", modifiers: [.command, .shift])
            }
            CommandGroup(replacing: .help) {
                Button("How to Use Free the Cam") { model.showHelp = true }
            }
            CommandMenu("Take") {
                Button("Stop") { model.stop() }.keyboardShortcut(".")
            }
        }

        Settings { SettingsView(model: model, library: model.library, scripts: model.scripts).preferredColorScheme(.dark) }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.appearance = NSAppearance(named: .darkAqua)
        // Typing --- or quotes in a script must not turn into other characters.
        UserDefaults.standard.set(false, forKey: "NSAutomaticDashSubstitutionEnabled")
        UserDefaults.standard.set(false, forKey: "NSAutomaticQuoteSubstitutionEnabled")
        NSWindow.allowsAutomaticWindowTabbing = false
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        if AppModel.shared.editor?.changed == true {
            let alert = NSAlert()
            alert.messageText = "Your script has unsaved changes"
            alert.addButton(withTitle: "Keep Editing")
            alert.addButton(withTitle: "Quit Without Saving")
            if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        if AppModel.shared.exporting {
            let alert = NSAlert()
            alert.messageText = "A video is still exporting"
            alert.addButton(withTitle: "Keep Exporting")
            alert.addButton(withTitle: "Quit and Stop the Export")
            if alert.runModal() == .alertFirstButtonReturn { return .terminateCancel }
        }
        guard AppModel.shared.mustFinish else { return .terminateNow }
        AppModel.shared.finishThen { sender.reply(toApplicationShouldTerminate: true) }
        return .terminateLater
    }

    func applicationWillTerminate(_ notification: Notification) { AppModel.shared.willQuit() }
}

struct SettingsView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: TakeLibrary
    @ObservedObject var scripts: ScriptLibrary

    var body: some View {
        Form {
            Picker("Video codec", selection: $model.codec) {
                ForEach(VideoCodecChoice.allCases) { Text($0.label).tag($0) }
            }
            .disabled(model.state != .idle)
            Text("ProRes files are many times larger than HEVC.").font(.callout).foregroundStyle(.secondary)
            LabeledContent("Recordings go in") {
                HStack {
                    Text(library.root.path).lineLimit(1).truncationMode(.middle).help(library.root.path)
                    Button("Choose...") { model.chooseRecordings() }.disabled(model.state != .idle)
                }
            }
            .padding(.top, 12)
            Text("Takes you already have stay where they are. Pick the old folder to see them again.")
                .font(.callout).foregroundStyle(.secondary)
            Picker("After each take", selection: $model.afterTake) {
                ForEach(AfterTake.allCases) { Text($0.label).tag($0) }
            }
            .padding(.top, 12)
            afterDetail
            LabeledContent("New scripts go in") {
                HStack {
                    Text(scripts.folder.path).lineLimit(1).truncationMode(.middle)
                    Button("Choose...") { scripts.chooseFolder() }
                }
            }
            .padding(.top, 12)
        }
        .padding(24)
        .frame(width: 560)
    }

    @ViewBuilder private var afterDetail: some View {
        switch model.afterTake {
        case .nothing: Text("The take stays in your recordings folder.").font(.callout).foregroundStyle(.secondary)
        case .copy:
            LabeledContent("Copy to") {
                HStack {
                    Text(model.backupFolder?.path ?? "No folder yet").lineLimit(1).truncationMode(.middle)
                    Button("Choose...") { model.chooseBackup() }
                }
            }
            Text("A second drive, or a Dropbox, iCloud or Google Drive folder. Each copy is checked against the original.")
                .font(.callout).foregroundStyle(.secondary)
        case .footage:
            Text(FootageHandoff.findTool() == nil ? "The footage command isn't installed." : "Runs footage ingest on each take.")
                .font(.callout).foregroundStyle(.secondary)
        case .command:
            TextField("Command", text: $model.afterCommand).font(.system(size: 13, design: .monospaced))
            Text("You can use {video}, {wav}, {take}, {project} and {folder}. No quotes needed around them.")
                .font(.callout).foregroundStyle(.secondary)
        }
    }
}
