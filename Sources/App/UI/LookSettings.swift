import SwiftUI

/// The wallpaper behind the window: one of three, or a picture of yours.
struct LookSettings: View {
    @ObservedObject private var look = Look.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Wallpaper").font(.system(size: 22, weight: .light)).accessibilityAddTraits(.isHeader)
            HStack(spacing: 12) {
                ForEach(Wallpaper.allCases) { wallpaper in
                    if wallpaper != .own || look.hasOwn { tile(wallpaper) }
                }
            }
            HStack(spacing: 10) {
                Button(look.hasOwn ? "Choose another picture..." : "Use your own picture...") { look.choose() }
                    .buttonStyle(.pill).help("Any photo or picture on this Mac. Free the Cam keeps its own copy, and yours is never changed.")
                if let problem = look.problem { Text(problem).font(.kit(.small)).foregroundStyle(Kit.amber) }
            }
            Text("It's only behind the window. It is never in a recording or a video, and your camera's picture is never tinted by it. Panels get darker by themselves over a bright picture, so words stay easy to read.")
                .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            KitLine()
            Text("Free the Cam follows Reduce Transparency, Increase Contrast and Reduce Motion in System Settings, Accessibility.")
                .font(.callout).foregroundStyle(.quiet).fixedSize(horizontal: false, vertical: true)
            Button("How the wallpaper works") { AppModel.shared.openHowTo("Wallpaper") }.buttonStyle(.kitLink)
        }
        .padding(24)
        .frame(width: 640, alignment: .leading)
    }

    private func tile(_ wallpaper: Wallpaper) -> some View {
        let on = look.wallpaper == wallpaper, shape = RoundedRectangle(cornerRadius: Kit.Corner.card, style: .continuous)
        return Button { look.pick(wallpaper) } label: {
            VStack(spacing: 7) {
                WallpaperThumb(wallpaper: wallpaper)
                    .frame(height: 84).clipShape(shape)
                    .overlay { shape.strokeBorder(.white.opacity(on ? 1 : 0.3), lineWidth: on ? 2.5 : 1) }
                Text(wallpaper.label).font(.system(size: 12, weight: on ? .semibold : .regular))
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle()).frame(maxWidth: 150)
        .accessibilityLabel(wallpaper.label).accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Small, and drawn once.
private struct WallpaperThumb: View {
    let wallpaper: Wallpaper
    @ObservedObject private var look = Look.shared
    @State private var image: CGImage?

    var body: some View {
        GeometryReader { geo in
            ZStack {
                wallpaper.solid
                if let image { Image(decorative: image, scale: 1).resizable().scaledToFill().frame(width: geo.size.width, height: geo.size.height) }
            }
        }
        .onAppear { image = look.thumb(wallpaper) }
        // Theirs can be another picture now.
        .onReceive(look.$pictures.dropFirst()) { _ in if wallpaper == .own { image = look.thumb(.own) } }
    }
}

extension View {
    /// The settings window stands on the wallpaper too.
    func settingsWindow() -> some View { modifier(SettingsWindow()) }
    /// A page on glass.
    func settingsPanel() -> some View { foregroundStyle(.white).glass() }
}

private struct SettingsWindow: ViewModifier {
    @State private var size = CGSize.zero

    func body(content: Content) -> some View {
        content
            .foregroundStyle(.white)
            .environment(\.windowSize, size)
            .background { WallpaperView(quiet: true).environment(\.windowSize, size) }
            .background { SeeThroughBar() }
            .ignoresSafeArea()
            .coordinateSpace(name: WindowSpace.name)
            .onGeometryChange(for: CGSize.self) { $0.size } action: { size = $0 }
    }
}

/// Lets the wallpaper go under a window's title bar, and keeps the title.
private struct SeeThroughBar: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { Probe() }
    func updateNSView(_ view: NSView, context: Context) {}

    private final class Probe: NSView {
        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            window?.titlebarAppearsTransparent = true
            window?.titlebarSeparatorStyle = .none
            window?.styleMask.insert(.fullSizeContentView)
        }
    }
}
