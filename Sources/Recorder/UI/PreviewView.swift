import AVFoundation
import SwiftUI

/// The camera picture. One layer for the life of the window: rebuilding it would disturb the session.
struct PreviewView: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> PreviewNSView { PreviewNSView(model: model) }
    func updateNSView(_ view: PreviewNSView, context: Context) {}
}

final class PreviewNSView: NSView {
    private let model: AppModel

    init(model: AppModel) {
        self.model = model
        super.init(frame: .zero)
        let preview = AVCaptureVideoPreviewLayer()
        preview.videoGravity = .resizeAspect
        preview.backgroundColor = NSColor.black.cgColor
        preview.session = model.engine.session
        layer = preview
        wantsLayer = true
    }

    required init?(coder: NSCoder) { fatalError("not used") }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let window { model.window = window }
    }
}

struct PreviewArea: View {
    @ObservedObject var model: AppModel
    @ObservedObject var prompter: PrompterModel

    var body: some View {
        ZStack {
            PreviewView(model: model)
            emptyMessage
            GeometryReader { geo in
                if prompter.layout == .overlay, prompter.script != nil {
                    VStack(spacing: 0) {
                        PrompterHeader(voice: model.voice)
                        PrompterView(model: prompter, overlay: true)
                    }
                        .frame(width: geo.size.width, height: geo.size.height / 3)
                        .background(Color.black.opacity(0.6))
                }
            }
            VStack(spacing: 12) {
                Spacer()
                if let flash = model.flash {
                    Text(flash)
                        .font(.system(size: 26, weight: .bold))
                        .padding(.horizontal, 24).padding(.vertical, 12)
                        .background(.black.opacity(0.75), in: Capsule())
                }
                HStack(spacing: 12) {
                    RecBadge(state: model.state, clock: model.clock)
                    if model.cutting { Badge("Cutting...", color: .orange) }
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, model.muted ? 0 : 16)
                if model.muted {
                    Text("MUTED")
                        .font(.system(size: 34, weight: .black))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(Color.red.opacity(0.9))
                }
            }
            .allowsHitTesting(false)
        }
        .background(Color.black)
        .clipped()
    }

    @ViewBuilder private var emptyMessage: some View {
        if !model.prepared {
            message("Starting the camera...")
        } else if !model.cameraAllowed {
            VStack(spacing: 16) {
                message("Free the Cam is not allowed to use the camera")
                SettingsButton(pane: "Privacy_Camera")
            }
        } else if model.cameras.isEmpty {
            message("No camera connected")
        }
    }

    private func message(_ text: String) -> some View {
        Text(text).font(.system(size: 28, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
    }
}

/// Opens System Settings at a privacy pane.
struct SettingsButton: View {
    let pane: String

    var body: some View {
        Button("Open System Settings") {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?\(pane)") {
                NSWorkspace.shared.open(url)
            }
        }
        .focusable(false)
    }
}

struct Badge: View {
    let text: String
    let color: Color

    init(_ text: String, color: Color) {
        self.text = text
        self.color = color
    }

    var body: some View {
        Text(text)
            .font(.system(size: 20, weight: .bold))
            .foregroundStyle(.black)
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(color, in: Capsule())
    }
}

struct RecBadge: View {
    let state: EngineState
    @ObservedObject var clock: ClockModel

    var body: some View {
        switch state {
        case .idle: EmptyView()
        case .finishing: Badge("Saving...", color: .white)
        case .recording, .paused:
            HStack(spacing: 10) {
                Circle().fill(state == .recording ? Color.red : .yellow).frame(width: 16, height: 16)
                Text(state == .recording ? "REC" : "PAUSED")
                Text(clockText(clock.time)).monospacedDigit()
            }
            .font(.system(size: 22, weight: .bold))
            .foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(.black.opacity(0.7), in: Capsule())
        }
    }
}

func clockText(_ seconds: Double) -> String {
    let s = seconds.isFinite ? max(0, Int(seconds)) : 0
    return s >= 3600
        ? String(format: "%d:%02d:%02d", s / 3600, s / 60 % 60, s % 60)
        : String(format: "%02d:%02d", s / 60, s % 60)
}

func sizeText(_ bytes: Int64) -> String {
    let gb = Double(bytes) / 1e9
    if gb >= 100 { return String(format: "%.0f GB", gb) }
    return gb >= 1 ? String(format: "%.1f GB", gb) : String(format: "%.0f MB", gb * 1000)
}
