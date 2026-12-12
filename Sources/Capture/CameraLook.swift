import AVFoundation

/// What macOS lets us change about a camera's look. It gives apps no lens zoom, focus, exposure or white balance for cameras
/// (zoom is done on the picture instead, see `SceneLayout.zoom`), so this is only what it does allow: Center Stage and the system's Video Effects panel.
package struct CameraTraits: Equatable {
    package var id: String
    package var name: String
    package var model: String
    /// Its picture can use Center Stage (the wide lens, following you).
    package var centerStage = false
    /// Its picture can use Studio Light, the portrait effect or reactions.
    package var effects = false

    package init(id: String, name: String, model: String, centerStage: Bool = false, effects: Bool = false) {
        self.id = id; self.name = name; self.model = model
        self.centerStage = centerStage; self.effects = effects
    }

    package init(device d: AVCaptureDevice) {
        self.init(
            id: d.uniqueID, name: d.localizedName, model: d.modelID,
            centerStage: d.formats.contains { $0.isCenterStageSupported },
            effects: d.formats.contains { $0.isStudioLightSupported || $0.isPortraitEffectSupported || $0.reactionEffectsSupported })
    }
}

/// What to show under Camera settings for the camera in use. Empty for a camera that offers none of it.
package struct CameraLook: Equatable {
    package var centerStage = false
    package var centerStageOn = false
    package var effects = false

    package init() {}

    package var isEmpty: Bool { !centerStage && !effects }

    package static func make(selected: CameraTraits?, centerStageOn: Bool) -> CameraLook {
        guard let c = selected else { return CameraLook() }
        var look = CameraLook()
        look.centerStage = c.centerStage
        look.centerStageOn = c.centerStage && centerStageOn
        look.effects = c.effects
        return look
    }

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
