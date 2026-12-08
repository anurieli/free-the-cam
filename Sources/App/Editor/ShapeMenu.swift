import SwiftUI

/// Fix Stretched Picture. `at` is the moment of the take that was clicked; without it, the playhead.
struct ShapeMenu: View {
    @ObservedObject var edit: EditorModel
    var at: (() -> Double?)?

    var body: some View {
        if edit.canFixShape {
            Menu("Fix Stretched Picture") {
                Button("From Here On: Wide (16:9)") { edit.fixShape(width: 16, height: 9, atRecorded: at?()) }
                Button("From Here On: 4:3") { edit.fixShape(width: 4, height: 3, atRecorded: at?()) }
                Divider()
                Button("Remove the Fix") { edit.removeShapeFix(atRecorded: at?()) }.disabled(!edit.hasShapeFix(atRecorded: at?()))
            }
            .help(HelpCatalog.tip("Fix a stretched picture"))
        }
    }
}
