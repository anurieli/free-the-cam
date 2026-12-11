import Foundation
import Security

/// Rooms, with KIE (kie.ai). The canvas and its mask go up, KIE fills in only the room around the frame (white in the mask), the picture comes back.
/// All network access goes through `Send`, so tests never touch the network.
package enum KIE {
    package typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)

    /// Nano Banana 3 takes a mask, so the frame (black in it) is kept and never redrawn.
    package static let model = "nano-banana-3"

    package enum Problem: LocalizedError, Equatable {
        case key, credits, busy, failed(String), timedOut, unreadable

        package var errorDescription: String? {
            switch self {
            case .key: "KIE didn't accept your key. Check it in Settings, AI."
            case .credits: "Your KIE account is out of credits."
            case .busy: "KIE is busy. Try again in a minute."
            case .failed(let m): "KIE couldn't make it: \(m)"
            case .timedOut: "KIE took more than 5 minutes."
            case .unreadable: "KIE's answer couldn't be read."
            }
        }
    }

    private static let uploadURL = URL(string: "https://kieai.redpandaai.co/api/file-stream-upload")!
    private static let createURL = URL(string: "https://api.kie.ai/api/v1/jobs/createTask")!
    private static let infoURL = "https://api.kie.ai/api/v1/jobs/recordInfo"

    /// What every KIE answer looks like. The code can be 401, 402 or 429 even when the HTTP status is 200.
    private struct Answer: Decodable {
        struct Inner: Decodable {
            let downloadUrl: String?, taskId: String?, state: String?, resultJson: String?, failMsg: String?
        }
        let code: Int?
        let msg: String?
        let data: Inner?
    }

    /// Checks the status and the code inside, and gives back what came in the answer.
    private static func open(_ data: Data, status: Int) throws -> Answer.Inner {
        let answer = try? JSONDecoder().decode(Answer.self, from: data)
        if let problem = problem(status, msg: answer?.msg) { throw problem }
        if let code = answer?.code, let problem = problem(code, msg: answer?.msg) { throw problem }
        guard let inner = answer?.data else { throw Problem.unreadable }
        return inner
    }

    /// What a status or code means. Anything unusual says what KIE said, if it said anything.
    private static func problem(_ code: Int, msg: String? = nil) -> Problem? {
        switch code {
        case 401, 403: .key
        case 402: .credits
        case 429, 500...: .busy
        case 200..<300: nil
        default: .failed(msg.flatMap { $0.isEmpty ? nil : $0 } ?? "error \(code)")
        }
    }

    private static func bearer(_ request: inout URLRequest, _ key: String) {
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
    }

    /// Puts a picture (the canvas, its mask, a saved room) where KIE can read it, and gives back its address.
    package static func upload(_ data: Data, name: String, key: String, send: Send) async throws -> URL {
        let boundary = "kie-" + UUID().uuidString
        var body = Data()
        func field(_ n: String, _ v: String) {
            body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"\(n)\"\r\n\r\n\(v)\r\n".utf8))
        }
        let type = name.lowercased().hasSuffix(".png") ? "image/png" : "image/jpeg"
        body.append(Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(type)\r\n\r\n".utf8))
        body.append(data)
        body.append(Data("\r\n".utf8))
        field("uploadPath", "rooms")
        field("fileName", name)
        body.append(Data("--\(boundary)--\r\n".utf8))

        var request = URLRequest(url: uploadURL, timeoutInterval: 120)
        request.httpMethod = "POST"
        request.setValue("multipart/form-data; boundary=\(boundary)", forHTTPHeaderField: "Content-Type")
        bearer(&request, key)
        request.httpBody = body
        let (answer, status) = try await send(request)
        guard let text = try open(answer, status: status).downloadUrl, let url = URL(string: text) else { throw Problem.unreadable }
        return url
    }

    /// Asks KIE to make the room. Gives back the task to wait for.
    /// `images[0]` is the canvas, the picture that is changed; the rest only show KIE things to keep the same. `mask` is the canvas's mask, the same size as it:
    /// white is painted, black is kept. With a mask the aspect ratio must be `auto`.
    package static func start(prompt: String, images: [URL], mask: URL, key: String, send: Send) async throws -> String {
        let input: [String: Any] = [
            "prompt": prompt, "image_input": images.map(\.absoluteString), "mask_url": mask.absoluteString,
            "aspect_ratio": "auto", "resolution": "4K", "output_format": "png",
        ]
        var request = URLRequest(url: createURL, timeoutInterval: 60)
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        bearer(&request, key)
        request.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "input": input] as [String: Any])
        let (answer, status) = try await send(request)
        guard let task = try open(answer, status: status).taskId, !task.isEmpty else { throw Problem.unreadable }
        return task
    }

    private struct Bad: Error { let error: Error; init(_ error: Error) { self.error = error } }
    private struct Results: Decodable { let resultUrls: [String]? }

    /// Polls until the picture is ready. Time is counted from the sleeps, so a test with no sleep runs at once.
    /// The picture's address must be https: anything else is an answer that can't be read, and is never fetched.
    package static func wait(task: String, key: String, send: Send, every: Duration = .seconds(5), limit: Duration = .seconds(300),
                             sleep: @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }) async throws -> URL {
        var elapsed = Duration.zero
        var bad = 0
        while elapsed < limit {
            try Task.checkCancellation()
            var components = URLComponents(string: infoURL)!
            components.queryItems = [URLQueryItem(name: "taskId", value: task)]
            var request = URLRequest(url: components.url!, timeoutInterval: 60)
            bearer(&request, key)
            // One bad moment must not end a job that is already paid for: a lost connection or a busy
            // answer is waited out, up to three in a row. Everything else ends it at once.
            let inner: Answer.Inner
            do {
                let reply: (Data, Int)
                do { reply = try await send(request) } catch is CancellationError { throw CancellationError() } catch { throw Bad(error) }
                do { inner = try open(reply.0, status: reply.1) } catch Problem.busy { throw Bad(Problem.busy) }
                bad = 0
            } catch let slip as Bad {
                bad += 1
                if bad > 3 { throw slip.error }
                try await sleep(every)
                elapsed += every
                continue
            }
            switch inner.state {
            case "success":
                guard let json = inner.resultJson, let results = try? JSONDecoder().decode(Results.self, from: Data(json.utf8)),
                      let first = results.resultUrls?.first, let url = URL(string: first), url.scheme?.lowercased() == "https", url.host != nil else { throw Problem.unreadable }
                return url
            case "fail":
                throw Problem.failed(inner.failMsg.flatMap { $0.isEmpty ? nil : $0 } ?? "no reason given")
            default: break
            }
            try await sleep(every)
            elapsed += every
        }
        throw Problem.timedOut
    }

    /// Fetches the finished picture.
    package static func download(_ url: URL, send: Send) async throws -> Data {
        var request = URLRequest(url: url, timeoutInterval: 120)
        request.httpMethod = "GET"
        let (data, status) = try await send(request)
        if let problem = problem(status) { throw problem }
        return data
    }

    package static let live: Send = { request in
        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        } catch let error as URLError where error.code == .cancelled { throw CancellationError() } catch is URLError {
            throw Problem.failed("couldn't reach KIE. Check the internet connection.")
        }
    }

    package static let defaultRoom = "a spacious modern home office with a large dark walnut desk, a bookshelf and a plant. On the desk, off to one side, an open laptop, a notebook and a pen"

    /// What KIE is told: a fixed part that keeps the photo as it is, then the room the person wished for.
    package static func words(_ wish: String, again: Bool) -> String {
        let fixed = """
        Outpaint only: fill the gray border around the photo. The photo in the middle is a fixed window into the scene; do not change, move, resize or redraw anything inside it. \
        Continue every line, wall, light and object that touches its edges seamlessly outward, with the same camera, lens, perspective and light. \
        Below the photo, a large desk spans the width; its top surface begins right at the bottom edge of the photo, so the person's lower body is hidden behind it, and the desk ends somewhere in the room with its corner showing. \
        Anything that crosses the photo's bottom edge, such as a microphone, continues down without a break onto its stand or arm, which rests on or is clamped to the desk. \
        Photorealistic and natural. No extra people, and no hands, arms or body parts outside the photo.
        """
        let clean = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        var out = fixed + "\n\nThe room: " + (clean.isEmpty ? defaultRoom : clean)
        if again {
            out += "\n\nThe second image is the desk from a room made before for another take. Use the same desk, the same wood, " +
                "and the same things on it in the same spots, apart from any microphone, which follows this photo. " +
                "Build the rest of the room outward from this photo's own walls, doors, corners, lines and light, so no edge of the photo shows."
        }
        return out
    }
}

/// The KIE key, in the login keychain.
package enum KIEKey {
    private static let what: [String: Any] = [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "local.recorder.kie", kSecAttrAccount as String: "key"]

    package static func read() -> String? {
        var out: CFTypeRef?
        let ask = what.merging([kSecReturnData as String: true]) { $1 }
        guard SecItemCopyMatching(ask as CFDictionary, &out) == errSecSuccess, let data = out as? Data else { return nil }
        return String(data: data, encoding: .utf8)
    }

    /// Whether there is one, without asking to see it.
    package static var there: Bool { SecItemCopyMatching(what as CFDictionary, nil) == errSecSuccess }

    /// Keeps `key`, or with only spaces takes the key out. A key already there is changed in place, so a save that fails never loses it.
    @discardableResult package static func save(_ key: String) -> Bool {
        let clean = key.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else {
            SecItemDelete(what as CFDictionary)
            return true
        }
        let data = Data(clean.utf8)
        let changed = SecItemUpdate(what as CFDictionary, [kSecValueData as String: data] as CFDictionary)
        guard changed == errSecItemNotFound else { return changed == errSecSuccess }
        return SecItemAdd(what.merging([kSecValueData as String: data, kSecAttrLabel as String: "Free the Cam, KIE"]) { $1 } as CFDictionary, nil) == errSecSuccess
    }
}
