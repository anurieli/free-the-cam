import Combine
import Foundation

enum PrompterLayout: String, CaseIterable {
    case side, overlay, hidden

    /// Where Pick one shows: the side panel, never the box over the picture.
    var forPicking: PrompterLayout { self == .side ? self : .side }

    /// The layout after the three versions arrive. Pick one shows in the side panel, so a hidden panel or the box over the picture moves
    /// to it, but only when no take is running and the person has not changed the layout since Generate was clicked.
    static func whenPicking(now: PrompterLayout, atStart: PrompterLayout, idle: Bool) -> PrompterLayout {
        idle && now == atStart ? now.forPicking : now
    }

    var next: PrompterLayout {
        switch self {
        case .side: return .overlay
        case .overlay: return .hidden
        case .hidden: return .side
        }
    }
}

enum PrompterMove { case key, click, back, voice }

@MainActor
final class PrompterModel: ObservableObject {
    static let fontRange: ClosedRange<Double> = 12...96
    static let defaultFontSize: Double = 40
    private static let layoutKey = "prompter.layout"
    private static let fontKey = "prompter.fontSize"

    @Published private(set) var script: PrompterScript?
    @Published private(set) var currentLine = 0
    /// Goes up each time the script goes back to the top.
    @Published private(set) var rewinds = 0
    /// The script being edited, in place of the lines. The script stays put meanwhile.
    @Published var draft: ScriptDraft? {
        didSet { if draft == nil, oldValue != nil { changes.send(.key) } }  // what was heard meanwhile does not count
    }
    @Published var layout: PrompterLayout { didSet { defaults.set(layout.rawValue, forKey: Self.layoutKey) } }
    @Published var fontSize: Double {
        didSet {
            let clamped = Self.clamp(fontSize)
            if clamped != fontSize { fontSize = clamped }
            defaults.set(clamped, forKey: Self.fontKey)
        }
    }

    /// For the UI. Fires only when the line really changes, never on load.
    var onMove: ((_ from: Int, _ to: Int, _ how: PrompterMove) -> Void)?

    /// For the voice follower, sent after the change. nil means the script was replaced, or starts over.
    let changes = PassthroughSubject<PrompterMove?, Never>()

    /// Where it is over the picture.
    let place: PrompterPlace
    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        place = PrompterPlace(defaults: defaults)
        layout = defaults.string(forKey: Self.layoutKey).flatMap(PrompterLayout.init) ?? .side
        let saved = defaults.double(forKey: Self.fontKey)
        fontSize = saved > 0 ? Self.clamp(saved) : Self.defaultFontSize
    }

    func load(_ script: PrompterScript, line: Int = 0) {
        currentLine = min(max(line, 0), max(script.lines.count - 1, 0))
        self.script = script
        changes.send(nil)
    }

    func clear() {
        currentLine = 0
        script = nil
        changes.send(nil)
    }

    /// Back to the top, also when the script was only scrolled.
    func rewind() {
        currentLine = 0
        rewinds += 1
        changes.send(nil)  // what was heard so far no longer counts
    }

    func next() { jump(to: currentLine + 1, how: .key) }
    func previous() { jump(to: currentLine - 1, how: .key) }
    func back(_ lines: Int = 1) { jump(to: currentLine - lines, how: .back) }

    func jump(to line: Int, how: PrompterMove) {
        guard draft == nil || how != .voice, let count = script?.lines.count, count > 0 else { return }
        let target = min(max(line, 0), count - 1)
        guard target != currentLine else { return }
        let old = currentLine
        currentLine = target
        changes.send(how)
        onMove?(old, target, how)
    }

    func bigger() { fontSize = Self.clamp(fontSize + (fontSize < 28 ? 2 : 4)) }
    func smaller() { fontSize = Self.clamp(fontSize - (fontSize <= 28 ? 2 : 4)) }

    private static func clamp(_ size: Double) -> Double {
        min(max(size, fontRange.lowerBound), fontRange.upperBound)
    }
}
