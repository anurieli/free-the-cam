import Interop
import SwiftUI

/// Photos from the cameras, by day.
struct PhotosRoom: View {
    @ObservedObject var library: LibraryModel

    private struct Day: Identifiable { let id: String, photos: [LibraryPhoto] }

    private var days: [Day] {
        var out: [Day] = []
        for p in library.photos {
            let day = p.filmed.map { $0.formatted(date: .long, time: .omitted) } ?? "No date"
            if out.last?.id == day { out[out.count - 1] = Day(id: day, photos: out[out.count - 1].photos + [p]) } else { out.append(Day(id: day, photos: [p])) }
        }
        return out
    }

    private var picked: [LibraryPhoto] { library.photos.filter { library.picked.contains($0.id) } }

    var body: some View {
        let n = library.photos.count
        VStack(alignment: .leading, spacing: Kit.Space.m) {
            LibraryHeader(library: library, place: .photos, caption: "\(n) photo\(n == 1 ? "" : "s")") {
                if n > 0 { Button("Select All") { library.pickAll(library.photos.map(\.id)) }.buttonStyle(.pill) }
            }
            LibraryNotes(library: library)
            if !picked.isEmpty { bar }
            ArchiveBar(library: library)
            ApartDrives(library: library, place: .photos)
            if n == 0 { LibraryEmpty(library: library, place: .photos) } else { grid }
        }
    }

    private var bar: some View {
        HStack(spacing: 8) {
            Text("\(picked.count) selected").font(.kit(.row))
            Spacer(minLength: 8)
            Button("Save to Downloads") { Task { await library.savePhotos(picked) } }.buttonStyle(.pill(on: true))
            Button("Delete...") { library.askDelete(photos: picked) }.buttonStyle(.pill(tint: Kit.stop))
            Button("Done") { library.pickNone() }.buttonStyle(.pill)
        }
        .padding(.horizontal, 12).padding(.vertical, 7).plate().disabled(library.busy != nil)
    }

    private var grid: some View {
        ScrollView {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 130, maximum: 200), spacing: 8)], alignment: .leading, spacing: 8) {
                ForEach(days) { day in
                    Section {
                        ForEach(day.photos) { PhotoCell(library: library, photo: $0) }
                    } header: {
                        HStack(spacing: 10) {
                            Text(day.id).font(.kit(.title))
                            Button("Select This Day") { library.pickAll(day.photos.map(\.id)) }.buttonStyle(.pill)
                            Spacer()
                        }
                        .padding(.top, 8)
                    }
                }
            }
            .padding(.bottom, 20)
        }
        .scrollIndicators(.never)
    }
}

private struct PhotoCell: View {
    @ObservedObject var library: LibraryModel
    let photo: LibraryPhoto
    @State private var over = false

    var body: some View {
        let on = library.picked.contains(photo.id), shape = RoundedRectangle(cornerRadius: Kit.Corner.small, style: .continuous)
        Button {
            let keys = NSEvent.modifierFlags
            if keys.contains(.shift) || keys.contains(.command) || !library.picked.isEmpty { library.pick(photo.id, range: keys.contains(.shift)) } else { library.showPhoto(photo.id) }
        } label: {
            Color.clear.aspectRatio(1, contentMode: .fit).overlay { Thumb(url: photo.thumbnail ?? photo.view ?? photo.file, size: 400) }.clipShape(shape)
                .overlay(alignment: .bottomLeading) { if photo.waiting { CornerPill("On this Mac").padding(5).help("It waits for the library drive.") } }
                .overlay { shape.strokeBorder(.white.opacity(on ? 1 : over ? 0.55 : 0.2), lineWidth: on ? 2 : 1) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).focusable(false)
        .overlay(alignment: .topTrailing) { if over || !library.picked.isEmpty { PickMark(on: on) { library.pick(photo.id, range: false) }.padding(5) } }
        .onHover { over = $0 }
        .contextMenu { PhotoMenu(library: library, photos: on ? library.photos.filter { library.picked.contains($0.id) } : [photo]) }
        .accessibilityLabel(photo.name).accessibilityAddTraits(on ? .isSelected : [])
    }
}

private struct PhotoMenu: View {
    let library: LibraryModel, photos: [LibraryPhoto]

    var body: some View {
        Button("Save to Downloads") { Task { await library.savePhotos(photos) } }
        if photos.count == 1, let file = photos[0].file { Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([file]) } }
        Divider()
        Button("Delete...", role: .destructive) { library.askDelete(photos: photos) }
    }
}

/// One photo, large, over the room.
struct PhotoCard: View {
    @ObservedObject var library: LibraryModel
    let photo: LibraryPhoto

    var body: some View {
        VStack(spacing: 12) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(photo.name).font(.kit(.title)).lineLimit(1)
                    Text([photo.filmed.map { $0.formatted(date: .long, time: .shortened) } ?? "", photo.camera].filter { !$0.isEmpty }.joined(separator: ", ")).font(.kit(.small)).foregroundStyle(.quiet)
                }
                Spacer()
                Button { _ = library.key(123, "") } label: { Image(systemName: "arrow.left") }.buttonStyle(.round).accessibilityLabel("Photo before")
                Button { _ = library.key(124, "") } label: { Image(systemName: "arrow.right") }.buttonStyle(.round).accessibilityLabel("Next photo")
                Button("Save to Downloads") { Task { await library.savePhotos([photo]) } }.buttonStyle(.pill)
                Button("Delete...") { library.askDelete(photos: [photo]) }.buttonStyle(.pill(tint: Kit.stop))
                Button { library.showPhoto(nil) } label: { Image(systemName: "xmark") }.buttonStyle(.round).help("Close. Or press Esc.").accessibilityLabel("Close")
            }
            Thumb(url: photo.view ?? photo.file ?? photo.thumbnail, size: 2400, fill: false).clipShape(RoundedRectangle(cornerRadius: Kit.Corner.card, style: .continuous))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(16).floatingGlass().padding(24)
    }
}
