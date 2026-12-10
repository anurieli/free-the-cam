import Foundation

/// How the voice sounds: a tone to move toward, how much to even out the loudness, and a few simple nudges. Kept in the take's timeline. New in 1.37.
package struct Sound: Codable, Equatable {
    /// The third-octave bands the tone is described in, in hertz.
    package static let bands: [Double] = [50, 63, 80, 100, 125, 160, 200, 250, 315, 400, 500, 630, 800, 1000, 1250, 1600, 2000, 2500, 3150, 4000, 5000, 6300, 8000, 10000, 12500, 16000]

    /// Small changes on top of the tone, in dB. 0 changes nothing.
    package struct Adjust: Codable, Equatable {
        package var rumble = 0.0
        package var body = 0.0
        package var box = 0.0
        package var clarity = 0.0
        package var presence = 0.0
        package var air = 0.0

        package init() {}

        package init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            func nudge(_ key: CodingKeys) throws -> Double { Sound.limited(try c.decodeIfPresent(Double.self, forKey: key), 0, -12...12) }
            rumble = try nudge(.rumble)
            body = try nudge(.body)
            box = try nudge(.box)
            clarity = try nudge(.clarity)
            presence = try nudge(.presence)
            air = try nudge(.air)
        }
    }

    package var name: String?
    /// The level of each band in `bands`, in dB. Anything else than one value for each band means no tone.
    package var target: [Double] = []
    /// How much to even out the loudness, 0 to 1.
    package var evenness = 0.0
    /// How loud the voice ends up, in LUFS.
    package var loudness = -14.0
    /// How far to move toward the tone, 0 to 1.
    package var strength = 1.0
    package var adjust = Adjust()

    package init(name: String? = nil, target: [Double] = [], evenness: Double = 0, loudness: Double = -14, strength: Double = 1, adjust: Adjust = Adjust()) {
        self.name = name
        self.target = target
        self.evenness = evenness
        self.loudness = loudness
        self.strength = strength
        self.adjust = adjust
    }

    package init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        target = (try c.decodeIfPresent([Double].self, forKey: .target) ?? []).map { $0.isFinite ? min(max($0, -200), 200) : $0 }
        evenness = Sound.limited(try c.decodeIfPresent(Double.self, forKey: .evenness), 0, 0...1)
        loudness = Sound.limited(try c.decodeIfPresent(Double.self, forKey: .loudness), -14, -30 ... -6)
        strength = Sound.limited(try c.decodeIfPresent(Double.self, forKey: .strength), 1, 0...1)
        adjust = try c.decodeIfPresent(Adjust.self, forKey: .adjust) ?? Adjust()
    }

    /// A hand-edited file never gives a wild value: not a finite number is the default, anything else is held in range.
    private static func limited(_ v: Double?, _ fallback: Double, _ range: ClosedRange<Double>) -> Double {
        guard let v, v.isFinite else { return fallback }
        return min(max(v, range.lowerBound), range.upperBound)
    }

    /// True when there is one finite value for each band.
    package var hasTone: Bool { target.count == Sound.bands.count && target.allSatisfy { $0.isFinite } }

    /// The same for the same sound, whatever it is called. Values are rounded to 0.01.
    package var fingerprint: String {
        func r(_ v: Double) -> String { v.isFinite ? String(Int(min(max((v * 100).rounded(), -1e15), 1e15))) : "x" }
        let parts = target.map(r) + [r(evenness), r(loudness), r(strength), r(adjust.rumble), r(adjust.body), r(adjust.box), r(adjust.clarity), r(adjust.presence), r(adjust.air)]
        var h: UInt64 = 0xcbf29ce484222325
        for byte in parts.joined(separator: ",").utf8 { h = (h ^ UInt64(byte)) &* 0x100000001b3 }
        return String(h, radix: 16)
    }

    /// Measured from three voices people know. Bright and even, Lean, Warm.
    package static let builtIn: [Sound] = [
        Sound(name: "Bright and even", target: [-18.5, -17.2, -18.4, -5.4, 0.2, 2.3, 1.8, 2.8, 4.2, 3.7, 4.4, 3.1, -0.4, -3.2, -2.9, -2.0, -4.3, -2.8, -1.8, -4.2, -3.2, -4.1, -5.9, -9.4, -18.2, -31.2], evenness: 1),
        Sound(name: "Lean", target: [-37.6, -33.5, -32.2, -16.9, -8.8, -2.1, -2.6, -3.8, 1.5, 4.1, 3.9, 2.7, 1.1, -1.3, -1.5, -2.0, -4.1, -4.5, -6.3, -10.8, -9.7, -6.5, -7.5, -15.1, -22.9, -37.9], evenness: 0.33),
        Sound(name: "Warm", target: [-22.1, -17.0, -9.5, 1.8, 4.9, 2.8, 4.6, 4.7, 8.4, 8.7, 7.9, 5.4, -0.3, -5.4, -5.3, -5.1, -7.1, -7.3, -12.3, -12.1, -8.2, -9.5, -7.8, -11.6, -22.4, -35.4], evenness: 0),
    ]
}
