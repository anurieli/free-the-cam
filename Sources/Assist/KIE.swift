import Foundation
import Security

/// Rooms, with KIE (kie.ai). The canvas and its mask go up, KIE fills in the room around the frame (clear in the mask), the picture comes back.
/// All network access goes through `Send`, so tests never touch the network.
package enum KIE {
    package typealias Send = @Sendable (URLRequest) async throws -> (Data, Int)

    /// GPT Image 2.6 with a mask. On the same frame of a night take, with the same words, Nano Banana 3 left a box, a second lamp and a new wall at the frame's edge,
    /// and was busy one time in three; this one carried the walls, the lamp's light and the mic on with no edge to see, and gave the same kind of room for two takes.
    package static let model = ImageModel.gptImage26.rawValue

    /// The models a room can be made with: only ones that paint through a mask, so the frame comes back as it was sent and the live video lines up with the room.
    /// Picked in Settings, AI, Frame expansion.
    package enum ImageModel: String, CaseIterable, Sendable {
        case gptImage26 = "gpt-image-2-6/sunburst-image-to-image"
        case nanoBanana3 = "nano-banana-3"

        package static let key = "roomModel"

        /// The one picked. Nothing picked, or a model no longer offered: GPT Image 2.6.
        package static func picked(_ d: UserDefaults) -> ImageModel { d.string(forKey: key).flatMap(ImageModel.init(rawValue:)) ?? .gptImage26 }

        package var name: String { self == .gptImage26 ? "GPT Image 2.6" : "Nano Banana 3" }

        /// GPT Image paints where the mask is clear; Nano Banana 3 where it is white. Both keep what is solid black.
        package var whiteMask: Bool { self == .nanoBanana3 }

        /// `tall`: a vertical canvas, 9:16, which comes back at 2160 x 3840.
        func input(prompt: String, images: [URL], mask: URL, tall: Bool = false) -> [String: Any] {
            switch self {
            case .gptImage26:
                return ["prompt": prompt, "input_urls": images.map(\.absoluteString), "mask_url": mask.absoluteString,
                        "aspect_ratio": tall ? "9:16" : "16:9", "resolution": "4K", "quality": "high", "output_format": "png"]
            case .nanoBanana3:
                // With a mask the shape must be "auto": it comes back the canvas's shape, a little bigger, and is lined up like any answer.
                return ["prompt": prompt, "image_input": images.map(\.absoluteString), "mask_url": mask.absoluteString,
                        "aspect_ratio": "auto", "resolution": "4K", "output_format": "png"]
            }
        }
    }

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
            let downloadUrl: String?, taskId: String?, state: String?, resultJson: String?, failMsg: String?, creditsConsumed: Double?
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
    /// `images[0]` is the canvas, the picture that is changed; the rest show KIE the room it is set in (`sheet`) and his microphone on its stand (`mic`). `mask` is the canvas's mask, the same size as it:
    /// clear is painted, solid is kept. The canvas is 16:9, and comes back at 3840 x 2160; with `tall` it is 9:16, and comes back at 2160 x 3840.
    package static func start(prompt: String, images: [URL], mask: URL, model: ImageModel = .gptImage26, tall: Bool = false, key: String, send: Send) async throws -> String {
        try await create(model: model.rawValue, input: model.input(prompt: prompt, images: images, mask: mask, tall: tall), key: key, send: send)
    }

    /// Asks KIE to make something. Gives back the task to wait for. From here on it costs credits.
    static func create(model: String, input: [String: Any], key: String, send: Send) async throws -> String {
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
        try await result(task: task, key: key, send: send, every: every, limit: limit, sleep: sleep).url
    }

    /// The same, with the credits it did cost, if KIE says.
    static func result(task: String, key: String, send: Send, every: Duration, limit: Duration, sleep: @Sendable (Duration) async throws -> Void) async throws -> (url: URL, credits: Double?) {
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
                return (url, inner.creditsConsumed)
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

    /// The opening of the rules: the three images and the set that never changes.
    package static let guideIntro = """
    Widen this photograph into the person's studio. You are given three images. The first is the canvas to paint on. The second is the reference room: the fixed set this picture is always placed in. The third is the microphone sheet: the person's own microphone, whole, on its stand. The set never changes: a walnut desk; on it an open black MacBook Pro with a Cut The Edge sticker, a notebook with a pen, a matte black Cut The Edge mug, and the microphone on its slim stand; around it a framed poster, a fiddle-leaf plant, and a walnut bookcase with a small bronze statue. Your job is to show that same set from this photo's exact camera position, in this photo's light.
    """

    /// What the canvas is, for a horizontal expansion: the photo in the middle, gray at its sides and above it, brown below it.
    package static let guideCanvas = """
    The first image is a canvas: a real photo sits in the middle, flat gray surrounds it at its sides and above it, and a flat brown shape lies below it. Paint only the gray and the brown, so the finished picture is one single photograph, taken by the same camera at the same moment with a wider lens. Nobody may be able to tell where the original photo ended.
    """

    /// What the canvas is, for a vertical expansion: the photo spans the width, gray above it, brown below it.
    package static let guideCanvasTall = """
    The first image is a canvas: a real photo spans its full width, flat gray lies above it, and a flat brown shape lies below it. Paint only the gray and the brown, so the finished picture is one single tall photograph, taken by the same camera at the same moment, as if it had seen more above and below. Nobody may be able to tell where the original photo ended.
    """

    /// The rules for the photo, its edges and the camera, for both shapes.
    package static let guideRules = """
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
    - Above the photo is more of the wall its top edge shows, going straight up, in exactly the color and brightness it has at the photo's top edge.
    - The same focus. What is close to the camera (a microphone, the near desk) is as blurred outside the photo as it is inside, and the background is as soft as the photo's background. Nothing outside is sharper or cleaner than the photo.
    - The same exposure, white balance, contrast, color and grain. Light comes only from the sources the photo shows or implies, and falls off with distance from them. Just outside each edge, the brightness and color are the same as just inside it.
    """

    /// The desk, for a horizontal expansion: an ordinary desk with the room beside it.
    package static let guideDesk = """

    The desk
    - The person sits at an ordinary home desk, about 160 cm wide, seen from the camera's side of it. It is a normal desk, not a long table or a counter, and it does not reach the sides of the room.
    - The brown shape is the desk's top, and only that. The desk's far edge is the top of the brown shape: one straight level line exactly along the bottom edge of the photo and a little way past it on each side, so the desk hides the person's body below the photo. That edge ends at the brown shape's two top corners, which are the desk's far corners. From them the desk's side edges come toward the camera along the brown shape's slanted sides. The desk top fills the whole brown shape, and nothing but the desk top is painted there.
    - Beside the desk, in the gray left and right of the brown shape, is the room: the wall carried down to the floor, and the floor, seen past the desk's ends.
    - A microphone the photo's bottom edge cuts through is finished below it exactly as the section on the microphone says.
    - Anything else the bottom edge cuts through continues below it without a break, and only once.
    - No hands, arms, sleeves or any other part of a person outside the photo. No other people.
    """

    /// The desk, for a vertical expansion: the photo spans the picture, so the desk spans it too and runs off both sides.
    package static let guideDeskTall = """
    The desk
    - The person sits at an ordinary home desk, seen from the camera's side of it. The photo spans the whole width of the picture, so the desk spans it too: its far edge is one straight level line exactly along the bottom edge of the photo, from the left side of the picture to the right side, so the desk hides the person's body below the photo.
    - The brown shape is the desk's top, and only that. It runs from the photo's bottom edge down to the bottom of the picture and off both sides of the picture. The desk top fills the whole brown shape, and nothing but the desk top is painted there. There is no desk end, wall or floor beside it.
    - A microphone the photo's bottom edge cuts through is finished below it exactly as the section on the microphone says.
    - Anything else the bottom edge cuts through continues below it without a break, and only once.
    - No hands, arms, sleeves or any other part of a person outside the photo. No other people.
    """

    /// How the finished picture looks, for both shapes.
    package static let guideFinish = """
    Finish
    - A real, lived-in room photographed as it is: natural and slightly imperfect, nothing staged or glossy. No text or logos other than the ones the reference images show. No borders, frames, vignettes, split screens or leftover gray or flat brown.
    
    """

    /// The rules every room is made by, for a horizontal expansion. Each line is there because a room came back wrong without it: a second lamp beside the real one, a new wall starting at the frame's edge,
    /// a mount at the frame's edge painted out, a mic sharper below the frame than in it, a boom arm across the desk, a laptop drawn half over the frame.
    /// It opens by naming the three images and the things that never change, so KIE knows the set before it reads the rules.
    package static let guide = [guideIntro, guideCanvas, guideRules, guideDesk, guideFinish].map { $0.trimmingCharacters(in: .newlines) }.joined(separator: "\n\n")

    /// The same rules for a vertical expansion: the photo spans the picture's width, so there is no room beside it, only above it and a desk below it.
    package static let guideTall = [guideIntro, guideCanvasTall, guideRules, guideDeskTall, guideFinish].map { $0.trimmingCharacters(in: .newlines) }.joined(separator: "\n\n")

    /// The picture of the room every take is set in, the same one every time, so two takes look like one room: a walnut desk with the Cut The Edge laptop, a notebook and the black Cut The Edge mug,
    /// a framed poster on the left wall, a plant and a bookcase with a small statue at the right, a flat ceiling with crown moulding. Its middle, where the frame and the frame's own walls go, is flat gray:
    /// with the walls shown there, KIE copied them and the frame looked pasted in. It is a file in the app, and goes to KIE after the canvas, as the second image.
    package static let sheet = "room"

    /// What every room has, from the reference room.
    package static let reference = """
    The second image is the reference room: the room this picture is always set in. Recreate it as this photo's camera sees it: the same objects, each in its own place in the room, drawn from this camera's exact height, tilt and lens, in the photo's light. The objects are fixed. Only the viewpoint and the light follow the photo, so a thing may sit a little differently in the picture than it does in the reference, as it would when the camera is a little higher, lower or closer. It is never in a different place in the room, never a different design, and never missing. Its large flat gray area is not part of the room: it only covers the place where the photo and the photo's own surroundings go. What the reference shows on the desk is in this picture too, each thing where the reference has it, the same object in the same design at the same size:
    - The same walnut desk with the same grain, clear and tidy.
    - On the desk's left front, the same open black MacBook Pro seen from behind, with the Apple logo and the same Cut The Edge sticker on its lid. The whole laptop is below the photo's bottom edge, with a strip of bare desk between the photo and the top of its lid.
    - On the desk's right, the same notebook with its pen, and the same matte black Cut The Edge mug with coffee in it. Both are below the photo's bottom edge.
    - Apart from the microphone's stand and its one cable, nothing else is on the desk: no other things, no second cup, no other cables.
    - The reference shows the desk without the microphone, because the microphone is in the photo. It is finished as the section on the microphone says, in front of the desk and of anything on the desk that is behind it.
    - The light, the time of day, the exposure and the white balance are the photo's. In a dim or lamp-lit photo the desk and everything on it are dim and lamp-lit in the same way, with the shadows that light gives.
    """

    /// The picture of his microphone, whole, on its stand: a short black broadcast mic in its swing mount, on one thin rod with a small round base, with one thin cable.
    /// Made from the mic in his own takes, seen as his camera sees it. It is a file in the app, and goes to KIE after the reference room, as the third image.
    /// Without it KIE made up what is under the frame each time: a long tube, a thick stand, a cable like a hose.
    package static let mic = "mic"

    /// How a microphone the frame's bottom edge cuts is finished, from the microphone sheet.
    package static let microphone = """
    The third image is the microphone sheet. It shows the whole of the microphone the photo shows the top of, and what holds it. Use it for everything below the photo's bottom edge when that edge cuts through a microphone.
    - The microphone in the photo is the one on the sheet: a short, stubby, matte black broadcast microphone. Below the photo's bottom edge it carries on from exactly where it is cut, on the same line, at the same size, color, brightness and blur, and it ends soon: its body ends in the flat round rear cap the sheet shows. It never grows into a long tube or a barrel.
    - Its rear end is the part nearest the camera. Just below the photo's edge the body is exactly as wide as it is at the edge, and it does not get narrower toward the rear cap. Its outline runs straight on across the edge, with no step and no pinch.
    - It hangs in the same U-shaped swing mount as on the sheet, with a round knob at each side of the body.
    - Under the mount is the same slim stand: one thin, straight, round, matte black rod going straight down. However large the microphone is in the photo, the rod stays a thin rod: about a fifth as wide as the microphone's body is here, never wider, the same width all the way down. It stands on the same small, flat, round, black base on the desk top, close to the camera. If the base would fall below the bottom of the picture, the rod simply runs out of the bottom of the picture.
    - The same single thin black cable leaves the middle of the rear cap, hangs down behind the rod and lies on the desk. It is a thin wire: about a tenth as wide as the microphone's body is here, thinner than the rod. It is never a thick cable or a hose, and there is no second cable.
    - No boom arm, no springs, no clamp, no gooseneck, no shock mount, no pop filter.
    - The stand and the cable are as close to the camera as the microphone is, so they are as blurred and as softly lit as the microphone is in the photo, not sharp like the sheet. When the microphone is out of focus in the photo, everything of it below the photo is out of focus by the same amount: soft edges, no crisp detail.
    - No lettering or logo is painted on the microphone below the photo, unless the photo's bottom edge cuts through lettering the photo already shows.
    - The laptop, the notebook and the mug keep their places. If one of them would be hidden behind the microphone or its stand, it sits a little further to its own side.
    - A photo with no microphone at its bottom edge gets no microphone, no stand and no cable.
    """

    /// The room every take gets unless the person describes another: the reference room as it is, so two takes look like one room.
    package static let defaultRoom = """
    - The room is the reference room, with each thing where the reference has it in the picture, the same object in the same design at the same size: on the side wall at the left, the same framed poster; at the right, the same fiddle-leaf plant on its wooden stand, and at the right edge the same walnut bookcase with the same books and things on its shelves and the same small bronze statue on top; the same wood floor and white baseboards beside the desk; the same flat ceiling with its crown moulding and small recessed lights. Nothing else is added: no other furniture.
    - Where the reference is gray, the room is the photo's own room, carried on from the photo's four edges by the rules above: its walls, doors, door frames, lamps, furniture and light go on from exactly where the edges cut them, up to the ceiling, out to the two side walls and down behind the desk. Nothing from the reference is put there, and no door, wall corner or beam is invented there.
    - The walls are the photo's walls in the photo's own color, and the reference's side walls and ceiling take that color and the photo's light too.
    - Something the photo's edges cut through (a door, a bed, a lamp, a coat) carries on where it is, as far as it really goes. A reference thing that would stand in its way moves a little aside along the same wall, or is left out. It is never put in front of the photo.
    """

    /// Added to a room the person describes: the desk and what is on it stay the reference's, the rest of the reference room is the default room's.
    package static let ownRoom = "- From the reference, this room keeps only the desk and what is on it. The reference's poster, plant, bookcase, floor and ceiling are left out, unless this room is said to have them."

    /// The room every vertical take gets unless the person describes another. The view is narrow, so the photo's own room fills the width: only the wall above it and the desk below it are made.
    package static let defaultRoomTall = """
    - The view is tall and narrow: the photo spans the whole width of the picture, so the poster, the plant and the bookcase of the reference room are beside this view and are not added. Only what the photo itself already shows of them stays, finished where its edges cut it.
    - Above the photo, the wall its top edge shows goes straight up, in the photo's own wall color and light, to the same flat ceiling with its crown moulding and small recessed lights from the reference room. Nothing else hangs on it or stands against it, except what the photo's top edge cuts through, which carries on where it is, as far as it really goes.
    - Below the photo is the reference room's desk, with each thing where the reference has it: the open MacBook on the left, the notebook with its pen and the mug on the right, the microphone's stand in the middle. Nothing else is added: no other furniture.
    - Where the reference is gray, the room is the photo's own room, carried on from the photo's top edge by the rules above. No door, wall corner or beam is invented there.
    """

    /// What KIE is told for a room: the rules, what every room has, his microphone and its stand, then the room the person wished for, or the default one (for no wish, or the default one's own words, as a saved room keeps them).
    /// `tall`: for a vertical expansion, with the rules and the default room made for it.
    package static func words(_ wish: String, tall: Bool = false) -> String {
        let clean = wish.trimmingCharacters(in: .whitespacesAndNewlines)
        let standard = tall ? defaultRoomTall : defaultRoom
        return (tall ? guideTall : guide) + "\n\nThe reference room\n" + reference + "\n\nThe microphone\n" + microphone + "\n\nThe room\n"
            + (clean.isEmpty || clean == defaultRoom || clean == defaultRoomTall ? standard : clean + "\n" + ownRoom)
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
