import Editing
import SwiftUI

/// What Clean up runs when nothing is typed: each kind is on or off. All on is what it always did.
/// It runs them in this order, and each kind uses the settings it already has under its own gear.
struct CleanUpKinds: Equatable {
    static let repeatsKey = "cleanUpRepeats", slipsKey = "cleanUpSlips", fillersKey = "cleanUpFillers", pausesKey = "cleanUpPauses"

    var repeats = true, slips = true, fillers = true, pauses = true

    static func read(_ d: UserDefaults) -> Self {
        .init(repeats: d.object(forKey: repeatsKey) as? Bool ?? true, slips: d.object(forKey: slipsKey) as? Bool ?? true,
              fillers: d.object(forKey: fillersKey) as? Bool ?? true, pauses: d.object(forKey: pausesKey) as? Bool ?? true)
    }

    var any: Bool { repeats || slips || fillers || pauses }

    /// The ones that are off, as words: "pauses", "fillers and pauses".
    var off: String {
        let names = [(repeats, "repeats"), (slips, "slips"), (fillers, "fillers"), (pauses, "pauses")].filter { !$0.0 }.map(\.1)
        guard names.count > 1 else { return names.first ?? "" }
        return names.dropLast().joined(separator: ", ") + " and " + names[names.count - 1]
    }

    /// The small line under Clean up. Nothing when everything is on.
    var line: String {
        if !any { return "Everything is off" }
        return off.isEmpty ? "" : off.prefix(1).uppercased() + off.dropFirst() + " off"
    }
}

/// The gear next to Clean up: what it runs, with each kind's own settings, and the box for saying what to cut instead.
struct CleanUpGear: View {
    @Binding var request: String
    var busy = false
    /// Which kinds start opened. For pictures.
    var opened: Set<String> = []
    var go: () -> Void = {}
    @AppStorage(CleanUpKinds.repeatsKey) private var repeats = true
    @AppStorage(CleanUpKinds.slipsKey) private var slips = true
    @AppStorage(CleanUpKinds.fillersKey) private var fillers = true
    @AppStorage(CleanUpKinds.pausesKey) private var pauses = true
    @AppStorage("repeatWithin") private var within = 60.0
    @AppStorage("repeatAlike") private var alike = 0.7
    @AppStorage("fillerStrength") private var strength = Fillers.Strength.normal.rawValue
    @AppStorage("pauseLength") private var length = 0.7
    @AppStorage("pauseLeave") private var leave = 0.2
    @AppStorage("pauseRemove") private var remove = false
    @State private var open: Set<String> = []
    /// Where a kind's name starts: its switch and the space after it. Its settings start there too.
    private static let indent: CGFloat = 42

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            TextField("Or say what to cut", text: $request, axis: .vertical)
                .textFieldStyle(.roundedBorder).lineLimit(1...4).font(.system(size: 13))
                .onSubmit(go)
            Text(request.isEmpty ? "A normal clean up runs these, in this order." : "It cuts only what you wrote. The switches below are not used.")
                .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            VStack(alignment: .leading, spacing: 8) {
                kind("Repeats", $repeats, "Within \(Int(within)) seconds, \(Int((alike * 100).rounded()))% alike", help: "Cut repeats") { RepeatSettings(note: false) }
                kind("Slips", $slips, nil, help: "Clean up kinds") { EmptyView() }
                kind("Fillers", $fillers, (Fillers.Strength(rawValue: strength) ?? .normal) == .light ? "Light" : (Fillers.Strength(rawValue: strength) ?? .normal) == .tight ? "Tight" : "Normal", help: "How tight") { FillerSettings(note: false) }
                kind("Pauses", $pauses, "\(seconds(length)) seconds or more, " + (remove ? "removed" : "shortened to \(seconds(leave))"), help: "Cut long pauses") { PauseTools(note: false) }
            }
            .opacity(request.isEmpty ? 1 : 0.5).disabled(!request.isEmpty)
            if !request.isEmpty { Button("Cut this", action: go).disabled(busy).howTo("Tell it what to cut") }
            AISettingsButton(page: .cleanUp) { Text("AI settings").font(.system(size: 11)) }
                .buttonStyle(.link).focusable(false).howTo("AI settings", "Opens the AI settings, where you pick who reads your transcript.")
        }
        .padding(16).frame(width: 280)
        .onAppear { open = opened }
    }

    private func seconds(_ v: Double) -> String { v.formatted(.number.precision(.fractionLength(0...2))) }

    /// A switch, what it is set to, and under the arrow the settings that kind already has.
    private func kind<S: View>(_ name: String, _ on: Binding<Bool>, _ summary: String?, help: String, @ViewBuilder settings: () -> S) -> some View {
        let hasSettings = S.self != EmptyView.self
        return VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .top, spacing: 6) {
                Toggle("", isOn: on).toggleStyle(.switch).controlSize(.mini).labelsHidden().accessibilityLabel(name)
                VStack(alignment: .leading, spacing: 1) {
                    Text(name).font(.system(size: 13, weight: .semibold))
                    if let summary { Text(summary).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                Spacer(minLength: 0)
                if hasSettings {
                    Button { if open.contains(name) { open.remove(name) } else { open.insert(name) } } label: {
                        Image(systemName: open.contains(name) ? "chevron.down" : "chevron.right").font(.system(size: 10, weight: .semibold)).frame(width: 16, height: 16)
                    }
                    .buttonStyle(.borderless).focusable(false).accessibilityLabel("\(name) settings").accessibilityValue(open.contains(name) ? "Open" : "Closed").howTo(help)
                }
            }
            if hasSettings, open.contains(name) { settings().padding(.top, 2).padding(.leading, Self.indent) }
        }
        .howTo(help)
    }
}
