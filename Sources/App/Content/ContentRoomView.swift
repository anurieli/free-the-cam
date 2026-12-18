import Ideas
import SwiftUI

/// One of the rooms in here, for whatever shows the app's rooms. `go` opens another one, `toRecord` the room with the camera, `toTake` a take.
struct ContentRoomView: View {
    let model: AppModel, room: ContentRoom
    let go: (ContentRoom) -> Void
    let toRecord: () -> Void, toTake: (TakeItem) -> Void

    var body: some View {
        let actions = ContentActions(go: go, say: { model.show($0) }, openTake: toTake, record: { if model.read($0) { toRecord() } }, write: { model.writeScript(for: $0) })
        switch room {
        case .home: HomeView(content: model.content, library: model.library, actions: actions, model: model)
        case .ideas: IdeasView(content: model.content, library: model.library, actions: actions)
        case .skills: SkillsView(content: model.content, actions: actions)
        case .styles: StylesView(content: model.content, actions: actions)
        }
    }
}

extension AppModel {
    /// Puts an idea's script in the script panel. false: a take is running, or the open edit can't be saved.
    func read(_ idea: Idea) -> Bool {
        guard state == .idle else { show("Stop the take first"); return false }
        guard endScriptEdit(keep: true) else { return false }
        prompter.load(content.script(for: idea))
        if prompter.layout == .hidden { prompter.layout = .side }
        return true
    }

    /// Generate Script, with the idea already in it.
    func writeScript(for idea: Idea) {
        guard state == .idle, scriptMaker.working == nil else { return generateScript() }
        scriptMaker.about = content.about(idea)
        generateScript()
    }
}
