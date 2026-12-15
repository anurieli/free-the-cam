import SwiftUI

/// A place in the app, with a row in the sidebar. Only rooms that work have one: nothing says "coming soon".
/// A new room is a case here, its words and icon below, and a view in `MainView`.
enum AppRoom: String, CaseIterable, Identifiable {
    case home, ideas, record, cutting, skills, styles

    var id: String { rawValue }
    /// Home and the rooms that come from the person's own folders. They are only there with something in them.
    var content: ContentRoom? { ContentRoom(rawValue: rawValue) }
    init(_ room: ContentRoom) { self = AppRoom(rawValue: room.rawValue)! }
    var label: String { content?.label ?? (self == .record ? "Record" : "Cutting room") }
    var icon: String { content?.icon ?? (self == .record ? "record.circle" : "scissors") }
    var help: (entry: String, text: String) {
        switch self {
        case .home: return ("Home", "What needs you, and what is new.")
        case .ideas: return ("Ideas", "Your ideas, from your own files.")
        case .skills: return ("Skills folder", "What Claude knows how to do with your videos.")
        case .styles: return ("Styles folder", "Looks for a finished video.")
        case .record: return ("1. Record", "Your camera, your script and the record button.")
        case .cutting: return ("Open a take", "Everything you recorded. Click a take to cut it.")
        }
    }
}

/// The rooms, the last take, How to and Settings. Only icons in a small window.
struct Sidebar: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: TakeLibrary
    @ObservedObject var content: ContentModel
    /// Only icons.
    let small: Bool
    @Environment(\.openSettings) private var openSettings

    static func width(small: Bool) -> Double { small ? 76 : 226 }
    /// Where macOS puts its three buttons.
    static let lights = 34.0

    var body: some View {
        VStack(alignment: small ? .center : .leading, spacing: 2) {
            brand.frame(maxWidth: .infinity, alignment: small ? .center : .leading).padding(.top, Self.lights).padding(.bottom, 14).background(WindowHandle())
            ForEach(AppRoom.allCases.filter { $0.content.map(content.shows) ?? true }) { room in
                row(room.label, room.icon, on: model.room == room, count: count(room)) { model.go(room) }
                    .howTo(room.help.entry, room.help.text)
                    .modifier(TakesStop(on: room == .cutting))
            }
            Spacer(minLength: 12)
            if !small { LastTake(model: model, library: library).padding(.bottom, 8) }
            row("How to", "questionmark.circle", on: false) { model.showHelp.toggle() }
                .help("How to use Free the Cam. Or press ? with the mouse on something.")
            row("Settings", "gearshape", on: false) {
                NSApp.activate(ignoringOtherApps: true)
                openSettings()
            }
            .howTo("Wallpaper", "Settings: the wallpaper, where takes go, what happens after each one, and more.")
        }
        .padding(.horizontal, small ? 10 : 12).padding(.vertical, 14)
        .frame(width: Self.width(small: small))
        .frame(maxHeight: .infinity, alignment: .top)
        .glass(Kit.Corner.sidebar)
    }

    private func count(_ room: AppRoom) -> Int? {
        room == .cutting ? library.takes.filter { $0.partOf == nil }.count : room.content.flatMap(content.count)
    }

    private var brand: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? ""
        return HStack(spacing: 9) {
            Image(systemName: "video").font(.system(size: 17, weight: .medium)).frame(width: 22)
            if !small {
                Text("Free the Cam").font(.system(size: 17, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 0)
                Text(version).font(.system(size: 11)).monospacedDigit().foregroundStyle(.quiet)
            }
        }
        .padding(.horizontal, small ? 0 : 10)
        .help("Free the Cam \(version)")
        .accessibilityElement(children: .ignore).accessibilityLabel("Free the Cam \(version)")
    }

    private func row(_ title: String, _ icon: String, on: Bool, count: Int? = nil, _ go: @escaping () -> Void) -> some View {
        Button(action: go) {
            HStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 15, weight: .regular)).frame(width: 20)
                if !small {
                    Text(title).font(.kit(.row)).lineLimit(1)
                    Spacer(minLength: 0)
                    if let count, count > 0 { CountPill(count) }
                }
            }
        }
        .buttonStyle(RowStyle(on: on, small: small))
        .accessibilityLabel(title).accessibilityAddTraits(on ? .isSelected : [])
    }

    private struct TakesStop: ViewModifier {
        let on: Bool
        func body(content: Content) -> some View { if on { content.tourStop(.takes) } else { content } }
    }

    private struct RowStyle: ButtonStyle {
        let on: Bool, small: Bool

        func makeBody(configuration: Configuration) -> some View { Face(configuration: configuration, on: on, small: small) }

        private struct Face: View {
            let configuration: Configuration, on: Bool, small: Bool
            @State private var over = false

            var body: some View {
                let shape = RoundedRectangle(cornerRadius: 13, style: .continuous)
                configuration.label
                    .padding(.horizontal, small ? 0 : 10).frame(height: 36).frame(maxWidth: .infinity, alignment: small ? .center : .leading)
                    .background(.white.opacity(on ? 0.18 : over ? 0.08 : 0), in: shape)
                    .overlay { if on { shape.strokeBorder(.white.opacity(0.4)) } }
                    .contentShape(shape)
                    .opacity(configuration.isPressed ? 0.75 : 1)
                    .onHover { over = $0 }
            }
        }
    }
}

/// The newest take, so what you just recorded is one click away, and says what is happening to it.
private struct LastTake: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: TakeLibrary
    @State private var over = false

    var body: some View {
        if let take = library.takes.filter({ $0.partOf == nil }).max(by: { $0.date < $1.date }), model.state == .idle {
            Button { model.openEditor(take) } label: {
                HStack(spacing: 10) {
                    ZStack {
                        Color.black.opacity(0.4)
                        if let picture = library.pictures[take.id] { Image(nsImage: picture).resizable().scaledToFill() }
                    }
                    .frame(width: 44, height: 44).clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(take.title).font(.system(size: 12.5, weight: .medium)).lineLimit(1)
                        Text(status(take)).font(.system(size: 11)).foregroundStyle(failed(take) ? Kit.amber : Kit.quiet).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .padding(8)
                .background(.white.opacity(over ? 0.14 : 0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
            .buttonStyle(.plain).focusable(false)
            .onHover { over = $0 }
            .howTo("Last take", "Your last take: \(take.title). Click to cut it.")
            .accessibilityLabel("Last take, \(take.title)")
        }
    }

    private func failed(_ take: TakeItem) -> Bool { if case .failed? = model.takeStatus[take.name] { return true } else { return false } }

    private func status(_ take: TakeItem) -> String {
        let after = model.takeAfter[take.name] ?? .nothing
        switch model.takeStatus[take.name] {
        case .waiting?, .running?: return after.busy
        case .saved?: return "\(clockText(take.length)), \(after.done.prefix(1).lowercased() + after.done.dropFirst())"
        case .failed?: return "Saved here. See the take for more."
        case .local?, nil: return "\(clockText(take.length)), last take"
        }
    }
}

/// Puts macOS's three window buttons inside the sidebar, and lets the wallpaper go under them.
struct WindowDress: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) { (view as? Probe)?.place() }

    final class Probe: NSView {
        private var watching: [NSObjectProtocol] = []

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            watching.forEach(NotificationCenter.default.removeObserver)
            watching = []
            guard let window else { return }
            window.titlebarAppearsTransparent = true
            window.titleVisibility = .hidden
            window.styleMask.insert(.fullSizeContentView)
            window.titlebarSeparatorStyle = .none
            // macOS puts the buttons back where they were after each of these.
            for name in [NSWindow.didResizeNotification, NSWindow.didExitFullScreenNotification, NSWindow.didBecomeKeyNotification, NSWindow.didResignKeyNotification, NSWindow.didChangeScreenNotification] {
                watching.append(NotificationCenter.default.addObserver(forName: name, object: window, queue: .main) { [weak self] _ in MainActor.assumeIsolated { self?.place() } })
            }
            place()
            DispatchQueue.main.async { [weak self] in self?.place() }
        }

        /// 14 in from the sidebar's corner.
        func place() {
            guard let window, !window.styleMask.contains(.fullScreen) else { return }
            let buttons = [NSWindow.ButtonType.closeButton, .miniaturizeButton, .zoomButton].compactMap { window.standardWindowButton($0) }
            guard buttons.count == 3, let bar = buttons[0].superview, let box = bar.superview, let frame = box.superview else { return }
            let height = 52.0
            if box.frame.height != height { box.frame = CGRect(x: 0, y: frame.bounds.height - height, width: frame.bounds.width, height: height) }
            for (i, button) in buttons.enumerated() {
                let at = CGPoint(x: 25 + Double(i) * 20, y: (bar.frame.height - 33 - button.frame.height / 2).rounded())
                if button.frame.origin != at { button.setFrameOrigin(at) }
            }
        }

        override func hitTest(_ point: NSPoint) -> NSView? { nil }
    }
}

/// Moves the window when dragged, and fills the screen on a double-click, like a title bar.
struct WindowHandle: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Handle() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Handle: NSView {
        override func mouseDown(with event: NSEvent) {
            if event.clickCount == 2 { window?.performZoom(nil) } else { window?.performDrag(with: event) }
        }
    }
}
