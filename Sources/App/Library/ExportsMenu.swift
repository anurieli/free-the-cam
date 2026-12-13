import Document
import SwiftUI

/// What was exported from a take, newest first, including finished edits Claude left in the project. Shown only when there is something.
struct ExportsMenu: View {
    @ObservedObject var model: AppModel
    let take: TakeItem

    var body: some View {
        let all = Exports.of(take.movie)
        if !all.isEmpty {
            Menu("Exports") {
                ForEach(all, id: \.url) { export in
                    Menu("\(export.label), \(Self.when(export.date))") {
                        ForEach(export.videos, id: \.self) { video in
                            Button(export.videos.count == 1 ? "Play" : "Play \(video.deletingPathExtension().lastPathComponent)") { NSWorkspace.shared.open(video) }
                        }
                        if let caption = export.caption {
                            Button("Copy Caption") {
                                guard let text = Exports.captionText(caption) else { return model.say("The caption is empty") }
                                AppModel.copy(text)
                                model.say("Copied")
                            }
                        }
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([export.url]) }
                    }
                }
                Divider()
                Button("Show Exports Folder") { NSWorkspace.shared.activateFileViewerSelecting(all.map(\.url)) }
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
