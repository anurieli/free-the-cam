import AppKit
import Assist
import Combine
import Interop
import Network
import SwiftUI

/// The Mac's network route, mounted external volumes and configured integrations.
@MainActor
final class WindowStatusModel: ObservableObject {
    struct Volume: Identifiable, Equatable {
        let url: URL
        let name: String
        var id: URL { url }
    }

    @Published private(set) var online: Bool?
    @Published private(set) var volumes: [Volume] = []
    @Published private(set) var agents: [AgentClient] = []
    private let monitor = NWPathMonitor()
    private var mounted: AnyCancellable?
    private var activated: AnyCancellable?
    private var checking = false

    init() {
        guard NSClassFromString("XCTestCase") == nil else { online = true; return }
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in if let self, self.online != online { self.online = online } }
        }
        monitor.start(queue: DispatchQueue(label: "OpenCam.network"))
        let center = NSWorkspace.shared.notificationCenter
        mounted = center.publisher(for: NSWorkspace.didMountNotification)
            .merge(with: center.publisher(for: NSWorkspace.didUnmountNotification), center.publisher(for: NSWorkspace.didRenameVolumeNotification))
            .receive(on: RunLoop.main).sink { [weak self] _ in self?.refresh() }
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
            let (found, connected) = await Task.detached(priority: .utility) {
                let keys: Set<URLResourceKey> = [.volumeIsInternalKey, .volumeIsLocalKey, .volumeLocalizedNameKey]
                let urls = FileManager.default.mountedVolumeURLs(includingResourceValuesForKeys: Array(keys), options: [.skipHiddenVolumes]) ?? []
                let volumes = urls.compactMap { url -> Volume? in
                    guard let values = try? url.resourceValues(forKeys: keys), values.volumeIsInternal == false, values.volumeIsLocal == true else { return nil }
                    return Volume(url: url, name: values.volumeLocalizedName ?? url.lastPathComponent)
                }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                let agents = AgentClient.allCases.filter { $0.connected == program }
                return (volumes, agents)
            }.value
            if volumes != found { volumes = found }
            if agents != connected { agents = connected }
            checking = false
        }
    }
}

/// Always in the upper right of the main window, above the current room.
struct WindowStatus: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: LibraryModel
    @ObservedObject var jobs: JobCenter
    @ObservedObject var ai = AIConnections.shared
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
        .onReceive(Timer.publish(every: 5, on: .main, in: .common).autoconnect()) { _ in system.refresh() }
    }

    private var icons: some View {
        HStack(spacing: 6) {
            status(healthy ? "checkmark.shield" : "exclamationmark.shield", health, tint: healthy ? (model.prepared ? Kit.green : Kit.quiet) : Kit.amber) {
                if !model.cameraAllowed { systemSettings("com.apple.preference.security?Privacy_Camera") }
                else if !model.micAllowed { systemSettings("com.apple.preference.security?Privacy_Microphone") }
                else if !model.lowDisk, model.prepared, (!model.ownCard && model.cameras.isEmpty) || model.mics.isEmpty { model.go(.record) }
                else { settings(.general) }
            }
            status(system.online == false ? "wifi.slash" : "wifi",
                   system.online.map { $0 ? "Internet connection available" : "No internet connection" } ?? "Checking internet connection",
                   tint: system.online == true ? Kit.green : system.online == false ? Kit.amber : Kit.quiet) {
                systemSettings("com.apple.Network-Settings.extension")
            }
            AISettingsButton(page: .connections) {
                symbol("sparkles", color: aiReady ? Kit.green : ai.connected == nil ? Kit.quiet : Kit.amber)
            }
            .buttonStyle(.plain).focusable(false).howTo("Window status", aiDescription).accessibilityLabel(aiDescription)
            if jobs.active > 0 {
                status("list.bullet.rectangle", "\(jobs.active) active \(jobs.active == 1 ? "job" : "jobs"). Open Jobs.", tint: Kit.green) {
                    if model.room == .jobs { jobs.close() } else { model.go(.jobs) }
                }
            }
            if model.hasFootage {
                status("film.stack", library.trouble.map { "Footage: " + $0 } ?? (library.state == .ready ? "Footage integration connected" : "Footage integration available"), tint: library.state == .ready && library.trouble == nil ? Kit.green : Kit.quiet) { settings(.general) }
            }
            ForEach(system.agents, id: \.self) { client in
                AISettingsButton(page: .overlays) { symbol(client == .code ? "terminal" : "link", color: Kit.green) }
                    .buttonStyle(.plain).focusable(false).howTo("Window status", "\(client.label) connected to OpenCam").accessibilityLabel("\(client.label) connected to OpenCam")
            }
            drives
        }
        .padding(.horizontal, 8).readingGlass(16)
    }

    private var healthy: Bool { model.cameraAllowed && model.micAllowed && !model.lowDisk && (!model.prepared || (model.ownCard || !model.cameras.isEmpty) && !model.mics.isEmpty) }
    private var health: String {
        if !model.cameraAllowed { return "Camera permission needed" }
        if !model.micAllowed { return "Microphone permission needed" }
        if model.lowDisk { return "Recording disk is low on space" }
        if model.prepared, !model.ownCard, model.cameras.isEmpty { return "No camera connected" }
        if model.prepared, model.mics.isEmpty { return "No microphone connected" }
        return model.prepared ? "Recording system ready" : "System permissions are being checked"
    }

    private var aiReady: Bool { ai.connected?.isEmpty == false || ai.kieKey }
    private var aiDescription: String {
        guard let connected = ai.connected else { return "Checking AI connections" }
        let names = AIEngine.allCases.filter { connected.contains($0) }.map(\.label) + (ai.kieKey ? ["KIE key saved"] : [])
        return names.isEmpty ? "Connect AI. No external AI is connected." : "AI connections: \(names.joined(separator: ", "))"
    }

    private struct Drive: Identifiable {
        let id: String, name: String, icon: String, mounted: Bool
        var url: URL?
        var library = false
        var description: String { "\(name): \(mounted ? "connected" : "not connected")" }
    }

    private var allDrives: [Drive] {
        var known = library.drives.map { drive in
            Drive(id: drive.id, name: drive.name, icon: drive.role == .card ? "sdcard" : "externaldrive", mounted: drive.mounted, library: true)
        }
        if let line = library.driveLine, !known.contains(where: { $0.name == line.name }) {
            known.append(Drive(id: "library-" + line.name, name: line.name, icon: "externaldrive", mounted: line.isIn, library: true))
        }
        let names = Set(known.map(\.name))
        return known + system.volumes.filter { !names.contains($0.name) && !names.contains($0.url.lastPathComponent) }
            .map { Drive(id: $0.url.path, name: $0.name, icon: "externaldrive", mounted: true, url: $0.url) }
    }

    private var drives: some View {
        let all = allDrives
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 10) {
                ForEach(all) { drive in
                    status(drive.icon, drive.description, tint: drive.mounted ? Kit.green : Kit.amber) { open(drive) }
                }
            }.fixedSize()
            if !all.isEmpty {
                Menu {
                    ForEach(all) { drive in Button(drive.description) { open(drive) } }
                } label: { symbol("externaldrive", color: all.allSatisfy(\.mounted) ? Kit.green : Kit.amber) }
                    .menuStyle(.borderlessButton).fixedSize().howTo("Window status", all.map(\.description).joined(separator: "\n"))
            }
        }
    }

    private func open(_ drive: Drive) {
        if drive.library {
            if model.room.place == nil || model.edit != nil { model.go(.all) }
            if library.shown != nil { library.showsDrives = true }
        } else if let url = drive.url {
            NSWorkspace.shared.open(url)
        }
    }

    private func settings(_ tab: SettingsTab) {
        tab.pick()
        NSApp.activate(ignoringOtherApps: true)
        openSettings()
    }

    private func systemSettings(_ pane: String) {
        if let url = URL(string: "x-apple.systempreferences:" + pane) { NSWorkspace.shared.open(url) }
    }

    private func status(_ icon: String, _ description: String, tint: Color, action: @escaping () -> Void) -> some View {
        Button(action: action) { symbol(icon, color: tint) }
            .buttonStyle(.plain).focusable(false).howTo("Window status", description).accessibilityLabel(description)
    }

    private func symbol(_ icon: String, color: Color) -> some View {
        Image(systemName: icon).font(.system(size: 15, weight: .medium))
            .foregroundStyle(color).frame(width: 24, height: 26).contentShape(Rectangle())
    }
}
