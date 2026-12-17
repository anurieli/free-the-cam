import AppKit
import Call
import SwiftUI

/// In the Podcast room, above the picture: add your guest, by a link or by sharing a call's window. While a call is on, it says
/// how the call is and holds its menu.
struct CallPill: View {
    @ObservedObject var model: AppModel
    @ObservedObject var call: CallModel
    @ObservedObject var scene: SceneModel
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        PillMenu {
            if call.isOn {
                Button("Copy Guest Link") { call.copyLink() }.disabled(call.phase != .on)
                ForEach(call.state.guests) { Text(line($0)) }
                Divider()
            } else {
                Button("Invite With a Link") { call.start() }
            }
            Button(scene.screenSize != nil ? "Change Screen..." : "Share a Call's Window...") { scene.chooseScreen() }
            if call.isOn {
                Divider()
                Button("End Call") { call.end() }.disabled(call.phase != .on || model.state != .idle)
                Button("Leave Now") { call.leave() }
            }
            Divider()
            Button("Calls Settings...") {
                SettingsTab.calls.pick()
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            Button("How to Invite a Guest...") { model.openHowTo("Invite with a link") }
        } face: {
            Image(systemName: call.isOn ? "person.2.wave.2" : scene.screenSize == nil ? "person.crop.rectangle.badge.plus" : "display")
            Text(title)
        }
        .fixedSize()
        .howTo(call.isOn ? "Invite with a link" : "Record a call")
    }

    private var title: String {
        guard call.isOn else { return scene.screenSize != nil ? "Change screen..." : "Add your guest..." }
        if call.phase == .ending {
            let left = call.left.values.reduce(0, +)
            return left > 0 ? "Getting the rest, \(megabytes(left))" : "Ending the call"
        }
        switch call.state.room {
        case .idle, .connecting: return "Joining the call"
        case .reconnecting: return "Joining again"
        case .disconnected: return "Not in the call"
        case .connected:
            guard let first = call.state.guests.first else { return "Waiting for your guest" }
            return call.state.guests.count == 1 ? call.name(of: first.id) : "\(call.state.guests.count) guests"
        }
    }

    private func line(_ g: CallGuest) -> String {
        var out = call.name(of: g.id)
        if !g.canRecord { out += ": only the call's copy, their browser can't record" } else if let left = call.left[g.id], left > 0 { out += ": sending, \(megabytes(left)) left" }
        if !g.camera { out += ", camera off" }
        if !g.mic { out += ", mic off" }
        if g.quality == "poor" || g.quality == "lost" { out += ", weak connection" }
        return out
    }

    private func megabytes(_ bytes: Int) -> String { "\(max(1, bytes / 1_000_000)) MB" }
}
