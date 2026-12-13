import Document
import SwiftUI

/// What was exported from a take, newest first, including finished edits Claude left in the project. One level: click to play, Copy Caption right under its export. Shown only when there is something.
struct ExportsMenu: View {
    @ObservedObject var model: AppModel
    let take: TakeItem

    var body: some View {
        let all = Exports.of(take.movie)
        if !all.isEmpty {
            Menu("Exports") {
                ForEach(Array(all.enumerated()), id: \.element.url) { i, export in
                    if i > 0 { Divider() }
                    let title = "\(export.label), \(Self.when(export.date))"
                    if export.videos.count > 1 {
                        // Several videos, as in a test with versions: its name, then each video.
                        Button(title) {}.disabled(true)
                        ForEach(export.videos, id: \.self) { video in
                            Button("    " + video.deletingPathExtension().lastPathComponent) { NSWorkspace.shared.open(video) }
                        }
                    } else if let video = export.videos.first {
                        Button(title) { NSWorkspace.shared.open(video) }.help("Plays it.")
                    } else {
                        Button(title) { NSWorkspace.shared.activateFileViewerSelecting([export.url]) }.help("Shows it in Finder.")
                    }
                    if let caption = export.caption {
                        Button("    Copy Caption") {
                            guard let text = Exports.captionText(caption) else { return model.say("The caption is empty") }
                            AppModel.copy(text)
                            model.say("Copied")
                        }
                    }
                }
                Divider()
                Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting(all.map(\.url)) }
            }
            .help(HelpCatalog.tip("Exports"))
        }
    }

    static func when(_ date: Date) -> String {
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDate(date, equalTo: Date(), toGranularity: .year) ? "d MMM" : "d MMM yyyy"
        return f.string(from: date)
    }
}
