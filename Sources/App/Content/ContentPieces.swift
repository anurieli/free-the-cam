import Ideas
import SwiftUI

/// What the rooms can ask of the rest of the app.
struct ContentActions {
    var go: (ContentRoom) -> Void = { _ in }
    /// Says a few words over the room for a moment.
    var say: (String) -> Void = { _ in }
    var openTake: (TakeItem) -> Void = { _ in }
    /// Puts an idea's script in the prompter, in Record.
    var record: (Idea) -> Void = { _ in }
    /// Opens Generate Script with an idea in it.
    var write: (Idea) -> Void = { _ in }
}

extension View {
    /// Glass a step darker, for small words over a bright part of the wallpaper.
    func readingGlass(_ corner: Double = Kit.Corner.panel, on: Bool = false) -> some View {
        background(on ? Color.white.opacity(0.22) : Color(hex: 0x0c2238, opacity: 0.34), in: RoundedRectangle(cornerRadius: corner, style: .continuous))
            .glass(corner)
            .overlay { if on { RoundedRectangle(cornerRadius: corner, style: .continuous).strokeBorder(.white.opacity(0.5)).allowsHitTesting(false) } }
    }
}

/// The one thing to do here, in white.
struct MainPillStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var still

    func makeBody(configuration: Configuration) -> some View {
        configuration.label.font(.system(size: 12, weight: .semibold)).lineLimit(1).foregroundStyle(Color(hex: 0x112233))
            .padding(.horizontal, 13).frame(height: 28)
            .background(.white.opacity(0.92), in: Capsule()).contentShape(Capsule())
            .opacity(enabled ? configuration.isPressed ? 0.8 : 1 : 0.45)
            .scaleEffect(configuration.isPressed && !still ? 0.97 : 1).animation(Kit.quick, value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == MainPillStyle {
    static var mainPill: MainPillStyle { MainPillStyle() }
}

/// The top of a room: a line of what it is, its name, and what finds things in it.
struct RoomHead<Tools: View>: View {
    let line: String, title: String
    @ViewBuilder let tools: Tools
    @Environment(\.fit) private var fit

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(line).font(.kit(.small)).foregroundStyle(.quiet).lineLimit(1)
            RoomTitle(title).padding(.top, 4)
            tools
        }
        .padding(.horizontal, 22).padding(.vertical, fit < 0.8 ? 14 : 18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .glass()
    }
}

struct SearchField: View {
    let prompt: String
    @Binding var text: String

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "magnifyingglass").font(.system(size: 14, weight: .medium)).accessibilityHidden(true)
            TextField("", text: $text, prompt: Text(prompt).foregroundStyle(Kit.quiet)).textFieldStyle(.plain).font(.system(size: 15)).accessibilityLabel(prompt)
            if !text.isEmpty {
                Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }.buttonStyle(.plain).foregroundStyle(.quiet).help("Clears the search.").accessibilityLabel("Clear the search")
            }
        }
        .padding(.horizontal, 16).frame(height: 40)
        .background(.white.opacity(0.14), in: Capsule()).overlay(Capsule().strokeBorder(.white.opacity(0.28)).allowsHitTesting(false))
    }
}

/// A heading in a page, with how many there are.
struct PartTitle: View {
    let text: String
    var count: String?

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 8) {
            Text(text).font(.kit(.title)).accessibilityAddTraits(.isHeader)
            if let count { Text(count).font(.kit(.small)).foregroundStyle(.quiet).monospacedDigit() }
        }
        .lineLimit(1)
    }
}

/// A clip or a take, with its length in the corner.
struct Tile: View {
    var picture: NSImage?, file: URL?
    let width: Double, height: Double
    var top: String?, bottom: String?

    var body: some View {
        ZStack {
            Color.black.opacity(0.4)
            if let picture { Image(nsImage: picture).resizable().scaledToFill() } else if let file { Thumb(url: file) } else { Image(systemName: "film").font(.system(size: 18)).foregroundStyle(.quiet) }
        }
        .frame(width: width, height: height)
        .overlay(alignment: .topLeading) { if let top { CornerPill(top).padding(6) } }
        .overlay(alignment: .bottomTrailing) { if let bottom { CornerPill(bottom).padding(6) } }
        .clipShape(RoundedRectangle(cornerRadius: Kit.Corner.card, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: Kit.Corner.card, style: .continuous))
    }
}

/// Something that could not be done, or why a job can't start, with a way to put it away.
struct ContentProblem: View {
    @ObservedObject var content: ContentModel

    var body: some View {
        let gone = content.gone.map(\.name), text = content.problem ?? (gone.isEmpty ? nil : "The folder for \(gone.formatted(.list(type: .and).locale(Locale(identifier: "en_US")))) can't be opened. Is its disk plugged in?")
        if let block = content.blocked {
            HStack(spacing: 10) {
                BlockNote(block: block)
                Spacer(minLength: 8)
                Button("Not now") { content.dropBlocked() }.buttonStyle(.pill)
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).glass()
        }
        if let text {
            HStack(spacing: 10) {
                Image(systemName: "exclamationmark.circle.fill").foregroundStyle(Kit.amber).accessibilityHidden(true)
                Text(text).font(.kit(.body)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
                Spacer(minLength: 8)
                if content.problem != nil { Button("OK") { content.problem = nil }.buttonStyle(.pill) }
            }
            .padding(.horizontal, 16).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).glass()
        }
    }
}

/// Opens what a link points to, if it is a web page. Anything else a file says is a link is left alone.
enum WebLink {
    static func url(_ text: String) -> URL? {
        guard let url = URL(string: text), ["http", "https"].contains(url.scheme?.lowercased()), url.host != nil else { return nil }
        return url
    }

    /// Short enough for a button.
    static func label(_ url: URL) -> String { (url.host ?? url.absoluteString).replacingOccurrences(of: #"^www\."#, with: "", options: .regularExpression) }
}
