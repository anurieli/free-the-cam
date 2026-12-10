import AppKit
import Assist
import Document
import ImageIO
import Render
import SwiftUI

/// A room being made: what was asked, the two to pick from, the one picked and its name. Lives on the editor, so leaving the Room panel while KIE works loses nothing.
@MainActor
final class RoomJob: ObservableObject {
    let maker: RoomMaker
    /// His description of the room. Empty: the default one.
    @Published var words = ""
    /// The saved room this one is made again from, for a take framed differently. nil: a new room.
    @Published var again: Rooms.Saved?
    /// The choice picked with Use this one, and the name it is saved as.
    @Published var picked: UUID?
    @Published var name = ""
    @Published private(set) var saving = false
    @Published var problem: String?
    /// What the choices were made from, so the one picked is saved with the same frame, size and words, and lit by the moment it was made from (nil: the playhead).
    private var made: (frame: CGImage, size: RoomSize, words: String, again: Rooms.Saved?, at: Double?)?
    /// A make started with `start`: kept, so closing the take stops it.
    private var running: Task<Void, Never>?

    init(maker: RoomMaker? = nil) { self.maker = maker ?? RoomMaker() }

    /// What KIE is told the room is.
    var description: String {
        let clean = words.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? KIE.defaultRoom : clean
    }

    /// A make is running: nothing about it may change until it ends.
    var busy: Bool { if case .working = maker.state { return true } else { return false } }

    /// Two rooms around `frame`, to pick from. `sent` is the copy that goes to KIE, with the take's blurs on it; `at` is the recording time `frame` is from.
    /// While one is being made, this does nothing, so what the choices were made from never changes under them.
    func make(_ frame: CGImage, sent: CGImage? = nil, size: RoomSize, at: Double? = nil) async {
        guard !busy else { return }
        problem = nil
        picked = nil
        let words = description
        made = (frame, size, words, again, at)
        await maker.make(frame: frame, sent: sent, size: size, words: words, again: again)
    }

    /// Make, from the take's frame at the playhead. Nothing is sent before this. The work is kept here, so `cancel` stops it.
    func start(_ edit: EditorModel, size: RoomSize) {
        guard !busy, running == nil else { return }
        running = Task { [weak self, weak edit] in
            if let still = await edit?.roomFrame() {
                // The take may have closed while the frame was read: nothing goes.
                guard !Task.isCancelled else { return }
                await self?.make(still.real, sent: still.sent, size: size, at: still.at)
            } else if !Task.isCancelled {
                self?.problem = "There is no camera picture here."
            }
            // A make stopped by `cancel` leaves the handle to whatever started after it.
            if !Task.isCancelled { self?.running = nil }
        }
    }

    /// Stops a make started with `start`, as when the take closes. Nothing more is asked of KIE.
    func cancel() {
        running?.cancel()
        running = nil
    }

    /// Use this one: it is picked, and its name is "Room", or for a room made again its old name with a number, made unique among the saved rooms.
    func use(_ choice: RoomMaker.Choice) {
        picked = choice.id
        name = Rooms.uniqueName(made?.again?.room.name ?? "Room", among: Rooms.all().map(\.room.name))
    }

    /// Saves the picked one and puts this take in it. Saving takes a moment: a second click meanwhile does nothing.
    func save(to edit: EditorModel) async {
        guard !saving, let made, let id = picked, let choice = maker.choices.first(where: { $0.id == id }) else { return }
        saving = true
        defer { saving = false }
        let wish = name.trimmingCharacters(in: .whitespacesAndNewlines)
        do {
            let saved = try await maker.keep(choice, frame: made.frame, size: made.size, words: made.words, name: wish.isEmpty ? "Room" : wish)
            self.made = nil
            picked = nil
            again = nil
            edit.setRoom(saved, at: made.at)
        } catch {
            problem = RoomMaker.words(error)
        }
    }

    /// Where the take's camera goes on a tile of `size`, from the top left: where the picture puts it (`SceneCompositor.roomArea`), scaled to the tile.
    nonisolated static func cameraRect(_ box: Room.Box, camera: CGSize, in size: CGSize) -> CGRect {
        let a = SceneCompositor.roomArea(camera: camera, place: CGRect(x: box.x, y: box.y, width: box.width, height: box.height), size: RoomCanvas.size)
        return CGRect(x: a.minX * size.width, y: a.minY * size.height, width: a.width * size.width, height: a.height * size.height)
    }
}

/// Room, in the right panel: the saved rooms, each with this take in it, and Make a room.
struct RoomPanel: View {
    @ObservedObject var edit: EditorModel
    @ObservedObject var job: RoomJob
    @ObservedObject var maker: RoomMaker
    @AppStorage("roomSize") private var size = RoomSize.medium
    @State private var rooms: [Rooms.Saved] = []
    @State private var thumbs: [UUID: (room: CGImage, desk: CGImage?)] = [:]
    /// This take's camera at the playhead, small, for the tiles.
    @State private var take: CGImage?
    @State private var keyThere = false
    /// The room being checked for fit after a click.
    @State private var checking: UUID?
    @State private var misfit: Rooms.Saved?
    @State private var renaming: Rooms.Saved?
    @State private var newName = ""
    @State private var deleting: Rooms.Saved?

    init(edit: EditorModel) {
        _edit = ObservedObject(wrappedValue: edit)
        _job = ObservedObject(wrappedValue: edit.rooming)
        _maker = ObservedObject(wrappedValue: edit.rooming.maker)
    }

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    Text("Puts your take in a bigger room. Only the area around your frame is made new.")
                        .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        .howTo("Rooms")
                    if edit.roomMissing {
                        Text("The room this take used is gone. It plays without it.").font(.system(size: 12)).foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true)
                    }
                    if !rooms.isEmpty { tiles }
                    if edit.timeline.room != nil {
                        Button("Remove room") { edit.setRoom(nil) }
                            .howTo("Rooms", "Takes the room off. Your take shows as it did before.")
                    }
                    Divider()
                    makeSection
                    if let problem = job.problem { Text(problem).font(.system(size: 12)).foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true) }
                }
                .font(.system(size: 13))
                .focusable(false)
                .padding(.trailing, 4)
            }
            // Make it again shows the Make section, with its note on what is sent.
            .onChange(of: job.again?.id) { if job.again != nil { withAnimation { scroll.scrollTo(Self.makeID, anchor: .top) } } }
        }
        .onAppear(perform: refresh)
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in keyThere = KIEKey.there }
        .onChange(of: edit.timeline.room) { reload() }
        .task(id: rooms.map(\.id)) { await loadThumbs() }
        .task(id: edit.media == nil) { take = await edit.media?.cameraFrame(edit.timeline, at: edit.head.recorded, camera: 1, maxWidth: 480) }
        .alert("This room was made with the camera framed differently.", isPresented: Binding(get: { misfit != nil }, set: { if !$0 { misfit = nil } }), presenting: misfit) { saved in
            Button("Make it again for this take") { makeAgain(saved) }.disabled(job.busy)
            Button("Use it anyway") { edit.setRoom(saved) }
            Button("Cancel", role: .cancel) {}
        }
        .alert("Rename the room", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { saved in
            TextField("Name", text: $newName)
            Button("Save") { rename(saved) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(deleting?.room.name ?? "the room")?", isPresented: Binding(get: { deleting != nil }, set: { if !$0 { deleting = nil } }), presenting: deleting) { saved in
            Button("Move to Trash", role: .destructive) { delete(saved) }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Moves this room to the Trash. Takes that use it show without it.")
        }
    }

    // MARK: The saved rooms

    private var tiles: some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 8, alignment: .top), GridItem(.flexible(), spacing: 8, alignment: .top)], spacing: 10) {
            ForEach(rooms) { saved in
                RoomTile(saved: saved, thumb: thumbs[saved.id], take: take, selected: edit.room?.id == saved.id, checking: checking == saved.id) { apply(saved) }
                    .disabled(job.busy)
                    .howTo("Rooms", "Click to put your take in this room. Right-click to rename or delete it.")
                    .contextMenu {
                        Button("Rename...") { newName = saved.room.name; renaming = saved }
                        Button("Delete...") { deleting = saved }
                    }
            }
        }
    }

    /// The fit check first: a room made with the camera framed differently asks what to do.
    private func apply(_ saved: Rooms.Saved) {
        guard edit.room?.id != saved.id, checking == nil, !job.busy else { return }
        checking = saved.id
        Task {
            let fits = await edit.roomFits(saved)
            checking = nil
            if fits { edit.setRoom(saved) } else { misfit = saved }
        }
    }

    private func rename(_ saved: Rooms.Saved) {
        do {
            edit.roomRenamed(try Rooms.rename(saved.id, to: newName))
            reload()
        } catch {
            job.problem = RoomMaker.words(error)
        }
    }

    private func delete(_ saved: Rooms.Saved) {
        do {
            try Rooms.trash(saved.id)
            edit.roomGone(saved.id)
            reload()
        } catch {
            job.problem = RoomMaker.words(error)
        }
    }

    // MARK: Make a room

    private static let makeID = "make"

    @ViewBuilder private var makeSection: some View {
        let working = job.busy
        Text("Make a room").font(.system(size: 13, weight: .semibold)).id(Self.makeID)
        if let again = job.again {
            HStack {
                Text("Again from \(again.room.name), for this take.").font(.system(size: 12)).foregroundStyle(.secondary)
                Button("New room instead") { job.again = nil }.controlSize(.small).disabled(working)
                    .howTo("Rooms", "Makes a new room instead of making that one again.")
            }
        }
        TextField(KIE.defaultRoom, text: $job.words, axis: .vertical).lineLimit(2...4).textFieldStyle(.roundedBorder).disabled(working)
            .accessibilityLabel("What the room looks like")
            .howTo("Rooms", "Say what the room looks like. Empty, it's a home office with a walnut desk.")
        Picker("", selection: $size) { ForEach(RoomSize.allCases) { Text($0.label).tag($0) } }
            .pickerStyle(.segmented).labelsHidden().disabled(working).accessibilityLabel("Size")
            .howTo("Rooms", "How big you are in the room. Small leaves the most room around you.")
        Text(job.again == nil ? "One still frame of your camera, with your blurs on it, and your description go to KIE. About 9 cents (up to 18)."
            : "Two pictures and your description go to KIE: this frame, with your blurs on it, and the saved room without you. About 9 cents (up to 18).")
            .font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        Text("Pick a moment where you sit still with your arms in.").font(.system(size: 12)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        if !keyThere {
            AISettingsButton { Text("Add your KIE key in Settings, AI") }
                .howTo("Rooms", "Opens the AI settings, where the KIE key goes.")
        } else {
            switch maker.state {
            case .idle, .failed:
                if case let .failed(text) = maker.state { Text(text).font(.system(size: 12)).foregroundStyle(.yellow).fixedSize(horizontal: false, vertical: true) }
                Button("Make", action: make).disabled(edit.frameSize == .zero)
                    .howTo("Rooms", "Sends one still frame of your camera and your description to KIE, which makes two rooms to pick from. About 9 cents (up to 18).")
            case let .working(text):
                HStack(spacing: 8) { ProgressView().controlSize(.small); Text(text).font(.system(size: 12)) }
            case .picking:
                picking
            }
        }
    }

    @ViewBuilder private var picking: some View {
        HStack(alignment: .top, spacing: 8) {
            ForEach(maker.choices) { choice in
                let on = job.picked == choice.id
                VStack(spacing: 4) {
                    Image(decorative: choice.room, scale: 1).resizable().aspectRatio(16 / 9, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 6))
                        .overlay(RoundedRectangle(cornerRadius: 6).stroke(on ? Color.accentColor : .white.opacity(0.1), lineWidth: on ? 2 : 1))
                    Button("Use this one") { job.use(choice) }.controlSize(.small).disabled(job.saving)
                        .howTo("Rooms", "Keeps this room. Name it, then click Save.")
                }
                .frame(maxWidth: .infinity)
            }
        }
        if job.picked != nil {
            HStack {
                TextField("Name", text: $job.name).textFieldStyle(.roundedBorder).onSubmit(save).accessibilityLabel("Room name")
                    .howTo("Rooms", "The room's name, shown under its tile.")
                Button("Save", action: save).disabled(job.saving)
                    .howTo("Rooms", "Saves the room for every take and puts this take in it.")
                if job.saving { ProgressView().controlSize(.small) }
            }
        }
        Button("Try again", action: make).disabled(job.saving)
            .howTo("Rooms", "Makes two new rooms from the frame at the playhead. About 9 cents (up to 18).")
    }

    private func make() { job.start(edit, size: size) }

    /// Doesn't fit: the Make section, set to make the same room again around this take's frame, at the size it was made at.
    /// Nothing is sent until Make, under the note that says what goes.
    private func makeAgain(_ saved: Rooms.Saved) {
        guard !job.busy else { return }
        job.again = saved
        job.words = saved.room.words == KIE.defaultRoom ? "" : saved.room.words
        size = saved.room.size
    }

    private func save() { Task { await job.save(to: edit) } }

    // MARK: Loading

    private func refresh() {
        keyThere = KIEKey.there
        reload()
    }

    private func reload() { rooms = Rooms.all() }

    /// Small pictures of the rooms, read off the main thread. The camera box is filled from the room around it, as the picture does, so a frame from another session never shows.
    private func loadThumbs() async {
        for saved in rooms where thumbs[saved.id] == nil {
            let image = saved.image, desk = saved.desk, f = saved.room.frame
            let made = await Task.detached {
                let room = Self.small(image).map { r in
                    RoomCanvas.emptied(room: r, place: CGRect(x: f.x * Double(r.width), y: f.y * Double(r.height), width: f.width * Double(r.width), height: f.height * Double(r.height)))
                }
                return (room, desk.flatMap(Self.small))
            }.value
            if let room = made.0 { thumbs[saved.id] = (room, made.1) }
        }
    }

    nonisolated private static func small(_ url: URL) -> CGImage? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
        let options: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: 480, kCGImageSourceCreateThumbnailWithTransform: true]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }
}

/// A saved room with this take's camera in its camera box, and the desk in front.
private struct RoomTile: View {
    let saved: Rooms.Saved
    let thumb: (room: CGImage, desk: CGImage?)?
    let take: CGImage?
    let selected: Bool
    let checking: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 3) {
                Color.black.opacity(0.35).aspectRatio(16 / 9, contentMode: .fit)
                    .overlay { GeometryReader { geo in picture(geo.size) } }
                    .overlay(alignment: .topTrailing) {
                        if selected { Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, Color.accentColor).padding(4) }
                    }
                    .overlay { if checking { ProgressView().controlSize(.small) } }
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                Text(saved.room.name).font(.system(size: 12, weight: selected ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(4)
            .background(selected ? Color.accentColor.opacity(0.25) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? Color.accentColor : .white.opacity(0.1), lineWidth: selected ? 2 : 1))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .accessibilityLabel("Room \(saved.room.name)").accessibilityAddTraits(selected ? [.isSelected] : [])
    }

    @ViewBuilder private func picture(_ size: CGSize) -> some View {
        if let thumb {
            ZStack(alignment: .topLeading) {
                Image(decorative: thumb.room, scale: 1).resizable().frame(width: size.width, height: size.height)
                if let take {
                    let r = RoomJob.cameraRect(saved.room.frame, camera: CGSize(width: take.width, height: take.height), in: size)
                    Image(decorative: take, scale: 1).resizable().frame(width: r.width, height: r.height).offset(x: r.minX, y: r.minY)
                }
                if let desk = thumb.desk { Image(decorative: desk, scale: 1).resizable().frame(width: size.width, height: size.height) }
            }
        }
    }
}
