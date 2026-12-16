import Assist
import Foundation
import Jobs

extension ClipMaker {
    /// Clips from KIE, with the same key that makes rooms. Only the app reads it, when a clip is really made: a job never sees it.
    static func kie(send: @escaping KIE.Send = KIE.live, key: @escaping @Sendable () -> String? = { KIEKey.read() }, there: @escaping @Sendable () -> Bool = { KIEKey.there },
                    sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) -> ClipMaker {
        @Sendable func mine() throws -> String {
            guard let k = key()?.trimmingCharacters(in: .whitespacesAndNewlines), !k.isEmpty else { throw Failed(noKey) }
            return k
        }
        /// What KIE said, without the key, whatever it says.
        @Sendable func clean(_ error: Error, _ key: String) -> String { error.localizedDescription.replacingOccurrences(of: key, with: "[removed]") }
        return ClipMaker(name: KIE.Video.name, lengths: KIE.Video.lengths, shapes: KIE.Video.Shape.allCases.map(\.rawValue), price: { KIE.Video.price(seconds: $0.seconds) }, missing: { there() ? nil : noKey },
                         start: { r in
                             let k = try mine()
                             do { return try await KIE.Video.start(prompt: r.prompt, seconds: r.seconds, shape: .init(rawValue: r.shape) ?? .wide, key: k, send: send) } catch let p as KIE.Problem where p != .unreadable {
                                 throw Failed(clean(p, k))
                             } catch { throw JobTrouble(clean(error, k)) }
                         },
                         finish: { task in
                             // Without the key now, it may still be there later: it's paid for, so it isn't given up.
                             guard let k = try? mine() else { throw JobTrouble(noKey) }
                             do {
                                 let made = try await KIE.Video.finish(task: task, key: k, send: send, sleep: sleep)
                                 return .init(data: made.data, dollars: made.dollars)
                             } catch let KIE.Problem.failed(why) {
                                 throw Failed(clean(KIE.Problem.failed(why), k))
                             } catch KIE.Problem.timedOut {
                                 throw JobTrouble("KIE isn't done with it yet.")
                             } catch { throw JobTrouble(clean(error, k)) }
                         })
    }

    static let noKey = "There is no KIE key yet. Add it in Free the Cam under Settings, AI."
}
