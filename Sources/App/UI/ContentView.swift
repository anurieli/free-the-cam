import Capture
import Document
import Editing
import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel

    var body: some View {
        VStack(spacing: 1) {
            TopBar(model: model, prompter: prompter)
            Notices(model: model)
            HStack(spacing: 1) {
                if model.showTakes { TakesList(model: model, library: model.library, clock: model.clock).frame(width: 240) }
                ZStack {
                    recorder.opacity(model.recording ? 1 : 0)
                    if let edit = model.edit {
                        EditorView(model: model, edit: edit).id(ObjectIdentifier(edit)).opacity(model.recording ? 0 : 1).allowsHitTesting(!model.recording)
                    }
                }
            }
            if let edit = model.edit, model.over == nil {
                EditorBar(model: model, edit: edit)
            } else {
                ControlBar(model: model, prompter: prompter)
            }
        }
        .background(Color.windowBack)
        .overlay { if model.showHelp { HowToOverlay(model: model) } }
        .confirmationDialog("You're at the end of the take", isPresented: Binding(get: { model.atEnd != nil }, set: { if !$0 { model.atEnd = nil } }),
                            presenting: model.atEnd) { over in
            Button("Add to the End") { model.recordMore() }
            Button(over.kind == .insert ? "Insert Here" : "Record Over From Here") { model.recordInto(over) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in Text("Add to the end instead?") }
        .confirmationDialog("Continue from where?", isPresented: Binding(get: { model.inMiddle != nil }, set: { if !$0 { model.inMiddle = nil } }),
                            presenting: model.inMiddle) { over in
            Button("Add to the End") { model.recordMore() }
            Button("Record Over From \(clockText(over.range.start))") { model.recordInto(over) }
            Button("Cancel", role: .cancel) {}
        } message: { over in
            Text("You're at \(clockText(over.range.start)). Recording from here replaces the video from this point, for as long as you record. Anything after that stays, and you can undo it.")
        }
        .onAppear { model.begin() }
    }

    /// Stays in place behind the editor: rebuilding the preview would disturb the camera.
    private var recorder: some View {
        VStack(spacing: 1) {
            SceneBar(model: model, scene: model.scene)
            stage
        }
        .allowsHitTesting(model.recording)
    }

    private var stage: some View {
        HStack(spacing: 1) {
            VStack(spacing: 1) {
                PreviewArea(model: model, prompter: prompter)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .overlay(alignment: .top) { if let over = model.over { OverBadge(over: over, count: model.count) } }
                TimelineStrip(model: model, clock: model.clock)
                HStack(spacing: 1) {
                    VideoPanel(clock: model.clock, lowDisk: model.lowDisk)
                    AudioPanel(meter: model.meter, mic: model.micName, muted: model.muted)
                }
                .frame(height: 92)
            }
            if prompter.layout == .side {
                VStack(spacing: 0) {
                    PrompterHeader(model: model).background(Color.panel)
                    PrompterView(model: prompter, overlay: false)
                }
                .frame(width: 420)
            }
        }
    }
}

// MARK: Top bar

private struct TopBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel

    var body: some View {
        HStack(spacing: 12) {
            Button { model.showHelp.toggle() } label: { Image(systemName: "questionmark.circle") }
                .help("How to use Free the Cam. Or press ? with the mouse on something.")
                .focusable(false)
            Button { model.showTakes.toggle() } label: { Image(systemName: "sidebar.left") }
                .howTo("Open a take", "Shows or hides your takes.")
                .focusable(false)
            pickers
            Spacer(minLength: 8)
            Menu {
                Button("New Script") { model.newScript() }
                Button("Edit Script") { model.editScript() }
                Group {
                    Button("Open Script...") { model.openScript() }
                    RecentScriptsMenu(model: model, scripts: model.scripts)
                    Divider()
                    Button("Close Script") { model.closeScript() }.disabled(prompter.script == nil)
                }
                .disabled(model.state != .idle)
            } label: {
                Text(Self.short(prompter.script?.title ?? "Script"))
            }
            .fixedSize()
            .focusable(false)
            .howTo("New Script", "Write, open or close a script to read from.")
            SettingsLink { Image(systemName: "gearshape") }
                .howTo("Where takes go", "Settings: where takes go, what happens after each one, and more.")
                .focusable(false)
            Text(model.format?.label ?? "No camera")
                .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                .fixedSize()
                .howTo("Camera, mic and format", "The picture your camera sends.")
            TopTime(state: model.state, clock: model.clock, base: model.before)
        }
        .padding(.horizontal, 14)
        .frame(height: 48)
        .background(Color.panel)
    }

    private static func short(_ title: String) -> String {
        title.count > 24 ? title.prefix(23) + "\u{2026}" : title
    }

    private var pickers: some View {
        HStack(spacing: 12) {
            Picker("Camera", selection: Binding(get: { model.cameraID ?? "" }, set: { model.selectCamera($0) })) {
                if model.cameraID == nil { Text("No camera").tag("") }
                ForEach(model.cameras) { Text($0.name).tag($0.id) }
            }
            .frame(width: 180)
            .howTo("Camera, mic and format", "The camera to record with.")
            Picker("Mic", selection: Binding(get: { model.micID ?? "" }, set: { model.selectMic($0) })) {
                if model.micID == nil { Text("No mic").tag("") }
                ForEach(model.mics) { Text($0.name).tag($0.id) }
            }
            .frame(width: 180)
            .howTo("Camera, mic and format", "The mic to record with.")
            Picker("Format", selection: Binding(
                get: { model.formatChoice ?? "" }, set: { model.selectFormat($0.isEmpty ? nil : $0) })
            ) {
                Text("Auto").tag("")
                ForEach(model.formats) { Text($0.label).tag($0.id) }
            }
            .frame(width: 160)
            .howTo("Camera, mic and format", "The size and speed of the picture. Auto picks the best your camera has.")
        }
        .labelsHidden()
        .focusable(false)
        .disabled(model.state != .idle)
    }
}

private struct TopTime: View {
    let state: EngineState
    @ObservedObject var clock: ClockModel
    let base: Double

    var body: some View {
        if state == .recording || state == .paused {
            Text("\(state == .recording ? "REC" : "PAUSED") \(clockText(base + clock.time))")
                .font(.system(size: 16, weight: .bold)).monospacedDigit()
                .foregroundStyle(state == .recording ? Color.red : .yellow)
                .fixedSize()
        }
    }
}

// MARK: Notices

private struct Notices: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(spacing: 1) {
            if let problem = model.problem {
                notice(problem, .red, text: .white) {
                    Button("Dismiss") { model.problem = nil }.focusable(false).help("Hides this message.")
                }
            }
            if let trashed = model.trashed {
                notice(trashed.message, .gray, text: .white) {
                    Button("Put it back") { model.putBack() }.focusable(false).howTo("Trash a take", "Takes it out of the Trash again.")
                }
            }
            if model.state == .paused, model.over == nil {
                notice("Paused. Space keeps recording. E lets you go back and edit, then keep recording.", .orange) {
                    Button("Edit now (E)") { model.editNow() }.focusable(false).howTo("2. Go back and fix it")
                }
            }
            if !model.micAllowed {
                notice("Free the Cam is not allowed to use the microphone", .red, text: .white) {
                    SettingsButton(pane: "Privacy_Microphone")
                }
            }
            if model.prepared, model.micAllowed, model.mics.isEmpty {
                notice("No mic found. Plug one in, then pick it at the top.", .yellow) { EmptyView() }
            }
            if model.lowDisk {
                notice("Less than 10 GB free. Recording stops at 2 GB.", .yellow) { EmptyView() }
            }
            if let format = model.format, format.width < 3840 {
                notice("Camera is offering only \(format.width)x\(format.height)", .yellow) { EmptyView() }
            }
        }
    }

    private func notice<Extra: View>(
        _ message: String, _ color: Color, text: Color = .black, @ViewBuilder extra: () -> Extra
    ) -> some View {
        HStack {
            Text(message).font(.system(size: 15, weight: .semibold)).foregroundStyle(text).lineLimit(3)
            Spacer()
            extra()
        }
        .padding(.horizontal, 14).padding(.vertical, 6)
        .background(color.opacity(0.9))
    }
}

// MARK: Controls

private struct ControlBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.isTaking, model.over == nil {
                HStack(spacing: 8) {
                    small("Restart", "Cmd R", "arrow.counterclockwise", help: "Restart") { model.cancelTake(startOver: true) }
                    small("Cancel recording", "Cmd Delete", "trash", help: "Cancel recording") { model.cancelTake() }
                }
            }
            HStack(spacing: 20) {
                HStack(spacing: 8) { transport }
                HStack(spacing: 8) { marks }.disabled(!model.isTaking)
                HStack(spacing: 8) { script }
            }
        }
        .padding(10)
        .background(Color.panel)
    }

    private func small(_ title: String, _ key: String, _ icon: String, help: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: icon)
                Text(title)
                KeyCap(key)
            }
            .font(.system(size: 14, weight: .semibold)).foregroundStyle(.white)
            .padding(.horizontal, 12).frame(height: 30)
            .background(Color.control, in: RoundedRectangle(cornerRadius: 8))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).focusable(false).howTo(help)
    }

    @ViewBuilder private var transport: some View {
        let paused = model.state == .paused
        if model.isTaking {
            ControlButton("Stop", "Cmd .", "stop.fill", help: "Stop", tint: .red, filled: true) { model.stop() }
        } else {
            ControlButton(model.state == .finishing ? "Saving" : "Record", "R", "record.circle", help: "Record",
                          tint: .red, filled: true) { model.record() }
            .disabled(!model.prepared)
        }
        ControlButton(paused ? "Resume" : "Pause", "Space", paused ? "play.fill" : "pause.fill", help: "Pause, Resume",
                      tint: .yellow, filled: paused) { model.togglePause() }
        .disabled(!model.isTaking)
        ControlButton(model.muted ? "Unmute" : "Mute", "M", model.muted ? "mic.slash.fill" : "mic.fill", help: "Mute",
                      tint: model.muted ? .red : .white, filled: model.muted) { model.toggleMute() }
    }

    @ViewBuilder private var marks: some View {
        ControlButton("Scrap", "X", "scissors", help: "Scrap") { model.scrap() }
            .settings(.scrap, model.markSettings)
        ControlButton("Cut in", "I", "arrow.right.to.line", help: "Cut in", tint: .orange, filled: model.cutting) { model.markIn() }
            .settings(.cutIn, model.markSettings)
        ControlButton("Cut out", "O", "arrow.left.to.line", help: "Cut out") { model.markOut() }
            .disabled(!model.cutting)
            .settings(.cutOut, model.markSettings)
        ControlButton("Star", "K", "star.fill", help: "Star", tint: .yellow) { model.keeper() }
        ControlButton("Undo", "Cmd Z", "arrow.uturn.backward", help: "Undo") { model.undo() }
    }

    @ViewBuilder private var script: some View {
        ControlButton("Back line", "B", "backward.end.fill", help: "Back line") { model.back() }
            .disabled(prompter.script == nil)
            .settings(.back, model.markSettings)
        ControlButton(layoutName, "T", "text.alignleft", help: "Script: side, top, off") { model.nextLayout() }
    }

    private var layoutName: String {
        switch prompter.layout {
        case .side: return "Script: side"
        case .overlay: return "Script: top"
        case .hidden: return "Script: off"
        }
    }
}

/// A big button with its hotkey. Never takes focus, so Space is always Pause.
struct ControlButton: View {
    let title: String, key: String, icon: String
    /// The name of its entry in the help catalog.
    let help: String
    let tint: Color
    let filled: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled

    init(_ title: String, _ key: String, _ icon: String, help: String, tint: Color = .white, filled: Bool = false,
         action: @escaping () -> Void) {
        self.title = title
        self.key = key
        self.icon = icon
        self.help = help
        self.tint = tint
        self.filled = filled
        self.action = action
    }

    private var textColor: Color { filled && tint != .red ? .black : .white }

    var body: some View {
        Button(action: action) {
            VStack(spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: icon).font(.system(size: 17)).foregroundStyle(filled ? textColor : tint)
                    Text(title).font(.system(size: 16, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                }
                KeyCap(key)
            }
            .foregroundStyle(textColor)
            .padding(.horizontal, 6)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background(filled ? tint : Color.control, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .focusable(false)
        .opacity(enabled ? 1 : 0.35)
        .howTo(help)
    }
}

private struct SettingsOnRightClick: ViewModifier {
    let panel: MarkSettings.Panel
    let settings: MarkSettings
    @State private var shown = false

    func body(content: Content) -> some View {
        content
            .overlay(RightClick { shown = true })
            .popover(isPresented: $shown, arrowEdge: .top) { MarkSettingsView(settings: settings, panel: panel) }
    }
}

private extension View {
    func settings(_ panel: MarkSettings.Panel, _ settings: MarkSettings) -> some View {
        modifier(SettingsOnRightClick(panel: panel, settings: settings))
    }
}

private struct PressStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.6 : 1)
    }
}

struct KeyCap: View {
    let key: String
    init(_ key: String) { self.key = key }

    var body: some View {
        Text(key)
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 4))
            .fixedSize()
    }
}
