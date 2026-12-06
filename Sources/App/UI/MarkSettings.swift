import AppKit
import Capture
import SwiftUI

/// How far each mark button reaches. Set by right-clicking the button.
@MainActor
final class MarkSettings: ObservableObject {
    enum Panel: String { case scrap, cutIn, cutOut, back }

    @Published var scrap: ScrapRule { didSet { save() } }
    /// Seconds before the press.
    @Published var cutInBack: Double { didSet { save() } }
    @Published var cutOutBack: Double { didSet { save() } }
    @Published var backLines: Int { didSet { save() } }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func number(_ key: String, _ range: ClosedRange<Double>, _ normal: Double) -> Double {
            guard let saved = defaults.object(forKey: "mark." + key) as? Double else { return normal }
            return min(max(saved, range.lowerBound), range.upperBound)
        }
        let normal = ScrapRule()
        scrap = ScrapRule(
            window: number("scrapWindow", Self.windowRange, normal.window),
            fallback: number("scrapFallback", Self.fallbackRange, normal.fallback),
            gap: number("scrapGap", Self.gapRange, normal.gap))
        cutInBack = number("cutInBack", Self.backRange, 0)
        cutOutBack = number("cutOutBack", Self.backRange, 0)
        backLines = Int(number("backLines", 1...10, 1))
    }

    static let windowRange = 5.0...120.0
    static let fallbackRange = 1.0...60.0
    static let gapRange = 0.2...3.0
    static let backRange = 0.0...10.0

    private func save() {
        let values = ["scrapWindow": scrap.window, "scrapFallback": scrap.fallback, "scrapGap": scrap.gap,
                      "cutInBack": cutInBack, "cutOutBack": cutOutBack, "backLines": Double(backLines)]
        for (key, value) in values { defaults.set(value, forKey: "mark." + key) }
    }
}

struct MarkSettingsView: View {
    @ObservedObject var settings: MarkSettings
    let panel: MarkSettings.Panel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch panel {
            case .scrap:
                Text("Scrap").font(.headline)
                row("Look back for a pause", seconds(settings.scrap.window), $settings.scrap.window, MarkSettings.windowRange, 5)
                row("If there is no pause, mark", seconds(settings.scrap.fallback), $settings.scrap.fallback, MarkSettings.fallbackRange, 1)
                row("Silence that counts as a pause", seconds(settings.scrap.gap), $settings.scrap.gap, MarkSettings.gapRange, 0.1)
            case .cutIn:
                Text("Cut in").font(.headline)
                row("Start before I press", seconds(settings.cutInBack), $settings.cutInBack, MarkSettings.backRange, 0.25)
            case .cutOut:
                Text("Cut out").font(.headline)
                row("End before I press", seconds(settings.cutOutBack), $settings.cutOutBack, MarkSettings.backRange, 0.25)
            case .back:
                Text("Back line").font(.headline)
                Stepper(value: $settings.backLines, in: 1...10) { label("Lines per press", "\(settings.backLines)") }
            }
        }
        .padding(18)
        .frame(width: 330)
        .environment(\.isEnabled, true)  // the button may be off, its settings are not
    }

    private func seconds(_ value: Double) -> String { value.formatted(.number.precision(.fractionLength(0...2))) + " s" }

    private func row(_ name: String, _ shown: String, _ value: Binding<Double>, _ range: ClosedRange<Double>, _ step: Double) -> some View {
        Stepper(value: value, in: range, step: step) { label(name, shown) }
    }

    private func label(_ name: String, _ value: String) -> some View {
        HStack {
            Text(name)
            Spacer()
            Text(value).monospacedDigit().bold()
        }
    }
}

/// Catches right-click and Control-click, and lets every other event through.
struct RightClick: NSViewRepresentable {
    let action: () -> Void

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { view.action = action }

    final class Catcher: NSView {
        var action: () -> Void = {}

        override func hitTest(_ point: NSPoint) -> NSView? {
            guard let event = NSApp.currentEvent else { return nil }
            let right = event.type == .rightMouseDown
                || (event.type == .leftMouseDown && event.modifierFlags.contains(.control))
            return right ? super.hitTest(point) : nil
        }

        override func rightMouseDown(with event: NSEvent) { action() }
        override func mouseDown(with event: NSEvent) { action() }
    }
}
