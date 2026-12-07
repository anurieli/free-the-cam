import SwiftUI

extension Color {
    static let windowBack = Color(red: 0.055, green: 0.06, blue: 0.07)
    static let panel = Color(red: 0.10, green: 0.105, blue: 0.12)
    static let control = Color(red: 0.17, green: 0.18, blue: 0.20)
}

extension View {
    /// Takes the space it is given, and whatever changes inside never makes the window measure itself again.
    /// For anything that changes many times a second.
    func apart(_ alignment: Alignment = .topLeading) -> some View { Color.clear.overlay(alignment: alignment) { self } }
}

/// Text that changes all the time, in the space `widest` takes.
struct SteadyText: View {
    let text: String, widest: String

    var body: some View { Text(widest).hidden().overlay(alignment: .leading) { Text(text).fixedSize() } }
}

struct VideoPanel: View {
    @ObservedObject var clock: ClockModel
    let lowDisk: Bool
    @Environment(\.fit) private var fit

    var body: some View {
        VStack(alignment: .leading, spacing: fit < 0.8 ? 0 : 8) {
            Text("VIDEO").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
            HStack(spacing: 24 * fit * fit) {
                stat("Picture", clock.width > 0 ? "\(clock.width)x\(clock.height)" : "None")
                stat("FPS", String(format: "%.1f", clock.fps))
                stat("Drops", "\(clock.dropped)", clock.dropped > 0 ? .yellow : .white)
                stat("Time", clockText(clock.time))
                stat("Size", sizeText(clock.fileSize))
                stat("Free", clock.freeSpace.map(sizeText) ?? "?", lowDisk ? .yellow : .white)
            }
        }
        .padding(.horizontal, 14 * fit).padding(.vertical, fit < 0.8 ? 4 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.panel)
        .howTo("Levels", "The picture that's arriving, and how much space is left. Drops are frames the Mac couldn't keep up with: there should be none.")
    }

    private func stat(_ name: String, _ value: String, _ color: Color = .white) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(name).font(.system(size: 12)).foregroundStyle(.secondary)
            Text(value).font(.system(size: 18, weight: .semibold)).monospacedDigit().foregroundStyle(color)
        }
        .lineLimit(1)
        .minimumScaleFactor(0.6)
    }
}

struct AudioPanel: View {
    @ObservedObject var meter: MeterModel
    let mic: String?
    let muted: Bool
    @Environment(\.fit) private var fit

    var body: some View {
        VStack(alignment: .leading, spacing: fit < 0.8 ? 0 : 8) {
            HStack {
                Text("AUDIO").font(.system(size: 12, weight: .bold)).foregroundStyle(.secondary)
                Text(mic ?? "No mic connected")
                    .font(.system(size: 14))
                    .foregroundStyle(mic == nil ? Color.yellow : .white)
                    .lineLimit(1)
                Spacer()
                if muted {
                    Text("MUTED").fixedSize()
                        .font(.system(size: 18, weight: .black))
                        .padding(.horizontal, 10)
                        .background(Color.red, in: RoundedRectangle(cornerRadius: 4))
                }
                Text("CLIP").fixedSize()
                    .font(.system(size: 13, weight: .black))
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .foregroundStyle(meter.clipping ? Color.white : .white.opacity(0.2))
                    .background(meter.clipping ? Color.red : .control, in: RoundedRectangle(cornerRadius: 4))
            }
            HStack(spacing: 12) {
                LevelBar(peak: meter.peak, rms: meter.rms).frame(height: 22)
                Text(meter.peak <= -99 ? "-inf dB" : String(format: "%.0f dB", meter.peak))
                    .font(.system(size: 18, weight: .semibold)).monospacedDigit()
                    .frame(width: 72, alignment: .trailing)
            }
        }
        .padding(.horizontal, 14 * fit).padding(.vertical, fit < 0.8 ? 4 : 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color.panel)
        .howTo("Levels", "How loud you are. If CLIP lights up, turn the mic down or move back.")
    }
}

/// -60 to 0 dBFS. Solid to the RMS, faint on to the peak, with a line at the peak.
private struct LevelBar: View {
    let peak: Float, rms: Float

    private static let zones: [(low: Float, high: Float, color: Color)] = [
        (-60, -12, .green), (-12, -3, .yellow), (-3, 0, .red),
    ]

    var body: some View {
        Canvas { context, size in
            func x(_ db: Float) -> CGFloat { size.width * CGFloat(min(max((db + 60) / 60, 0), 1)) }
            for zone in Self.zones {
                let left = x(zone.low)
                let layers: [(Float, Double)] = [(0, 0.12), (peak, 0.4), (rms, 1)]
                for (db, opacity) in layers {
                    let right = min(x(db), x(zone.high))
                    if right > left {
                        let rect = CGRect(x: left, y: 0, width: right - left, height: size.height)
                        context.fill(Path(rect), with: .color(zone.color.opacity(opacity)))
                    }
                }
            }
            if peak > -60 {
                let rect = CGRect(x: max(0, x(peak) - 3), y: 0, width: 3, height: size.height)
                context.fill(Path(rect), with: .color(.white))
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 4))
    }
}
