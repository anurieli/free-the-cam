import Capture
import Document
import Editing
import SwiftUI

struct ContentView: View {
    let model: AppModel
    let prompter: PrompterModel

    var body: some View {
        GeometryReader { geo in
            MainView(model: model, prompter: prompter).environment(\.fit, Fit.of(geo.size)).frame(width: geo.size.width, height: geo.size.height)
        }
        .dropDestination(for: URL.self) { urls, _ in
            model.importVideos(urls.filter(\.isFileURL))
            return true
        }
        .onAppear { model.begin() }
    }
}

struct MainView: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel
    @Environment(\.fit) private var fit

    var body: some View {
        VStack(spacing: 1) {
            TopBar(model: model, prompter: prompter)
            Notices(model: model)
            HStack(spacing: 1) {
                if model.showTakes { TakesList(model: model, library: model.library).frame(width: max(150, 240 * fit)).tourStop(.takes) }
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
                ControlBar(model: model, prompter: prompter).tourStop(.controls)
            }
        }
        .background(Color.windowBack)
        .overlay {
            LibraryLayer(model: model, library: model.footageRoom)
            if model.showHelp { HowToOverlay(model: model) }
        }
        .tourLayer(model.tour, hidden: model.showHelp) { model.explain($0) }
        .onChange(of: model.edit?.take.id) { _, now in if now != nil { model.offerTour(.editor) } }
        .overlay { if let asked = model.asked { AskedOverlay(asked: asked) { model.asked = nil } } }
        .confirmationDialog(model.asking?.question ?? "", isPresented: Binding(get: { model.asking != nil }, set: { if !$0 { model.asking = nil } }),
                            presenting: model.asking) { over in
            Button(over.kind.name) { model.recordInto(over) }
            if model.isAtEnd(over) { Button("Add to the End") { model.recordMore() } }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.details) }
        .dialogSuppressionToggle("Don't ask again", isSuppressed: Binding(get: { !model.askFirst }, set: { model.askFirst = !$0 }))
        .background { TrashQuestion(model: model) }
        .background { LeftOutQuestion(model: model) }
        .background {
            ImportSheets(model: model)
            GenerateScriptSheets(model: model)
        }
    }

    /// Stays in place behind the editor: rebuilding the preview would disturb the camera.
    private var recorder: some View {
        VStack(spacing: 1) {
            if model.over == nil { SceneBar(model: model, scene: model.scene) }
            stage
        }
        .allowsHitTesting(model.recording)
    }

    private var stage: some View {
        HStack(spacing: 1) {
            VStack(spacing: 1) {
                // Recording into a take looks like the editor, with the camera where the video was.
                if model.over != nil, let edit = model.edit { EditorHeader(model: model, edit: edit).disabled(true) }
                PreviewArea(model: model, prompter: prompter)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .tourStop(.picture)
                    .overlay(alignment: .top) { if let over = model.over { OverBadge(over: over, count: model.count) } }
                if model.over != nil, let edit = model.edit { EditTimeline(edit: edit, recorder: model).allowsHitTesting(false) } else { panels }
            }
            if prompter.layout == .side, model.over == nil || prompter.script != nil {
                VStack(spacing: 0) {
                    PrompterHeader(model: model).background(Color.panel)
                    PrompterView(model: prompter, overlay: false)
                }
                .frame(width: model.over == nil ? max(230, 420 * fit) : EditorView.side(fit))
            } else if model.over != nil, let edit = model.edit {
                ItemsPanel(model: model, edit: edit).frame(width: EditorView.side(fit)).disabled(true)
            }
        }
    }

    @ViewBuilder private var panels: some View {
                TimelineStrip(model: model, clock: model.clock).tourStop(.recordingBar)
                let small = fit < 0.8, panels = small ? AnyLayout(VStackLayout(spacing: 1)) : AnyLayout(HStackLayout(spacing: 1))
                panels {
                    VideoPanel(clock: model.clock, lowDisk: model.lowDisk).apart()
                    AudioPanel(meter: model.meter, mic: model.micName, muted: model.muted).apart()
                }
                .frame(height: small ? 130 : 92)
    }
}

// MARK: Top bar

private struct TopBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel
    @Environment(\.fit) private var fit

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) { left; Spacer(minLength: 8); right }
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 8) { left }
                HStack(spacing: 8) { right }
            }
        }
        .controlSize(fit < 0.85 ? .small : .regular)
        .padding(.horizontal, 14).padding(.vertical, 8)
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .background(Color.panel)
    }

    @ViewBuilder private var left: some View {
        Button { model.showHelp.toggle() } label: { Image(systemName: "questionmark.circle") }
            .help("How to use Free the Cam. Or press ? with the mouse on something.")
            .focusable(false)
        Button { model.showTakes.toggle() } label: { Image(systemName: "sidebar.left") }
            .howTo("Open a take", "Shows or hides your takes.")
            .focusable(false)
        Button { model.showLibrary() } label: { Image(systemName: "film.stack") }.howTo("The Library").focusable(false)
        pickers.tourStop(.pickers)
    }

    @ViewBuilder private var right: some View {
        Menu {
            Button("New Script") { model.newScript() }
            Button("Generate Script...") { model.generateScript() }.disabled(model.state != .idle)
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
        .tourStop(.script)
        SettingsLink { Image(systemName: "gearshape") }
            .howTo("Where takes go", "Settings: where takes go, what happens after each one, and more.")
            .focusable(false)
        Text(model.ownCard ? "On the camera" : model.format?.label ?? "No camera")
            .font(.system(size: 16 * max(fit, 0.8), weight: .semibold)).monospacedDigit()
            .fixedSize()
            .howTo("Camera, mic and format", "The picture your camera sends.")
        TopTime(state: model.state, clock: model.clock, base: model.before)
    }

    private static func short(_ title: String) -> String {
        title.count > 24 ? title.prefix(23) + "\u{2026}" : title
    }

    private var pickers: some View {
        HStack(spacing: 8) {
            Picker("Camera", selection: Binding(get: { model.ownCard ? AppModel.card : model.cameraID ?? "" }, set: { model.selectCamera($0) })) {
                if model.cameraID == nil, !model.ownCard { Text("No camera").tag("") }
                ForEach(model.cameras) { Text($0.name).tag($0.id) }
                Divider()
                Text("Camera records to its own card").tag(AppModel.card)
            }
            .frame(width: max(140, 180 * fit))
            .howTo(model.ownCard ? "Camera records to its own card" : "Camera, mic and format", "The camera to record with, or your camera's own card.")
            .disabled(model.state != .idle)
            Picker("Mic", selection: Binding(get: { model.micID ?? "" }, set: { model.selectMic($0) })) {
                if model.micID == nil { Text("No mic").tag("") }
                ForEach(model.mics) { Text($0.name).tag($0.id) }
            }
            .frame(width: max(140, 180 * fit))
            .howTo("Camera, mic and format", "The mic to record with.")
            .disabled(model.state != .idle)
            // Open during a take: Zoom is live there. The rest of Picture waits.
            CameraButton(model: model)
        }
        .labelsHidden()
        .focusable(false)
    }
}

private struct TopTime: View {
    let state: EngineState
    @ObservedObject var clock: ClockModel
    let base: Double

    var body: some View {
        if state == .recording || state == .paused {
            let name = state == .recording ? "REC" : "PAUSED"
            SteadyText(text: "\(name) \(clockText(base + clock.time))", widest: "\(name) \(clockText(0))")
                .font(.system(size: 16, weight: .bold)).monospacedDigit()
                .foregroundStyle(state == .recording ? Color.red : .yellow)
                .fixedSize()
        }
    }
}

// MARK: Questions. Each its own view: two dialogs on one don't always both show.

private struct TrashQuestion: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Color.clear.confirmationDialog(
            model.trashing?.question ?? "", isPresented: Binding(get: { model.trashing?.copies.isEmpty == true }, set: { if !$0 { model.trashing = nil } }), presenting: model.trashing
        ) { what in
            Button("Move to Trash", role: .destructive) { if let project = what.project { model.trash(project: project) } else { model.trash(what.takes) } }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.details) }
            .background {
                Color.clear.sheet(isPresented: Binding(get: { model.trashing?.copies.isEmpty == false }, set: { if !$0 { model.trashing = nil } })) {
                    if let what = model.trashing { EverywhereSheet(model: model, what: what) }
                }
            }
    }
}

private struct LeftOutQuestion: View {
    @ObservedObject var model: AppModel

    var body: some View {
        Color.clear.confirmationDialog(
            model.leavingOut?.title ?? "", isPresented: Binding(get: { model.leavingOut != nil }, set: { if !$0 { model.leavingOut = nil } }), presenting: model.leavingOut
        ) { what in
            Button("Export Anyway") { what.go() }
            Button("Cancel", role: .cancel) {}
        } message: { Text($0.details) }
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
            if let text = model.pictureNotice {
                notice(text, .orange) { EmptyView() }
            }
            if let trashed = model.trashed {
                notice(trashed.message, .gray, text: .white) {
                    if !trashed.copies.isEmpty {
                        Button("Show Footage's copy") { NSWorkspace.shared.activateFileViewerSelecting(trashed.copies) }
                            .focusable(false).help("Opens it in Finder. To free its space, move it to the Trash there.")
                    }
                    if trashed.elsewhere {
                        Button("Move back") { model.putBack() }.focusable(false).howTo("Move to a project", "Moves it back to where it was.")
                    } else {
                        Button("Put it back") { model.putBack() }.focusable(false).howTo("Trash a take", "Takes it out of the Trash again.")
                    }
                }
            }
            if let importing = model.importing {
                notice(ImportNotice.text(importing), importing.problems.isEmpty ? .gray : .red, text: .white) { ImportNotice(model: model, importing: importing) }
            }
            if model.state == .idle, model.lineUp == nil { MisfitNotice(model: model, library: model.library) }
            if let offer = model.cameraOffer, model.state == .idle, model.lineUp == nil {
                notice(offer.text, .gray, text: .white) {
                    Button("Attach") { model.attach(offer) }.focusable(false).howTo("Attach the camera file", "Lines it up by sound. You check it before anything changes.")
                    Button("Not this one") { model.notNow(offer) }.focusable(false).help("Stops asking about this clip until you open Free the Cam again.")
                }
            }
            if model.ownCard, !model.reminded, model.state == .idle, model.edit == nil || model.over != nil {
                notice("Press record on your camera first.", .gray, text: .white) {
                    Button("Dismiss") { model.reminded = true }.focusable(false).help("Hides this until you open Free the Cam again.")
                }
            }
            UpdateNotice(model: model, updater: model.updater)
            if let saving = model.saving {
                if saving.running {
                    notice("Saving video \(min(saving.done.count + saving.problems.count + 1, saving.count)) of \(saving.count) in \(saving.folder.lastPathComponent)", .gray, text: .white) {
                        if let job = model.export { JobBar(job: job) }
                        Button("Cancel") { model.cancelSaving() }.focusable(false).help("Stops. Videos that are done stay.")
                    }
                } else {
                    notice((saving.done.isEmpty ? [] : ["Saved \(saving.done.count) \(saving.done.count == 1 ? "video" : "videos") in \(saving.folder.lastPathComponent)."])
                        .joined() + saving.problems.map { " Could not save \($0)" }.joined(), saving.problems.isEmpty ? .gray : .red, text: .white) {
                        if !saving.done.isEmpty { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(saving.done) }.focusable(false).help("Shows the videos in Finder.") }
                        Button("Dismiss") { model.saving = nil }.focusable(false).help("Hides this message.")
                    }
                }
            }
            if model.state == .paused, model.over == nil {
                notice("Paused. Space keeps recording. E lets you go back and edit, then keep recording.", .orange) {
                    Button("Edit now (E)") { model.editNow() }.focusable(false).howTo("2. Messed up? Mark it")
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
            if model.codec == .proRes422HQ, !model.codecAsked, model.state == .idle {
                notice("You record in ProRes, which makes huge files: 2 GB a minute or more. HEVC takes about a tenth of that, and looks the same for talking videos.", .yellow) {
                    Button("Switch to HEVC") { model.codec = .hevc; model.codecAsked = true }.focusable(false).howTo("Video codec")
                    Button("Keep ProRes") { model.codecAsked = true }.focusable(false).help("Doesn't ask again. You can change it in Settings.")
                }
            }
            if model.noSound, !model.noPicture {
                notice("The mic stopped sending sound. What you say now is not recorded. Stop, then check the mic.", .red, text: .white) {
                    Button("Stop and save") { model.stop() }.focusable(false).howTo("If something goes wrong")
                }
            }
            if model.noPicture, model.state == .recording {
                notice("The camera stopped sending a picture. Your sound is still being saved, with the last picture held. Stop, then reconnect the camera.", .red, text: .white) {
                    Button("Stop and save") { model.stop() }.focusable(false).howTo("If something goes wrong")
                }
            } else if model.noPicture, let format = model.format {
                notice("No picture is coming from the camera at \(format.label). Reconnect it here. If that doesn't help, turn the camera off, unplug it, plug it back in and turn it on. On an Osmo, then tap Webcam.", .red, text: .white) {
                    Button("Reconnect") { model.reconnectCamera() }.focusable(false).disabled(model.state != .idle).howTo("Camera settings", "Turns the camera's picture off and on again.")
                    if let lower = model.smallerFormat {
                        Button("Try a lower setting") { model.selectFormat(lower.id) }.focusable(false).disabled(model.state != .idle).howTo("Camera settings", "Tries \(lower.label).")
                    }
                    Button("Copy details") { model.copyCameraReport() }.focusable(false).howTo("No picture", "Copies what the camera was asked for and what it sends.")
                }
            }
            if let format = model.format, format.width < 3840, !model.ownCard {
                notice(model.formats.contains { $0.width >= 3840 }
                    ? "Recording at \(format.width)x\(format.height). Your camera also has 4K."
                    : "Camera is offering only \(format.width)x\(format.height)", .yellow) {
                    if model.formats.contains(where: { $0.width >= 3840 }) {
                        Button("Camera settings") { model.showCamera = true }.focusable(false).disabled(model.state != .idle).howTo("Camera settings")
                    }
                }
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

private struct JobBar: View {
    @ObservedObject var job: ExportJob

    var body: some View { ProgressView(value: job.part ?? 0).frame(width: 90) }
}

// MARK: Controls

struct ControlBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel
    @Environment(\.fit) private var fit

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.over != nil {
                small("Cancel", "Esc", "xmark", help: "Record over") { model.cancelOver() }.disabled(model.placing)
            } else if model.isTaking {
                HStack(spacing: 8) {
                    small("Restart", "Cmd R", "arrow.counterclockwise", help: "Restart") { model.cancelTake(startOver: true) }
                    small("Cancel recording", "Cmd Delete", "trash", help: "Cancel recording") { model.cancelTake() }
                }
            }
            HStack(spacing: 20 * fit * fit) {
                HStack(spacing: 8 * fit * fit) { transport }
                HStack(spacing: 8 * fit * fit) { marks }.disabled(!model.isTaking)
                HStack(spacing: 8 * fit * fit) { script }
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
            ControlButton(model.state == .finishing || model.placing ? "Saving" : model.warming ? "Starting" : "Record", "R", "record.circle", help: "Record",
                          tint: .red, filled: true) { model.record() }
            .disabled(!model.prepared || model.placing)
        }
        if model.pausedHere {
            // Recording again and playing back are two buttons, never one.
            ControlButton("Continue recording", "Return", "record.circle", help: "Continue recording after a pause",
                          tint: .yellow, filled: true) { model.continueRecording() }
            PlayButton(model: model, playback: model.playback)
        } else {
            ControlButton(paused ? "Resume" : "Pause", "Space", paused ? "play.fill" : "pause.fill", help: "Pause, Resume",
                          tint: .yellow, filled: paused) { model.togglePause() }
            .disabled(!model.isTaking)
        }
        ControlButton(model.muted ? "Unmute" : "Mute", "M", model.muted ? "mic.slash.fill" : "mic.fill", help: "Mute",
                      tint: model.muted ? .red : .white, filled: model.muted) { model.toggleMute() }
    }

    @ViewBuilder private var marks: some View {
        ControlButton("Scrap", "X", "scissors", help: "Scrap") { model.scrap() }
            .settings(.scrap, model.markSettings)
            .onHover { model.clock.aiming = $0 }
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
        ControlButton(layoutName, "T", "text.alignleft", help: "Script: side, box, off") { model.nextLayout() }
    }

    private var layoutName: String {
        switch prompter.layout {
        case .side: return "Script: side"
        case .overlay: return "Script: box"
        case .hidden: return "Script: off"
        }
    }
}

/// Play and Stop playing, while a new take is paused.
private struct PlayButton: View {
    let model: AppModel
    @ObservedObject var playback: PausedPlayback

    var body: some View {
        ControlButton(playback.isPlaying ? "Stop playing" : "Play", "Space", playback.isPlaying ? "stop.fill" : "play.fill",
                      help: "Play back while paused") { model.togglePlayback() }
    }
}

/// A big button with its hotkey. Never takes focus, so Space always goes to the recording keys.
struct ControlButton: View {
    let title: String, key: String, icon: String
    /// The name of its entry in the help catalog.
    let help: String
    /// The tooltip, when it is not the catalog's words as they are.
    var tip: String?
    let tint: Color
    let filled: Bool
    let action: () -> Void
    @Environment(\.isEnabled) private var enabled
    @Environment(\.fit) private var fit

    static func height(_ fit: Double, tall: Bool = false) -> Double { max(58, (tall ? 76 : 64) * fit) }

    init(_ title: String, _ key: String, _ icon: String, help: String, tip: String? = nil, tint: Color = .white, filled: Bool = false,
         action: @escaping () -> Void) {
        self.tip = tip
        self.title = title
        self.key = key
        self.icon = icon
        self.help = help
        self.tint = tint
        self.filled = filled
        self.action = action
    }

    var body: some View {
        Button(action: action) { ControlFace(title: title, key: key, icon: icon, tint: tint, filled: filled) }
            .buttonStyle(PressStyle())
            .focusable(false)
            .opacity(enabled ? 1 : 0.35)
            .howTo(help, tip)
    }
}

struct ControlFace: View {
    let title: String, key: String, icon: String
    var tint = Color.white
    var filled = false
    @Environment(\.fit) private var fit
    @Environment(\.stackedControls) private var stacked
    @Environment(\.tallControls) private var tall

    private var textColor: Color { filled && tint != .red ? .black : .white }

    var body: some View {
        VStack(spacing: 5 * fit) {
            if stacked {
                VStack(spacing: 3 * fit) {
                    Image(systemName: icon).font(.system(size: 20 * max(fit, 0.8))).frame(height: 22 * max(fit, 0.8))
                        .foregroundStyle(filled ? textColor : tint)
                    Text(title).font(.system(size: 14 * max(fit, 0.9), weight: .semibold)).lineLimit(1).minimumScaleFactor(0.6)
                }
            } else {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) {
                        Image(systemName: icon).font(.system(size: 17)).foregroundStyle(filled ? textColor : tint)
                        Text(title).font(.system(size: 16, weight: .semibold)).fixedSize()
                    }
                    VStack(spacing: 2) {
                        Image(systemName: icon).font(.system(size: 13)).frame(height: 14).foregroundStyle(filled ? textColor : tint)
                        Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.5)
                    }
                }
            }
            if key.isEmpty { KeyCap("M").hidden() } else { KeyCap(key) }
        }
        .foregroundStyle(textColor)
        .padding(.horizontal, 3)
        .frame(maxWidth: .infinity)
        .frame(height: ControlButton.height(fit, tall: tall))
        .background(filled ? tint : Color.control, in: RoundedRectangle(cornerRadius: 10))
        .contentShape(Rectangle())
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
    @Environment(\.fit) private var fit

    var body: some View {
        Text(key)
            .font(.system(size: 12 * max(fit, 0.8), weight: .bold, design: .rounded))
            .padding(.horizontal, 7 * fit).padding(.vertical, 2)
            .background(.black.opacity(0.3), in: RoundedRectangle(cornerRadius: 4))
            .fixedSize()
    }
}
