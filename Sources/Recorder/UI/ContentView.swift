import SwiftUI

struct ContentView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel

    var body: some View {
        VStack(spacing: 1) {
            TopBar(model: model, prompter: prompter)
            Notices(model: model)
            HStack(spacing: 1) {
                if model.showTakes { TakesList(model: model).frame(width: 240) }
                VStack(spacing: 1) {
                    PreviewArea(model: model, prompter: prompter)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    TimelineStrip(model: model, clock: model.clock)
                    HStack(spacing: 1) {
                        VideoPanel(clock: model.clock, lowDisk: model.lowDisk)
                        AudioPanel(meter: model.meter, mic: model.micName, muted: model.muted)
                    }
                    .frame(height: 92)
                }
                if prompter.layout == .side {
                    VStack(spacing: 0) {
                        PrompterHeader(voice: model.voice).background(Color.panel)
                        PrompterView(model: prompter, overlay: false)
                    }
                    .frame(width: 420)
                }
            }
            ControlBar(model: model, prompter: prompter)
        }
        .background(Color.windowBack)
        .overlay { if model.showHelp { HowToOverlay(model: model) } }
        .sheet(item: $model.editor) { ScriptEditorView(editor: $0, model: model).preferredColorScheme(.dark) }
        .onAppear { model.begin() }
    }
}

// MARK: Top bar

private struct TopBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel

    var body: some View {
        HStack(spacing: 12) {
            Button { model.showHelp.toggle() } label: { Image(systemName: "questionmark.circle") }
                .help("How to use Recorder")
                .focusable(false)
            Button { model.showTakes.toggle() } label: { Image(systemName: "sidebar.left") }
                .help("Show or hide takes")
                .focusable(false)
            pickers
            Spacer(minLength: 8)
            Menu {
                Button("New Script...") { model.newScript() }
                Button("Edit Script...") { model.editScript() }.disabled(prompter.script?.url == nil)
                Button("Open Script...") { model.openScript() }
                RecentScriptsMenu(model: model, scripts: model.scripts)
                Divider()
                Button("Close Script") { model.closeScript() }.disabled(prompter.script == nil)
            } label: {
                Text(Self.short(prompter.script?.title ?? "Script"))
            }
            .fixedSize()
            .focusable(false)
            .disabled(model.state != .idle)
            SettingsLink { Image(systemName: "gearshape") }
                .help("Settings")
                .focusable(false)
            Text(model.format?.label ?? "No camera")
                .font(.system(size: 16, weight: .semibold)).monospacedDigit()
                .fixedSize()
            TopTime(state: model.state, clock: model.clock)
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
            Picker("Mic", selection: Binding(get: { model.micID ?? "" }, set: { model.selectMic($0) })) {
                if model.micID == nil { Text("No mic").tag("") }
                ForEach(model.mics) { Text($0.name).tag($0.id) }
            }
            .frame(width: 180)
            Picker("Format", selection: Binding(
                get: { model.formatChoice ?? "" }, set: { model.selectFormat($0.isEmpty ? nil : $0) })
            ) {
                Text("Auto").tag("")
                ForEach(model.formats) { Text($0.label).tag($0.id) }
            }
            .frame(width: 160)
        }
        .labelsHidden()
        .focusable(false)
        .disabled(model.state != .idle)
    }
}

private struct TopTime: View {
    let state: EngineState
    @ObservedObject var clock: ClockModel

    var body: some View {
        if state == .recording || state == .paused {
            Text("\(state == .recording ? "REC" : "PAUSED") \(clockText(clock.time))")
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
                    Button("Dismiss") { model.problem = nil }.focusable(false)
                }
            }
            if !model.micAllowed {
                notice("Recorder is not allowed to use the microphone", .red, text: .white) {
                    SettingsButton(pane: "Privacy_Microphone")
                }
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

// MARK: Takes

private struct TakesList: View {
    @ObservedObject var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("TAKES").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary).padding(14)
            if model.takes.isEmpty {
                Text("Takes from this session show up here.")
                    .font(.callout).foregroundStyle(.secondary).padding(.horizontal, 14)
            }
            ScrollView {
                VStack(spacing: 8) { ForEach(model.takes) { row($0) } }.padding(.horizontal, 10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.panel)
    }

    private func row(_ take: TakeRow) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(take.id).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
            Text("\(clockText(take.duration))   \(take.cuts) \(take.cuts == 1 ? "cut" : "cuts")")
                .font(.system(size: 13)).monospacedDigit().foregroundStyle(.secondary)
            if let problem = take.problem {
                Text(problem).font(.system(size: 12)).foregroundStyle(.yellow)
            }
            status(take)
            Button("Reveal in Finder") { model.reveal(take) }.controlSize(.small).focusable(false)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.control, in: RoundedRectangle(cornerRadius: 8))
    }

    @ViewBuilder private func status(_ take: TakeRow) -> some View {
        switch take.status {
        case .waiting, .running:
            HStack(spacing: 6) {
                ProgressView().controlSize(.mini)
                Text("Saving to Footage library...")
            }
            .font(.system(size: 12)).foregroundStyle(.secondary)
        case .saved:
            Label("Saved", systemImage: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(.green)
        case .local:
            Label("Saved on this Mac", systemImage: "checkmark.circle.fill").font(.system(size: 12)).foregroundStyle(.green)
        case let .failed(why):
            VStack(alignment: .leading, spacing: 4) {
                Text(why).foregroundStyle(.red).lineLimit(8).help(why)
                Text("The files are in \(take.folder.path)").foregroundStyle(.secondary)
            }
            .font(.system(size: 12))
        }
    }
}

// MARK: Controls

private struct ControlBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel

    var body: some View {
        HStack(spacing: 20) {
            HStack(spacing: 8) { transport }
            HStack(spacing: 8) { marks }.disabled(!model.isTaking)
            HStack(spacing: 8) { script }
        }
        .padding(10)
        .background(Color.panel)
    }

    @ViewBuilder private var transport: some View {
        let paused = model.state == .paused
        if model.isTaking {
            ControlButton("Stop", "Cmd .", "stop.fill", help: "Stop", tint: .red, filled: true) { model.stop() }
        } else {
            ControlButton(model.state == .finishing ? "Saving" : "Record", "R", "record.circle", help: "Record",
                          tint: .red, filled: true) { model.record() }
            .disabled(model.state != .idle || !model.prepared)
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
private struct ControlButton: View {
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
        .help(HelpCatalog.tip(help))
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

/// Above the script, at the side or over the picture.
struct PrompterHeader: View {
    @ObservedObject var voice: VoiceFollower

    var body: some View {
        HStack(spacing: 8) {
            Spacer()
            KeyCap("V")
            Toggle("Follow Voice", isOn: Binding(get: { voice.isOn }, set: { if $0 != voice.isOn { voice.toggle() } }))
                .toggleStyle(.switch)
                .font(.system(size: 14, weight: .semibold))
                .focusable(false)
                .disabled(!voice.isAvailable)
        }
        .padding(.horizontal, 14)
        .frame(height: 38)
        .help(voice.isAvailable ? HelpCatalog.voiceTip
              : "To use Follow Voice, allow Recorder under Speech Recognition in System Settings.")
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
