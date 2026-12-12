import Foundation
import Security

/// Rooms, with KIE (kie.ai). The canvas and its mask go up, KIE fills in the room around the frame (clear in the mask), the picture comes back.
/// All network access goes through `Send`, so tests never touch the network.
package enum KIE {
    package typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)

    /// GPT Image 2.6 with a mask. On the same frame of a night take, with the same words, Nano Banana 3 left a box, a second lamp and a new wall at the frame's edge,
    /// and was busy one time in three; this one carried the walls, the lamp's light and the mic on with no edge to see, and gave the same kind of room for two takes.
    package static let model = "gpt-image-2-6/sunburst-image-to-image"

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

    /// Puts a picture (the canvas, its mask, a thing for the room) where KIE can read it, and gives back its address.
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
    /// `images[0]` is the canvas, the picture that is changed; the rest show KIE the things to put in the room (`sheet`). `mask` is the canvas's mask, the same size as it:
    /// clear is painted, solid is kept. The canvas is 16:9, and comes back at 3840 x 2160.
    package static func start(prompt: String, images: [URL], mask: URL, key: String, send: Send) async throws -> String {
        let input: [String: Any] = [
            "prompt": prompt, "input_urls": images.map(\.absoluteString), "mask_url": mask.absoluteString,
            "aspect_ratio": "16:9", "resolution": "4K", "quality": "high", "output_format": "png",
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

    /// The rules every room is made by. Each line is there because a room came back wrong without it: a second lamp beside the real one, a new wall starting at the frame's edge,
    /// a mount at the frame's edge painted out, a mic sharper below the frame than in it, a boom arm across the desk, a laptop drawn half over the frame.
    package static let guide = """
    Widen this photograph. The first image is a canvas: a real photo sits in the middle, flat gray surrounds it at its sides and above it, and a flat brown shape lies below it. Paint only the gray and the brown, so the finished picture is one single photograph, taken by the same camera at the same moment with a wider lens. Nobody may be able to tell where the original photo ended.

    The photo
    - Leave every pixel of the photo as it is. Do not move, resize, recolor, relight, sharpen or redraw it, and do not remove or tidy anything in it.
    - Dark, blurred or half-seen things at the very edge of the photo (equipment, a mount, a monitor, a door, a curtain) are real objects. Keep them, and finish them just outside the photo: each one ends close to the edge it is cut by, small and out of focus. It never grows, and never reaches across the room or over the desk.
    - Everything that is added stands wholly in the gray. Nothing new overlaps the photo or crosses its edges.

    Its edges
    - Everything the photo's edges cut through carries on outside from exactly where it is cut: walls, door frames, trim, ceiling and floor lines, furniture, lamps, clothes on a hook, a bed, cables, shadows and gradients of light. The same position, angle, thickness, color, brightness and blur on both sides of the edge.
    - Finish each cut object once. Never paint a second copy of something the photo already shows: no second lamp, plant, door, picture or microphone.
    - A plain surface at an edge (a wall, a door, a panel) is the same surface outside it. No new corner, seam, line or change of color runs along an edge of the photo.

    The camera
    - The same camera position, height, tilt, lens and perspective as the photo. Straight lines stay straight and aim at the photo's own vanishing points.
    - An ordinary room with flat walls, built square. Wall corners, door frames and window frames are upright, and the lines where walls meet the ceiling and the floor are straight. Nothing bows, leans, bends or stretches toward the corners of the picture: no fisheye, no warped walls, no slanted ceiling.
    - Above the photo is more of the wall its top edge shows, going straight up. A ceiling is shown only where the room's height would put it in view, flat and plain.
    - The same focus. What is close to the camera (a microphone, the near desk) is as blurred outside the photo as it is inside, and the background is as soft as the photo's background. Nothing outside is sharper or cleaner than the photo.
    - The same exposure, white balance, contrast, color and grain. Light comes only from the sources the photo shows or implies, and falls off with distance from them. Just outside each edge, the brightness and color are the same as just inside it.

    The desk
    - The person sits at an ordinary home desk, about 160 cm wide, seen from the camera's side of it. It is a normal desk, not a long table or a counter, and it does not reach the sides of the room.
    - The brown shape is the desk's top, and only that. The desk's far edge is the top of the brown shape: one straight level line exactly along the bottom edge of the photo and a little way past it on each side, so the desk hides the person's body below the photo. That edge ends at the brown shape's two top corners, which are the desk's far corners. From them the desk's side edges come toward the camera along the brown shape's slanted sides. The desk top fills the whole brown shape, and nothing but the desk top is painted there.
    - Beside the desk, in the gray left and right of the brown shape, is the room: the wall carried down to the floor, and the floor, seen past the desk's ends.
    - A microphone the photo's bottom edge cuts through carries on below it as the same microphone, on the same line, to its end. What holds it goes straight down and out of the bottom of the picture, close to the camera. There is no boom arm, no desk stand, no clamp and no cable anywhere on the desk.
    - Anything else the bottom edge cuts through continues below it without a break, and only once.
    - No hands, arms, sleeves or any other part of a person outside the photo. No other people.

    Finish
    - A real, lived-in room photographed as it is: natural and slightly imperfect, nothing staged or glossy. No text or logos other than the ones on the laptop and the mug. No borders, frames, vignettes, split screens or leftover gray or flat brown.
    """

    /// The picture of the things every room has, the same ones every time, so two takes look like one desk: one sheet with the laptop, the mug and the bookshelf side by side.
    /// It is a file in the app, and goes to KIE after the canvas, as the second image. One sheet, not three pictures: KIE copies them as well, for under half the price.
    package static let sheet = "things"

    /// What is on the desk, in every room.
    package static let onDesk = """
    The second image is a sheet of three things to put in the room: a laptop on its left, a mug in its middle and a bookcase on its right. They are the same objects as on the sheet, but they are in this room now: lit only by the room's own light, with the shadows and reflections that light gives, and as soft as the photo is at their distance.
    - On the desk's left side, wholly left of the photo, stands the laptop from the sheet: that exact black MacBook Pro, with that exact Cut The Edge sticker under the Apple logo. It is open and faces the person, so the camera sees the back of its lid and the sticker. A 14 inch laptop: its lid is no wider than the person's shoulders.
    - On the desk's right side, wholly right of the photo, stands the mug from the sheet: that exact white mug with its handle, its Cut The Edge logo facing the camera. An ordinary coffee mug, clearly smaller than the person's head.
    - Nothing else is on the desk: no notebook, no pen, no second cup, no cables.
    """

    /// The room every take gets unless the person describes another: simple, with one bookshelf, so two takes look like one room.
    package static let defaultRoom = """
    - A simple, uncluttered home office in the same home as the photo. The walls, doors, windows, ceiling and floor are the photo's own, carried on. Where the photo shows a plain wall at an edge, the wall carries on plain.
    - The desk is a plain dark walnut desk with a matte top, clear and tidy.
    - One bookcase, the one from the sheet, with its plant on top, stands on the floor against the wall behind the person, at the right side of the picture, well clear of the photo's edges. It is a real piece of furniture in this room, about 180 cm tall, so it stands taller than the seated person, and its foot is on the floor, hidden behind the desk where the desk is in front of it. The room's light falls on it and it casts a soft shadow on the wall. Its books are a real person's books: mixed sizes and colors, some leaning, not arranged. It is the only bookcase and the only added furniture. No furniture starts at, or runs along, an edge of the photo.
    """

    /// Added to a room the person describes: the sheet's bookshelf is the default room's.
    package static let noShelf = "- The bookcase on the sheet is left out, unless this room is said to have one."

    /// What KIE is told for a room: the rules, what is on the desk, then the room the person wished for, or the default one (for no wish, or the default one's own words, as a saved room keeps them).
    package static func words(_ wish: String) -> String {
        let clean = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        return guide + "\n\nOn the desk\n" + onDesk + "\n\nThe room\n" + (clean.isEmpty || clean == defaultRoom ? defaultRoom : clean + "\n" + noShelf)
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
