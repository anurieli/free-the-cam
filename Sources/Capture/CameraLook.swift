import AVFoundation
import ObjectiveC

/// What we can change about a camera's look. macOS gives apps no zoom, focus, exposure or white balance for cameras
/// (zoom is done on the picture instead, see `SceneLayout.zoom`), so this is Center Stage, the system's Video Effects panel,
/// and on an iPhone which of its two lenses to use (see `Lens`).
package struct CameraTraits: Equatable {
    package var id: String
    package var name: String
    package var model: String
    /// Its picture can use Center Stage (the wide lens, following you).
    package var centerStage = false
    /// Its picture can use Studio Light, the portrait effect or reactions.
    package var effects = false
    /// It has the 0.5x lens too, and whether that one is in use.
    package var ultraWide = false
    package var ultraWideOn = false

    package init(id: String, name: String, model: String, centerStage: Bool = false, effects: Bool = false, ultraWide: Bool = false, ultraWideOn: Bool = false) {
        self.id = id; self.name = name; self.model = model
        self.centerStage = centerStage; self.effects = effects
        self.ultraWide = ultraWide; self.ultraWideOn = ultraWideOn
    }

    package init(device d: AVCaptureDevice) {
        self.init(
            id: d.uniqueID, name: d.localizedName, model: d.modelID,
            centerStage: d.formats.contains { $0.isCenterStageSupported },
            effects: d.formats.contains { $0.isStudioLightSupported || $0.isPortraitEffectSupported || $0.reactionEffectsSupported },
            ultraWide: Lens.hasUltraWide(d), ultraWideOn: Lens.isUltraWide(d))
    }
}

/// What to show under Camera settings for the camera in use. Empty for a camera that offers none of it.
package struct CameraLook: Equatable {
    package var centerStage = false
    package var centerStageOn = false
    package var effects = false
    package var ultraWide = false
    package var ultraWideOn = false

    package init() {}

    package var isEmpty: Bool { !centerStage && !effects }

    package static func make(selected: CameraTraits?, centerStageOn: Bool) -> CameraLook {
        guard let c = selected else { return CameraLook() }
        var look = CameraLook()
        look.centerStage = c.centerStage
        look.centerStageOn = c.centerStage && centerStageOn
        look.effects = c.effects
        look.ultraWide = c.ultraWide
        look.ultraWideOn = c.ultraWide && c.ultraWideOn
        return look
    }

    /// The zoom buttons, named as the iPhone's own camera names them.
    package var zoomButtons: [Double] { (ultraWide ? [0.5] : []) + [1, 1.5, 2, 3] }

    /// The zoom to say for a `crop` of the picture: on the 0.5x lens every number is half.
    package func shown(_ crop: Double) -> Double { ultraWideOn ? crop / 2 : crop }

    /// What a zoom button asks for: which lens, and how far to zoom into its picture.
    package static func pick(_ button: Double) -> (ultraWide: Bool, zoom: Double) { button < 1 ? (true, 1) : (false, button) }

    /// Center Stage is the Mac's own setting. Sharing control means a change in Control Center still works.
    package static func shareCenterStage() { AVCaptureDevice.centerStageControlMode = .cooperative }

    package static var centerStageIsOn: Bool { AVCaptureDevice.isCenterStageEnabled }

    package static func setCenterStage(_ on: Bool) {
        shareCenterStage()
        AVCaptureDevice.isCenterStageEnabled = on
    }

    /// The Mac's panel for Studio Light, portrait and reactions.
    package static func openVideoEffects() { AVCaptureDevice.showSystemUserInterface(.videoEffects) }
}

/// An iPhone's two lenses, 0.5x and 1x. macOS offers the choice only in its Video menu and has no public call for it,
/// so this asks for it the way that menu does. If a macOS update takes the call away, the 0.5x button goes away with it.
enum Lens {
    private static let wide = 1, ultraWide = 2
    private static let pick = NSSelectorFromString("setManualFramingDeviceType:deviceID:")

    private static func value(_ key: String, _ d: AVCaptureDevice) -> Any? {
        d.responds(to: NSSelectorFromString(key)) ? d.value(forKey: key) : nil
    }

    static func hasUltraWide(_ d: AVCaptureDevice) -> Bool {
        guard class_getClassMethod(AVCaptureDevice.self, pick) != nil,
              let lenses = value("zoomFactorConstantsByManualFramingDeviceType", d) as? NSDictionary else { return false }
        return lenses.allKeys.contains { "\($0)" == "\(ultraWide)" }
    }

    static func isUltraWide(_ d: AVCaptureDevice) -> Bool { value("manualFramingDeviceType", d) as? Int == ultraWide }

    /// The Mac remembers it for the camera. `d` reads the new lens a moment later, not at once.
    static func set(ultraWide on: Bool, _ d: AVCaptureDevice) {
        guard hasUltraWide(d), let method = class_getClassMethod(AVCaptureDevice.self, pick) else { return }
        typealias Set = @convention(c) (AnyClass, Selector, Int, NSString) -> Void
        unsafeBitCast(method_getImplementation(method), to: Set.self)(AVCaptureDevice.self, pick, on ? ultraWide : wide, d.uniqueID as NSString)
        CameraReport.note("Lens: \(on ? "0.5x" : "1x")")
    }
}
