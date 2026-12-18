import AVFoundation
import SwiftUI

/// A live device check using the same capture session and device choices as Record.
struct HomeCameraCheck: View {
    @ObservedObject var model: AppModel
    @State private var showPicture = false

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Color.black
                if model.cameraOn, model.cameraID != nil, model.cameraAllowed, !model.noPicture {
                    HomeLivePicture(session: model.engine.session, mirrored: model.isMirrored(model.cameraID))
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: model.cameraOn ? "video.slash" : "video").font(.system(size: 32, weight: .light)).foregroundStyle(.quiet)
                        Text(model.cameraOn ? "No camera picture" : "Test your camera and mic").font(.kit(.body))
                        if !model.cameraAllowed {
                            SettingsButton(pane: "Privacy_Camera")
                        } else if !model.cameraOn {
                            Button("Turn on") { model.turnOn() }.buttonStyle(.pill).howTo("Camera on and off")
                        } else if model.noPicture {
                            Button("Reconnect camera") { model.reconnectCamera() }.buttonStyle(.pill).howTo("Camera settings")
                        }
                    }
                    .padding(12)
                }
            }
            VStack(spacing: 6) {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 8) { devices; Spacer(minLength: 0); transport }
                    VStack(spacing: 6) { devices; transport }
                }
                HomeVideoStatus(clock: model.clock, cameraOn: model.cameraOn)
                    .apart(.leading).frame(height: 16).padding(.horizontal, 7)
                AudioPanel(meter: model.meter, mic: model.micName, muted: model.muted)
                    .apart().frame(height: 53)
            }
            .padding(.horizontal, 8).padding(.vertical, 8)
        }
        .clipShape(RoundedRectangle(cornerRadius: Kit.Corner.panel, style: .continuous))
        .glass()
    }

    private var devices: some View {
        HStack(spacing: 6) {
            PillMenu {
                Picker("Camera", selection: Binding(get: { model.ownCard ? AppModel.card : model.cameraID ?? "" }, set: { model.selectCamera($0) })) {
                    if model.cameraID == nil, !model.ownCard { Text("No camera").tag("") }
                    ForEach(model.cameras) { Text($0.name).tag($0.id) }
                    Divider()
                    Text("Camera records to its own card").tag(AppModel.card)
                }.pickerStyle(.inline).labelsHidden()
            } face: { Image(systemName: "video"); Text("Camera") }
                .howTo("Camera, mic and format", model.cameraName ?? "No camera")
            PillMenu {
                Picker("Mic", selection: Binding(get: { model.micID ?? "" }, set: { model.selectMic($0) })) {
                    if model.micID == nil { Text("No mic").tag("") }
                    ForEach(model.mics) { Text($0.name).tag($0.id) }
                }.pickerStyle(.inline).labelsHidden()
            } face: { Image(systemName: "mic"); Text("Mic") }
                .howTo("Camera, mic and format", model.micName ?? "No mic")
            Button { showPicture.toggle() } label: {
                Label("Picture", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(.pill).focusable(false).howTo("Camera settings")
            .popover(isPresented: $showPicture, arrowEdge: .bottom) { CameraPanel(model: model, clock: model.clock, scene: model.scene, deviceCheck: true).kitSheet() }
        }
        .fixedSize()
    }

    private var transport: some View {
        HStack(spacing: 6) {
            if model.cameraOn {
                Button { model.restCamera() } label: { Image(systemName: "power") }
                    .buttonStyle(.pill).howTo("Camera on and off", "Turn off the camera and mic").accessibilityLabel("Turn off the camera and mic")
            }
            Button { model.go(.record) } label: { Label("Record", systemImage: "record.circle") }
                .buttonStyle(.pill(on: true)).howTo("1. Record", "Open Record with these devices.")
        }
        .fixedSize()
    }
}

/// The actual incoming picture's dimensions and frame rate, independent of window layout.
private struct HomeVideoStatus: View {
    @ObservedObject var clock: ClockModel
    let cameraOn: Bool

    var body: some View {
        HStack(spacing: 12) {
            KitLabel("Video")
            Text(cameraOn && clock.width > 0 ? "\(clock.width) x \(clock.height)" : "No live picture")
            if cameraOn && clock.width > 0 {
                Text(String(format: "%.1f fps", clock.fps))
                if clock.dropped > 0 { Text("\(clock.dropped) dropped").foregroundStyle(Kit.amber) }
            }
        }
        .font(.kit(.small)).monospacedDigit().foregroundStyle(.quiet)
        .howTo("Levels", "The size and frame rate of the live camera picture.")
    }
}

/// A camera-only, aspect-fit layer. The recorder's own preview stays in its usual view.
private struct HomeLivePicture: NSViewRepresentable {
    let session: AVCaptureSession
    let mirrored: Bool

    func makeNSView(context: Context) -> Picture {
        let view = Picture()
        view.preview.session = session
        return view
    }

    func updateNSView(_ view: Picture, context: Context) {
        view.preview.setAffineTransform(mirrored ? CGAffineTransform(scaleX: -1, y: 1) : .identity)
    }

    final class Picture: NSView {
        let preview = AVCaptureVideoPreviewLayer()
        override init(frame: CGRect) {
            super.init(frame: frame)
            wantsLayer = true
            preview.videoGravity = .resizeAspect
            layer?.addSublayer(preview)
        }
        required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
        override func layout() {
            super.layout()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            preview.bounds = bounds
            preview.position = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.commit()
        }
    }
}
