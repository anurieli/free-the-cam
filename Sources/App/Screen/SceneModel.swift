import Capture
import Carbon.HIToolbox
import Document
import Editing
import SwiftUI

/// The layout on screen right now, and the changes made during a take.
@MainActor
final class SceneModel: ObservableObject {
    let screen = ScreenCapture()

    @Published var frame = FrameShape(rawValue: UserDefaults.standard.string(forKey: "frame") ?? "") ?? .native {
        didSet {
            UserDefaults.standard.set(frame.rawValue, forKey: "frame")
            boxes = [:]
            stack = .init()
            changed()
        }
    }
    @Published private(set) var mode = SceneLayout.Mode.camera
    /// How far the camera's picture is zoomed in, from the middle or from where pan says. 1 is not at all. The recording is never cropped.
    @Published private(set) var zoom = 1.0
    @Published private(set) var panX = 0.0
    @Published private(set) var panY = 0.0
    /// The picked screen. nil: none.
    @Published private(set) var screenSize: CGSize?
    /// The part of it with something in it, as fractions. nil: all of it.
    private(set) var crop: CGRect?
    /// With you over the screen: the screen covers the picture, edges cut off.
    @Published var fill = UserDefaults.standard.bool(forKey: "screenFill") {
        willSet { if newValue != fill { willChange?(false) } }
        didSet {
            UserDefaults.standard.set(fill, forKey: "screenFill")
            changed()
        }
    }
    private var boxes: [SceneLayout.Mode: SceneLayout.Box] = [:]
    private var stack = SceneLayout.Stack()
    /// The screen file being written.
    private var source: Int?
    /// Every time the screen's file or shape changed in this take. Undo must not lose them.
    private var switches: [(at: Double, source: Int?, crop: CGRect?)] = []
    /// When the size last changed, which starts a new file a moment later.
    private var resized: Double?
    private(set) var file = SceneFile()

    /// Before something changes. true: something is being dragged.
    var willChange: ((Bool) -> Void)?

    struct Saved { let mode: SceneLayout.Mode, boxes: [SceneLayout.Mode: SceneLayout.Box], stack: SceneLayout.Stack, file: SceneFile }
    var saved: Saved { .init(mode: mode, boxes: boxes, stack: stack, file: file) }

    /// Back to how it was, as if it never changed.
    func restore(_ old: Saved) {
        guard old.mode == .camera || screenSize != nil else { return }
        mode = old.mode
        boxes = old.boxes
        stack = old.stack
        file = old.file
        let last = old.file.changes.last?.at ?? 0
        for s in switches where s.at > last {
            var now = file.scene(at: s.at)
            now.source = s.source
            now.crop = s.crop
            file.add(now, at: s.at)
        }
        onLayout?()
    }

    var onProblem: ((String) -> Void)?
    /// For the preview.
    var onLayout: (() -> Void)?
    /// Where the take is, nil when there is none.
    var time: (() -> Double?)?
    private var wanted: SceneLayout.Mode?
    private var keys: GlobalKeys?
    var onPauseKey: (() -> Void)?

    init() {
        screen.onChange = { [weak self] size, crop in MainActor.assumeIsolated { self?.screenChanged(size, crop) } }
        screen.onSource = { [weak self] n, t, crop in MainActor.assumeIsolated { self?.sourceChanged(n, t, crop) } }
        screen.onProblem = { [weak self] why in MainActor.assumeIsolated { self?.onProblem?(why) } }
    }

    var scene: SceneLayout {
        SceneLayout(mode: mode, box: box, crop: crop, fill: mode == .background && fill ? true : nil, source: source,
                    zoom: zoom > 1.0001 ? zoom : nil, panX: zoom > 1.0001 && panX != 0 ? panX : nil, panY: zoom > 1.0001 && panY != 0 ? panY : nil,
                    stack: stacked ? stack : nil)
    }
    var stacked: Bool { frame == .tall && mode != .camera }
    /// How big the screen is in its video.
    var recorded: CGSize? { screenSize.map { scene.visible($0).size } }
    /// Where the button to remove the screen goes, in the preview.
    @Published var corner: CGPoint?
    /// Where the whole frame is, in the preview.
    @Published var picture: CGRect?

    /// Also during a take, when it is noted at that moment.
    func setZoom(_ z: Double, panX x: Double? = nil, panY y: Double? = nil) {
        zoom = min(max(z, 1), SceneLayout.mostZoom)
        panX = min(max(x ?? panX, -1), 1)
        panY = min(max(y ?? panY, -1), 1)
        if x != nil { stack.cameraPan.x = panX }
        if y != nil { stack.cameraPan.y = panY }
        changed()
    }

    func resetSize() {
        guard mode != .camera else { return }
        willChange?(false)
        boxes[mode] = nil
        stack = .init()
        changed()
    }

    func resizeStack(_ height: Double) {
        guard stacked else { return }
        let height = min(max(height, SceneLayout.Stack.heightRange.lowerBound), SceneLayout.Stack.heightRange.upperBound)
        guard stack.height != height else { return }
        willChange?(true)
        stack.height = height
        changed()
    }

    func reframeStack(screen: Bool, pan: CGPoint) {
        guard stacked, (screen ? stack.screenPan : stack.cameraPan) != pan else { return }
        willChange?(true)
        if screen { stack.screenPan = pan } else { stack.cameraPan = pan }
        changed()
    }

    var box: SceneLayout.Box { boxes[mode] ?? SceneLayout.box(for: mode, frame) }

    func move(_ new: SceneLayout.Box) {
        guard mode != .camera else { return }
        willChange?(true)
        boxes[mode] = new
        changed()
    }

    func set(_ new: SceneLayout.Mode) {
        if new != .camera, screenSize == nil {
            wanted = new
            screen.choose()
            return
        }
        guard mode != new else { return }
        willChange?(false)
        mode = new
        changed()
    }

    func chooseScreen() {
        wanted = mode == .camera ? .overlay : mode
        screen.choose()
    }

    private func screenChanged(_ size: CGSize?, _ new: CGRect?) {
        if size != screenSize { resized = time?() }
        crop = new
        screenSize = size
        if let t = time?() { switches.append((t, source, new)) }
        if size == nil {
            mode = .camera
            keys = nil
        } else {
            if let wanted { mode = wanted }
            wanted = nil
            // So they work while you are in the app you are showing.
            if keys == nil {
                keys = GlobalKeys([kVK_ANSI_1, kVK_ANSI_2, kVK_ANSI_3, kVK_Space]) { [weak self] i in
                    guard let self else { return }
                    if i < 3 { self.set(SceneLayout.Mode.allCases[i]) } else { self.onPauseKey?() }
                }
            }
        }
        changed()
    }

    private func sourceChanged(_ n: Int, _ t: Double, _ new: CGRect?) {
        source = n
        if screenSize != nil { crop = new }
        // What was noted since the size changed was about this file already.
        let from = resized.map { t - $0 < 0.5 ? min($0, t) : t } ?? t
        resized = nil
        for i in switches.indices where switches[i].at >= from { switches[i].source = n }
        switches.append((from, n, new))
        switches.sort { $0.at < $1.at }
        file.use(n, crop: new, from: from)
        onLayout?()
    }

    private func changed() {
        if let t = time?() { file.add(scene, at: t) }
        onLayout?()
    }

    func begin() {
        source = nil
        switches = []
        resized = nil
        file = SceneFile(frame: frame)
        file.add(scene, at: 0)
    }
}

/// On the shared screen, in the preview.
struct RemoveScreenButton: View {
    @ObservedObject var scene: SceneModel

    var body: some View {
        if let at = scene.corner {
            Button { scene.screen.stop() } label: {
                Image(systemName: "xmark.circle.fill").font(.system(size: 22)).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.7))
            }
            .buttonStyle(.plain).focusable(false)
            .accessibilityLabel("Remove screen")
            .howTo("Remove screen")
            .position(at)
        }
    }
}

/// Control, Option and a key, in any app.
final class GlobalKeys {
    private var refs: [EventHotKeyRef?] = []
    private var handler: EventHandlerRef?
    private let action: @MainActor (Int) -> Void

    init(_ codes: [Int], action: @escaping @MainActor (Int) -> Void) {
        self.action = action
        var kind = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, event, me in
            var id = EventHotKeyID()
            GetEventParameter(event, EventParamName(kEventParamDirectObject), EventParamType(typeEventHotKeyID), nil,
                              MemoryLayout<EventHotKeyID>.size, nil, &id)
            let keys = Unmanaged<GlobalKeys>.fromOpaque(me!).takeUnretainedValue()
            MainActor.assumeIsolated { keys.action(Int(id.id)) }
            return noErr
        }, 1, &kind, Unmanaged.passUnretained(self).toOpaque(), &handler)
        for (i, code) in codes.enumerated() {
            var ref: EventHotKeyRef?
            RegisterEventHotKey(UInt32(code), UInt32(controlKey | optionKey), EventHotKeyID(signature: 0x46544331, id: UInt32(i)),
                                GetApplicationEventTarget(), 0, &ref)
            refs.append(ref)
        }
    }

    deinit {
        for ref in refs { if let ref { UnregisterEventHotKey(ref) } }
        if let handler { RemoveEventHandler(handler) }
    }
}

/// Screen composition and frame choices, at the right of the camera's single line of controls.
struct SceneBar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var scene: SceneModel
    var compact = false

    var body: some View {
        HStack(spacing: compact ? 4 : 7) {
            if scene.screenSize == nil {
                Button { scene.chooseScreen() } label: {
                    HStack(spacing: 5) {
                        Image(systemName: "display")
                        if !compact { Text("Add screen...") }
                    }
                }
                .buttonStyle(.pill).accessibilityLabel("Add screen").howTo("Add screen")
            } else {
                PillMenu {
                    Button("Change screen...") { scene.chooseScreen() }
                    Button("Remove screen") { scene.screen.stop() }
                    Divider()
                    Picker("Layout", selection: Binding(get: { scene.mode }, set: { scene.set($0) })) {
                        Text("Just me").tag(SceneLayout.Mode.camera)
                        Text(scene.frame == .tall ? "Screen above me" : "Screen over me").tag(SceneLayout.Mode.overlay)
                        Text(scene.frame == .tall ? "Me above screen" : "Me over screen").tag(SceneLayout.Mode.background)
                    }.pickerStyle(.inline).labelsHidden()
                    if scene.mode == .background && scene.frame != .tall { Toggle("Fill", isOn: Binding(get: { scene.fill }, set: { scene.fill = $0 })) }
                    if let size = scene.recorded { Text("Screen \(Int(size.width))x\(Int(size.height))") }
                } face: {
                    Image(systemName: "display")
                    if !compact { Text("Screen") }
                }
                .accessibilityLabel("Screen layout").howTo("Add screen")
            }
            PillMenu {
                Picker("Frame", selection: $scene.frame) { ForEach(FrameShape.allCases) { Text($0.label).tag($0) } }
                    .pickerStyle(.inline).labelsHidden()
            } face: {
                Image(systemName: "aspectratio")
                if !compact { Text(scene.frame.label) }
            }
            .fixedSize().disabled(model.state != .idle).accessibilityLabel("Frame: \(scene.frame.label)").howTo("Frame")
        }
        .fixedSize().focusable(false).tourStop(.screen)
    }
}
