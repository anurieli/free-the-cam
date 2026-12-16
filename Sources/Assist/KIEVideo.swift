import Foundation

/// Short video clips from words alone, with the same KIE account that makes rooms.
package extension KIE {
    enum Video {
        /// Kling 3.0: the model the edit skills already use for moving pictures. See https://docs.kie.ai/market/kling/kling-3-0
        package static let model = "kling-3.0/video"
        package static let name = "Kling 3.0 from KIE"
        /// KIE makes whole seconds, from 3 to 15.
        package static let lengths = 3...15

        /// Dollars a second for 1920 x 1080 without sound, as KIE publishes it on https://kie.ai/kling-3-0 (20.2 credits a second). Read there on 15 December 2026.
        /// When KIE changes its price, change it here. What a clip did cost is written down afterwards as KIE says it, whatever is here.
        package static let dollarsPerSecond = 0.101
        /// KIE sells credits at 200 for a dollar.
        static let dollarsPerCredit = 0.005

        /// nil: KIE doesn't make that length, so there is no price.
        package static func price(seconds: Int) -> Double? { lengths.contains(seconds) ? Double(seconds) * dollarsPerSecond : nil }

        package enum Shape: String, CaseIterable, Sendable {
            case wide = "16:9", tall = "9:16", square = "1:1"
            /// The one nearest to a picture this size.
            package static func near(width: Double, height: Double) -> Shape {
                guard width > 0, height > 0 else { return .wide }
                let r = width / height
                return r > 1.2 ? .wide : r < 1 / 1.2 ? .tall : .square
            }
        }

        static func input(prompt: String, seconds: Int, shape: Shape) -> [String: Any] {
            // 1080p, and no sound: the talking goes on under it.
            ["prompt": String(prompt.prefix(2500)), "duration": String(seconds), "aspect_ratio": shape.rawValue, "mode": "pro", "sound": false, "multi_shots": false]
        }

        /// From here on it costs money. Gives back the task to wait for.
        package static func start(prompt: String, seconds: Int, shape: Shape, key: String, send: Send) async throws -> String {
            try await KIE.create(model: model, input: input(prompt: prompt, seconds: seconds, shape: shape), key: key, send: send)
        }

        /// Waits for it and fetches it. `dollars`: what it did cost, if KIE says.
        package static func finish(task: String, key: String, send: Send, limit: Duration = .seconds(500),
                                   sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async throws -> (data: Data, dollars: Double?) {
            let (url, credits) = try await KIE.result(task: task, key: key, send: send, every: .seconds(8), limit: limit, sleep: sleep)
            let data = try await KIE.download(url, send: send)
            // A movie file says so at its start.
            guard data.count > 12, data.subdata(in: data.startIndex + 4..<data.startIndex + 8) == Data("ftyp".utf8) else { throw Problem.unreadable }
            return (data, credits.map { $0 * dollarsPerCredit })
        }
    }
}
