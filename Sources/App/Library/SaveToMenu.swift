import Document
import SwiftUI

/// Save To: the finished videos into a go-to folder, or another one, which then joins the list.
struct SaveToMenu: View {
    @ObservedObject var model: AppModel
    let takes: [TakeItem]
    let title: String

    var body: some View {
        let folders = AppModel.saveLocations, names = SaveLocations.names(folders)
        Menu(title) {
            ForEach(Array(zip(folders, names)), id: \.0) { folder, name in
                Button(name) { model.saveTo(takes, folder: folder) }.help(folder.path)
            }
            Divider()
            Button("Other Folder...") { model.saveTo(takes) }
            Button("Clear List") { SaveLocations.clear(.standard); model.objectWillChange.send() }
        }
        .help(HelpCatalog.tip("Save To"))
    }
}
