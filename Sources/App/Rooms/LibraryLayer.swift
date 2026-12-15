import AppKit
import Interop
import SwiftUI

/// One room of the Library, on its own. A sidebar only has to show this for a `LibraryPlace`, and
/// `LibraryPlace.allCases` with `library.count(place)` for its rows.
struct LibraryRoom: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: LibraryModel
    let place: LibraryPlace

    var body: some View {
        Group {
            if let clip = library.clip(library.open) {
                ClipPage(model: model, library: library, player: library.player, clip: clip)
            } else {
                switch place {
                case .all, .broll: ClipsRoom(model: model, library: library, place: place)
                case .finished: FinishedRoom(model: model, library: library)
                case .photos: PhotosRoom(library: library)
                }
            }
        }
        .padding(22).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .glass()
        .overlay { if let video = library.watching { over { WatchCard(library: library, video: video) } } }
        .overlay { if let photo = library.photos.first(where: { $0.id == library.photo }) { over { PhotoCard(library: library, photo: photo) } } }
        .overlay { if let card = library.card { over { CardTakes(library: library, name: card) } } }
        .overlay { if library.showsDrives { over { DrivesCard(library: library) } } }
        .overlay { if let asked = library.question { over { LibraryConfirm(library: library, asked: asked) } } }
        .foregroundStyle(.white)
        .task(id: model.library.takes) { if library === model.footageRoom { library.use(model.library.takes) } }
        .task {
            // Often while something is being copied, and seldom when nothing is.
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(library.now.importing ? 2 : 10))
                if !Task.isCancelled, NSApp.isActive || library.now.importing { await library.checkNow() }
            }
        }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didMountNotification)) { _ in Task { await library.checkNow() } }
        .onReceive(NSWorkspace.shared.notificationCenter.publisher(for: NSWorkspace.didUnmountNotification)) { _ in Task { await library.checkNow() } }
    }

    private func over(@ViewBuilder _ card: () -> some View) -> some View {
        ZStack {
            Color.black.opacity(0.45).contentShape(Rectangle()).onTapGesture {}
            card()
        }
        .clipShape(RoundedRectangle(cornerRadius: Kit.Corner.panel, style: .continuous))
    }
}

/// Says which card was plugged in and what is happening to it.
struct ArrivalLine: View {
    @ObservedObject var library: LibraryModel
    /// Outside the Library, with a way to it.
    var go: (() -> Void)?

    var body: some View {
        if let line = library.arrivalLine {
            HStack(spacing: 10) {
                if library.now.importing { ProgressView().controlSize(.small) } else { Image(systemName: "sdcard") }
                Text(line).font(.kit(.body)).lineLimit(2).howTo("Plug in a camera's card", "What was plugged in, and what is happening to it.")
                Spacer(minLength: 8)
                if let go { Button("Show Library", action: go).buttonStyle(.pill) }
                Button { library.forgetArrival() } label: { Image(systemName: "xmark") }.buttonStyle(.round(24)).help("Close this line. The import goes on.").accessibilityLabel("Close")
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 14).padding(.vertical, 8)
            .accessibilityElement(children: .contain)
        }
    }
}

extension AppModel {
    /// Nothing on screen may change now.
    var isRecordingNow: Bool { isTaking || warming || over != nil || mustFinish }

    /// Opens a room of the Library, in place of what is on screen.
    func showLibrary(_ place: LibraryPlace = .all) {
        guard !isRecordingNow else { return say("Stop the take first") }
        guard prompter.draft == nil || endScriptEdit(keep: true) else { return }
        closeEditor()
        if voice.isOn { voice.toggle() }
        footageRoom.use(library.takes)
        footageRoom.show(place)
        restCamera()
    }

    /// Footage says a card was plugged in, or opened the Library itself.
    func openLink(_ url: URL) {
        guard let names = LibraryModel.plugged(url) else { return }
        guard footageRoom.arrive(names, recording: isRecordingNow) else { return }
        showArrival()
    }

    /// After a take, what was plugged in during it.
    func showWaitingArrivals() {
        guard !isRecordingNow, !footageRoom.waiting.isEmpty, footageRoom.arrive(footageRoom.waiting, recording: false) else { return }
        showArrival()
    }

    private func showArrival() {
        // A take that is open, or a script being written, stays. The line has a button.
        if edit == nil, prompter.draft == nil, !exporting { showLibrary(footageRoom.shown ?? .all) }
        if window?.isMiniaturized == true { window?.deminiaturize(nil) }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

// MARK: The way in until the sidebar has these rooms. Everything below goes then.

/// Over the window: the Library with its own list of rooms, or only the line about a card.
struct LibraryLayer: View {
    @ObservedObject var model: AppModel
    @ObservedObject var library: LibraryModel

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottom) {
                if let place = library.shown {
                    ZStack {
                        WallpaperView()
                        HStack(spacing: Kit.gap) {
                            rooms(place)
                            VStack(spacing: Kit.gap) {
                                if library.arrivalLine != nil { ArrivalLine(library: library).glass(Kit.Corner.card) }
                                LibraryRoom(model: model, library: library, place: place)
                            }
                        }
                        .padding(Kit.edge)
                    }
                } else if !model.isRecordingNow, library.arrivalLine != nil {
                    ArrivalLine(library: library) { model.showLibrary() }.frame(maxWidth: 560).floatingGlass(Kit.Corner.card).padding(.bottom, 110)
                }
            }
            .frame(width: geo.size.width, height: geo.size.height, alignment: .bottom)
            .environment(\.windowSize, geo.size).coordinateSpace(name: WindowSpace.name)
        }
        .onChange(of: model.isRecordingNow) { _, now in if now { library.leave() } else { model.showWaitingArrivals() } }
        .onChange(of: model.edit?.take.id) { _, now in if now != nil { library.leave() } }
        .onChange(of: model.importing != nil) { _, now in if now { library.leave() } }
    }

    private func rooms(_ place: LibraryPlace) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Button { library.leave() } label: { Label("Back", systemImage: "chevron.left") }.buttonStyle(.pill).padding(.bottom, 10)
            KitLabel("Library").padding(.leading, 10).padding(.bottom, 4)
            ForEach(LibraryPlace.allCases) { p in
                Button { if library.shown == p { library.closeClip() } else { model.showLibrary(p) } } label: {
                    HStack(spacing: 11) {
                        Image(systemName: p.icon).font(.system(size: 14)).frame(width: 20)
                        Text(p.label).font(.kit(.row)).lineLimit(1)
                        Spacer(minLength: 0)
                        if library.count(p) > 0 { CountPill(library.count(p)) }
                    }
                    .padding(.horizontal, 10).frame(height: 36).background(p == place ? Kit.on : .clear, in: RoundedRectangle(cornerRadius: 13, style: .continuous)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).focusable(false).howTo(p.help).accessibilityAddTraits(p == place ? .isSelected : [])
            }
            Spacer()
            DriveBox(library: library)
        }
        .foregroundStyle(.white)
        .padding(12).frame(width: 226).frame(maxHeight: .infinity, alignment: .top).glass(Kit.Corner.sidebar)
    }
}
