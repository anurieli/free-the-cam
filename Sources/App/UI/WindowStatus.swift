import AppKit
import Assist
import Combine
import Interop
import Network
import SwiftUI

/// The Mac's network route and AI clients configured to use OpenCam.
@MainActor
final class WindowStatusModel: ObservableObject {
    @Published private(set) var online: Bool?
    @Published private(set) var agents: [AgentClient] = []
    private let monitor = NWPathMonitor()
    private var activated: AnyCancellable?
    private var checking = false

    init() {
        guard NSClassFromString("XCTestCase") == nil else { online = true; return }
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in if let self, self.online != online { self.online = online } }
        }
        monitor.start(queue: DispatchQueue(label: "OpenCam.network"))
        activated = NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)
            .sink { [weak self] _ in self?.refresh() }
        refresh()
    }

    deinit { monitor.cancel() }

    func refresh() {
        guard NSClassFromString("XCTestCase") == nil, !checking else { return }
        checking = true
        let program = AgentSettings.program
        Task {
            let connected = await Task.detached(priority: .utility) {
                AgentClient.allCases.filter { $0.connected == program }
            }.value
            if agents != connected { agents = connected }
            checking = false
        }
    }
}

/// Always in the upper right of the main window, above the current room.
struct WindowStatus: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: LibraryModel
    @ObservedObject var recordings: TakeLibrary
    @ObservedObject var jobs: JobCenter
    @ObservedObject var ai = AIConnections.shared
    @ObservedObject var storage = StorageRegistry.shared
    @StateObject private var system = WindowStatusModel()
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        HStack(spacing: 8) {
            if model.room == .home, model.edit == nil, !model.recording {
                TimelineView(.everyMinute) { context in
                    KitLabel(context.date.formatted(.dateTime.weekday(.wide).month(.wide).day().locale(Locale(identifier: "en_US"))))
                }
                .padding(.leading, 16)
            }
            Spacer(minLength: 0)
            icons
        }
        .frame(height: 32)
        .overlayPreferenceValue(StatusTipKey.self) { tip in
            if let tip {
                GeometryReader { geometry in
                    StatusTipLayout(icon: geometry[tip.anchor]) { StatusTipPill(text: tip.text) }
                }
                .allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in system.refresh() }
    }

    private var icons: some View {
        HStack(spacing: 8) {
            status(healthy ? "checkmark.circle" : "exclamationmark.circle", health, title: readinessTitle, tint: healthy ? (model.prepared ? Kit.green : Kit.quiet) : Kit.amber) {
                if !model.cameraAllowed { systemSettings("com.apple.preference.security?Privacy_Camera") }
                else if !model.micAllowed { systemSettings("com.apple.preference.security?Privacy_Microphone") }
                else if model.lowDisk { settings(.storage) }
                else if model.mics.isEmpty, model.prepared { model.go(.record) }
                else { settings(.cameras) }
            }
            status(system.online == false ? "wifi.slash" : "wifi",
                   system.online.map { $0 ? "Internet available" : "No internet connection" } ?? "Checking internet connection",
                   tint: system.online == true ? Kit.green : system.online == false ? Kit.amber : Kit.quiet) {
                systemSettings("com.apple.Network-Settings.extension")
            }
            AISettingsButton(page: .connections) {
                symbol(aiReady ? "circle.fill" : "circle", color: aiReady ? Kit.green : ai.connected == nil ? Kit.quiet : Kit.amber, title: aiReady || ai.connected == nil ? "AI" : "Connect AI")
            }
            .buttonStyle(.plain).focusable(false).modifier(StatusHover(text: aiDescription))
            if jobs.active > 0 {
                status("clock", "\(jobs.active) active \(jobs.active == 1 ? "job" : "jobs")", title: "Jobs \(jobs.active)", tint: Kit.green) {
                    if model.room == .jobs { jobs.close() } else { model.go(.jobs) }
                }
            }
            storageStatus
        }
        .padding(.horizontal, 8).readingGlass(16)
    }

    private var readinessTitle: String {
        if !model.cameraAllowed { return "Camera permission" }
        if !model.micAllowed { return "Mic permission" }
        if model.lowDisk { return "Disk space" }
        if model.prepared, !model.ownCard, model.cameras.isEmpty { return "Camera offline" }
        if model.prepared, !model.ownCard, model.noPicture { return "Camera unavailable" }
        if model.prepared, model.mics.isEmpty { return "Mic offline" }
        return model.prepared ? "Ready" : "Checking"
    }

    private var healthy: Bool { model.cameraAllowed && model.micAllowed && !model.lowDisk && (!model.prepared || (model.ownCard || !model.cameras.isEmpty && !model.noPicture) && !model.mics.isEmpty) }
    private var health: String {
        if !model.cameraAllowed { return "Camera permission needed" }
        if !model.micAllowed { return "Microphone permission needed" }
        if model.lowDisk { return "Recording disk is low on space" }
        if model.prepared, !model.ownCard, model.cameras.isEmpty { return "No camera connected" }
        if model.prepared, !model.ownCard, model.noPicture { return "Camera unavailable" }
        if model.prepared, model.mics.isEmpty { return "No microphone connected" }
        return model.prepared ? "Recording system ready" : "System permissions are being checked"
    }

    private var aiReady: Bool { ai.connected?.isEmpty == false || ai.kieKey || !system.agents.isEmpty }
    private var aiDescription: String {
        let names = AIEngine.allCases.filter { ai.connected?.contains($0) == true }.map(\.label)
            + (ai.kieKey ? ["KIE key saved"] : []) + system.agents.map { "\($0.label) access" }
        if !names.isEmpty { return "AI: \(names.joined(separator: ", "))" }
        return ai.connected == nil ? "Checking AI connections" : "Connect AI"
    }

    private var storageStatus: some View {
        let drives = storage.drives(recordings: recordings.root, footage: library)
        let connected = drives.filter(\.connected).count
        let title = drives.isEmpty ? "Storage" : "Storage \(connected)/\(drives.count)"
        let description = drives.isEmpty ? "Register your storage drives" : drives.map(\.status).joined(separator: "  ·  ")
        return status("externaldrive", description, title: title, tint: drives.isEmpty ? Kit.quiet : connected == drives.count ? Kit.green : Kit.amber) { settings(.storage) }
    }

    private func settings(_ tab: SettingsTab) {
        tab.pick()
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    private func systemSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }

    private func status(_ icon: String, _ description: String, title: String? = nil, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { symbol(icon, color: tint, title: title) }
            .buttonStyle(.plain).focusable(false).modifier(StatusHover(text: description))
    }

    private func symbol(_ icon: String, color: Color, title: String? = nil) -> some View {
        HStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 14, weight: .medium)).foregroundStyle(color)
            if let title { Text(title).font(.system(size: 11.5, weight: .semibold)).foregroundStyle(.white) }
        }
        .padding(.horizontal, 3).frame(height: 26).contentShape(Rectangle()).fixedSize()
    }

}

/// The hovered symbol's label and its bounds, so the pill stays underneath it as the window changes size.
private struct StatusTip {
    let text: String
    let anchor: Anchor<CGRect>
}

private struct StatusTipKey: PreferenceKey {
    static let defaultValue: StatusTip? = nil

    static func reduce(value: inout StatusTip?, nextValue: () -> StatusTip?) {
        if let next = nextValue() { value = next }
    }
}

private struct StatusHover: ViewModifier {
    let text: String
    @State private var over = false

    func body(content: Content) -> some View {
        content
            .howTo("Window status", text, nativeTooltip: false)
            .accessibilityLabel(text)
            .onHover { over = $0 }
            .anchorPreference(key: StatusTipKey.self, value: .bounds) { over ? StatusTip(text: text, anchor: $0) : nil }
    }
}

/// An immediate, light pill with dark words. The symbol stays in place and the pill cannot catch the mouse.
struct StatusTipPill: View {
    let text: String

    var body: some View {
        Text(text).font(.system(size: 12, weight: .medium))
            .multilineTextAlignment(.center).foregroundStyle(Color(hex: 0x112233))
            .padding(.horizontal, 11).padding(.vertical, 6)
            .background(.white, in: Capsule())
    }
}

/// Center the pill under the symbol, except at the window edge where it must fit inside.
struct StatusTipLayout: Layout {
    let icon: CGRect

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        proposal.replacingUnspecifiedDimensions()
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard let pill = subviews.first else { return }
        let width = min(420, bounds.width)
        let ideal = pill.sizeThatFits(.unspecified)
        let size = ideal.width > width ? pill.sizeThatFits(.init(width: width, height: nil)) : ideal
        let x = min(max(icon.midX - size.width / 2, 0), max(0, bounds.width - size.width))
        pill.place(at: CGPoint(x: bounds.minX + x, y: bounds.minY + icon.maxY + 6), anchor: .topLeading, proposal: .init(size))
    }
}
