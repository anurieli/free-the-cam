import SwiftUI

/// Everything in the window fits at any size. Text, buttons and panels get smaller first. Then rows of controls go onto more lines.
enum Fit {
    static let smallest = CGSize(width: 800, height: 600)

    /// 1 in a window with room to spare, less in a smaller one.
    static func of(_ size: CGSize) -> Double { min(1, max(0.6, min(size.width / 1400, size.height / 860))) }
}

private struct FitKey: EnvironmentKey { static let defaultValue = 1.0 }
private struct StubKey: EnvironmentKey { static let defaultValue: UserDefaults? = nil }

extension EnvironmentValues {
    /// Set only for pictures of Settings: everything that would look at this Mac says Ready, and settings come from here, not from the person's.
    var stubbed: UserDefaults? {
        get { self[StubKey.self] }
        set { self[StubKey.self] = newValue }
    }
}

extension EnvironmentValues {
    var fit: Double {
        get { self[FitKey.self] }
        set { self[FitKey.self] = newValue }
    }
}

/// Side by side, on as many lines as it takes.
struct Flow: Layout {
    var spacing = 8.0, line = 6.0

    private func place(_ views: Subviews, _ width: Double) -> (frames: [CGRect], size: CGSize) {
        var rows: [[(Int, CGSize)]] = [[]], x = 0.0
        for (i, view) in views.enumerated() {
            var size = view.sizeThatFits(.unspecified)
            if size.width > width { size = view.sizeThatFits(.init(width: width, height: nil)) }
            if x > 0, x + size.width > width { rows.append([]); x = 0 }
            rows[rows.count - 1].append((i, size))
            x += size.width + spacing
        }
        var frames = Array(repeating: CGRect.zero, count: views.count), y = 0.0, widest = 0.0
        for row in rows where !row.isEmpty {
            let height = row.map(\.1.height).max() ?? 0
            if y > 0 { y += line }
            var x = 0.0
            for (i, size) in row {
                frames[i] = CGRect(x: x, y: y + (height - size.height) / 2, width: size.width, height: size.height)
                x += size.width + spacing
            }
            widest = max(widest, x - spacing)
            y += height
        }
        return (frames, CGSize(width: widest, height: y))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        place(subviews, proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (view, frame) in zip(subviews, place(subviews, bounds.width + 0.5).frames) {
            view.place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: .init(frame.size))
        }
    }
}

/// A name that can be clicked and changed. Return or clicking away keeps it, Esc does not.
struct NameField: View {
    @Binding var text: String?
    let done: () -> Void
    @FocusState private var focused: Bool
    @State private var clicks: Any?

    var body: some View {
        TextField("Name", text: Binding(get: { text ?? "" }, set: { if text != nil { text = $0 } }))
            .textFieldStyle(.roundedBorder).focused($focused).frame(minWidth: 80, idealWidth: 220, maxWidth: 260)
            .onSubmit { done() }
            .onExitCommand { text = nil }
            .onChange(of: focused) { _, now in if !now { done() } }
            .onAppear {
                focused = true
                clicks = NSEvent.addLocalMonitorForEvents(matching: .leftMouseDown) { event in
                    let hit = event.window?.contentView.flatMap { $0.hitTest($0.superview?.convert(event.locationInWindow, from: nil) ?? event.locationInWindow) }
                    if !(hit is NSText || hit is NSTextField) { DispatchQueue.main.async { done() } }
                    return event
                }
            }
            .onDisappear { if let clicks { NSEvent.removeMonitor(clicks) } }
    }
}
