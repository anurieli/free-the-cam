import AVFoundation

/// What macOS lets us change about a camera's look. It gives apps no zoom, focus, exposure or white balance for cameras,
/// so this is only what it does allow: Center Stage, a phone's Desk View, and the system's Video Effects panel.
package struct CameraTraits: Equatable {
    package var id: String
    package var name: String
    /// Both a phone's camera and its Desk View have the phone's model.
    package var model: String
    package var isDeskView = false
    /// Its picture can use Center Stage (the wide lens, following you).
    package var centerStage = false
    /// Its picture can use Studio Light, the portrait effect or reactions.
    package var effects = false

    package init(id: String, name: String, model: String, isDeskView: Bool = false, centerStage: Bool = false, effects: Bool = false) {
        self.id = id; self.name = name; self.model = model
        self.isDeskView = isDeskView; self.centerStage = centerStage; self.effects = effects
    }

    package init(device d: AVCaptureDevice) {
        self.init(
            id: d.uniqueID, name: d.localizedName, model: d.modelID, isDeskView: d.deviceType == .deskViewCamera,
            centerStage: d.formats.contains { $0.isCenterStageSupported },
            effects: d.formats.contains { $0.isStudioLightSupported || $0.isPortraitEffectSupported || $0.reactionEffectsSupported })
    }
}

/// What to show under Camera settings for the camera in use. Empty for a camera that offers none of it.
package struct CameraLook: Equatable {
    package var centerStage = false
    package var centerStageOn = false
    /// The Desk View of the same phone, to switch to.
    package var deskView: DeviceInfo?
    /// When Desk View is in use: the phone's own camera, to go back to.
    package var phone: DeviceInfo?
    package var effects = false

    package init() {}

    package var isEmpty: Bool { !centerStage && deskView == nil && phone == nil && !effects }

    package static func make(selected: CameraTraits?, all: [CameraTraits], centerStageOn: Bool) -> CameraLook {
        guard let c = selected else { return CameraLook() }
        func info(_ t: CameraTraits?) -> DeviceInfo? { t.map { DeviceInfo(id: $0.id, name: $0.name) } }
        let same = all.filter { $0.id != c.id && !$0.model.isEmpty && $0.model == c.model }
        var look = CameraLook()
        look.centerStage = c.centerStage
        look.centerStageOn = c.centerStage && centerStageOn
        look.deskView = c.isDeskView ? nil : info(same.first { $0.isDeskView })
        look.phone = c.isDeskView ? info(same.first { !$0.isDeskView }) : nil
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
