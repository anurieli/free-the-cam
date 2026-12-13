import XCTest
@testable import Assist

final class KIETests: XCTestCase {
    /// Records every request and answers by URL, from a list of answers per URL (the last one repeats).
    final class Fake: @unchecked Sendable {
        private let lock = NSLock()
        private var seen: [URLRequest] = []
        private var answers: [String: [(String, Int)]]
        init(_ answers: [String: [(String, Int)]]) { self.answers = answers }
        var requests: [URLRequest] { lock.withLock { seen } }
        var send: KIE.Send {
            { [self] request in
                lock.withLock {
                    seen.append(request)
                    let key = request.url!.host! + request.url!.path
                    var list = answers[key] ?? [("{}", 404)]
                    let (body, status) = list.count > 1 ? list.removeFirst() : list[0]
                    answers[key] = list
                    return (Data(body.utf8), status)
                }
            }
        }
    }

    final class Counter: @unchecked Sendable {
        private let lock = NSLock()
        private var n = 0
        func next() -> Int { lock.withLock { n += 1; return n } }
        var count: Int { lock.withLock { n } }
    }

    static let info = "api.kie.ai/api/v1/jobs/recordInfo"
    static func state(_ s: String, result: String? = nil, fail: String? = nil) -> (String, Int) {
        var inner: [String: Any] = ["state": s]
        if let result { inner["resultJson"] = result }
        if let fail { inner["failMsg"] = fail }
        let data = try! JSONSerialization.data(withJSONObject: ["code": 200, "data": inner])
        return (String(decoding: data, as: UTF8.self), 200)
    }
    static let noSleep: @Sendable (Duration) async throws -> Void = { _ in }

    func testUploadSendsMultipartAndReadsURL() async throws {
        let fake = Fake(["kieai.redpandaai.co/api/file-stream-upload": [(#"{"code":200,"data":{"downloadUrl":"https://f.example/a.png"}}"#, 200)]])
        let url = try await KIE.upload(Data("PNG".utf8), name: "room.png", key: "k", send: fake.send)
        XCTAssertEqual(url.absoluteString, "https://f.example/a.png")
        let request = try XCTUnwrap(fake.requests.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        XCTAssertTrue(request.value(forHTTPHeaderField: "Content-Type")!.hasPrefix("multipart/form-data; boundary="))
        let body = String(decoding: try XCTUnwrap(request.httpBody), as: UTF8.self)
        XCTAssertTrue(body.contains(#"name="file""#))
        XCTAssertTrue(body.contains(#"name="uploadPath""#))
        XCTAssertTrue(body.contains(#"name="fileName""#))
    }

    /// Nano Banana 3 takes its pictures and its mask under its own names, and keeps the canvas's shape only with "auto".
    func testNanoBananaSendsItsOwnFields() async throws {
        let fake = Fake(["api.kie.ai/api/v1/jobs/createTask": [(#"{"code":200,"data":{"taskId":"t1"}}"#, 200)]])
        let images = [URL(string: "https://f.example/a.png")!, URL(string: "https://f.example/room.jpg")!]
        _ = try await KIE.start(prompt: "p", images: images, mask: URL(string: "https://f.example/mask.png")!, model: .nanoBanana3, key: "k", send: fake.send)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(fake.requests.first?.httpBody)) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "nano-banana-3")
        let input = try XCTUnwrap(json["input"] as? [String: Any])
        XCTAssertEqual(input["prompt"] as? String, "p")
        XCTAssertEqual(input["image_input"] as? [String], ["https://f.example/a.png", "https://f.example/room.jpg"], "the canvas first: it is the one changed")
        XCTAssertEqual(input["mask_url"] as? String, "https://f.example/mask.png")
        XCTAssertEqual(input["aspect_ratio"] as? String, "auto", "a mask needs auto")
        XCTAssertEqual(input["resolution"] as? String, "4K")
        XCTAssertEqual(input["output_format"] as? String, "png")
        XCTAssertNil(input["input_urls"])
        XCTAssertNil(input["quality"])
    }

    /// The model picked in Settings, AI, Frame expansion. Nothing picked, or something unknown: GPT Image 2.6.
    func testPickedImageModel() {
        let d = UserDefaults(suiteName: "room-model-" + UUID().uuidString)!
        XCTAssertEqual(KIE.ImageModel.picked(d), .gptImage26)
        d.set("nano-banana-3", forKey: KIE.ImageModel.key)
        XCTAssertEqual(KIE.ImageModel.picked(d), .nanoBanana3)
        d.set("something-else", forKey: KIE.ImageModel.key)
        XCTAssertEqual(KIE.ImageModel.picked(d), .gptImage26)
        XCTAssertEqual(KIE.ImageModel.gptImage26.rawValue, KIE.model)
        XCTAssertFalse(KIE.ImageModel.gptImage26.whiteMask)
        XCTAssertTrue(KIE.ImageModel.nanoBanana3.whiteMask)
    }

    func testStartSendsModelAndInput() async throws {
        let fake = Fake(["api.kie.ai/api/v1/jobs/createTask": [(#"{"code":200,"data":{"taskId":"t1"}}"#, 200)]])
        let images = [URL(string: "https://f.example/a.png")!, URL(string: "https://f.example/room.jpg")!]
        let task = try await KIE.start(prompt: "p", images: images, mask: URL(string: "https://f.example/mask.png")!, key: "k", send: fake.send)
        XCTAssertEqual(task, "t1")
        let request = try XCTUnwrap(fake.requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "gpt-image-2-6/sunburst-image-to-image")
        let input = try XCTUnwrap(json["input"] as? [String: Any])
        XCTAssertEqual(input["prompt"] as? String, "p")
        XCTAssertEqual(input["aspect_ratio"] as? String, "16:9", "the canvas's shape, so it comes back the canvas's size")
        XCTAssertEqual(input["quality"] as? String, "high")
        XCTAssertEqual(input["mask_url"] as? String, "https://f.example/mask.png")
        XCTAssertEqual(input["resolution"] as? String, "4K")
        XCTAssertEqual(input["output_format"] as? String, "png")
        XCTAssertEqual(input["input_urls"] as? [String], ["https://f.example/a.png", "https://f.example/room.jpg"], "the canvas first: it is the one changed")
        XCTAssertNil(input["image_input"])
        XCTAssertNil(input["background"])
        XCTAssertNil(input["video_url"])
    }

    func testWaitReturnsFirstResultURL() async throws {
        let done = Self.state("success", result: #"{"resultUrls":["https://f.example/out.png","https://f.example/b.png"]}"#)
        let fake = Fake([Self.info: [Self.state("waiting"), Self.state("generating"), done]])
        let url = try await KIE.wait(task: "t1", key: "k", send: fake.send, sleep: Self.noSleep)
        XCTAssertEqual(url.absoluteString, "https://f.example/out.png")
        XCTAssertEqual(fake.requests.count, 3)
        XCTAssertEqual(fake.requests[0].url?.query, "taskId=t1")
        XCTAssertEqual(fake.requests[0].value(forHTTPHeaderField: "Authorization"), "Bearer k")
    }

    func testWaitFails() async {
        let fake = Fake([Self.info: [Self.state("fail", fail: "bad picture")]])
        do {
            _ = try await KIE.wait(task: "t1", key: "k", send: fake.send, sleep: Self.noSleep)
            XCTFail("should fail")
        } catch { XCTAssertEqual(error as? KIE.Problem, .failed("bad picture")) }
    }

    func testCodesInsideOK() async {
        let cases: [(Int, KIE.Problem)] = [(401, .key), (402, .credits), (429, .busy)]
        for (code, problem) in cases {
            let body = #"{"code":\#(code),"msg":"no"}"#
            let fake = Fake([
                "kieai.redpandaai.co/api/file-stream-upload": [(body, 200)],
                "api.kie.ai/api/v1/jobs/createTask": [(body, 200)],
                Self.info: [(body, 200)],
            ])
            do { _ = try await KIE.upload(Data(), name: "a.png", key: "k", send: fake.send); XCTFail("upload \(code)") } catch { XCTAssertEqual(error as? KIE.Problem, problem) }
            do { _ = try await KIE.start(prompt: "p", images: [], mask: URL(string: "https://f.example/mask.png")!, key: "k", send: fake.send); XCTFail("start \(code)") } catch { XCTAssertEqual(error as? KIE.Problem, problem) }
            do { _ = try await KIE.wait(task: "t", key: "k", send: fake.send, sleep: Self.noSleep); XCTFail("wait \(code)") } catch { XCTAssertEqual(error as? KIE.Problem, problem) }
        }
    }

    func testWaitTimesOut() async {
        let fake = Fake([Self.info: [Self.state("generating")]])
        do {
            _ = try await KIE.wait(task: "t1", key: "k", send: fake.send, every: .seconds(5), limit: .seconds(300), sleep: Self.noSleep)
            XCTFail("should time out")
        } catch { XCTAssertEqual(error as? KIE.Problem, .timedOut) }
        XCTAssertEqual(fake.requests.count, 60)
    }

    func testWaitSurvivesOneBadPoll() async throws {
        let done = Self.state("success", result: #"{"resultUrls":["https://f.example/out.png"]}"#)
        let fake = Fake([Self.info: [Self.state("waiting"), ("oops", 500), done]])
        let url = try await KIE.wait(task: "t1", key: "k", send: fake.send, sleep: Self.noSleep)
        XCTAssertEqual(url.absoluteString, "https://f.example/out.png")
        XCTAssertEqual(fake.requests.count, 3)
    }

    func testWaitSurvivesLostConnectionAndResetsCount() async throws {
        let done = Self.state("success", result: #"{"resultUrls":["https://f.example/out.png"]}"#)
        let calls = Counter()
        let send: KIE.Send = { _ in
            switch calls.next() {
            case 1, 2, 3, 5, 6, 7: throw KIE.Problem.failed("couldn't reach KIE.")
            case 4: return (Data(Self.state("generating").0.utf8), 200)
            default: return (Data(done.0.utf8), 200)
            }
        }
        let url = try await KIE.wait(task: "t1", key: "k", send: send, sleep: Self.noSleep)
        XCTAssertEqual(url.absoluteString, "https://f.example/out.png")
        XCTAssertEqual(calls.count, 8)
    }

    func testWaitStopsAfterFourBadPolls() async {
        let fake = Fake([Self.info: [("oops", 500)]])
        do {
            _ = try await KIE.wait(task: "t1", key: "k", send: fake.send, sleep: Self.noSleep)
            XCTFail("should stop")
        } catch { XCTAssertEqual(error as? KIE.Problem, .busy) }
        XCTAssertEqual(fake.requests.count, 4)
    }

    func testWaitStopsAtOnceOnOtherProblems() async {
        for (body, status, problem) in [(#"{"code":401}"#, 200, KIE.Problem.key), ("", 402, .credits), (#"{"code":422,"msg":"bad"}"#, 200, .failed("bad"))] {
            let fake = Fake([Self.info: [(body, status)]])
            do { _ = try await KIE.wait(task: "t", key: "k", send: fake.send, sleep: Self.noSleep); XCTFail() } catch { XCTAssertEqual(error as? KIE.Problem, problem) }
            XCTAssertEqual(fake.requests.count, 1)
        }
    }

    func testOtherCodesUseKIEsWords() async {
        let inside = Fake(["api.kie.ai/api/v1/jobs/createTask": [(#"{"code":422,"msg":"prompt too long"}"#, 200)]])
        do { _ = try await KIE.start(prompt: "p", images: [], mask: URL(string: "https://f.example/mask.png")!, key: "k", send: inside.send); XCTFail() } catch { XCTAssertEqual(error as? KIE.Problem, .failed("prompt too long")) }
        let status = Fake(["api.kie.ai/api/v1/jobs/createTask": [(#"{"msg":"bad input"}"#, 422)]])
        do { _ = try await KIE.start(prompt: "p", images: [], mask: URL(string: "https://f.example/mask.png")!, key: "k", send: status.send); XCTFail() } catch { XCTAssertEqual(error as? KIE.Problem, .failed("bad input")) }
        let bare = Fake(["api.kie.ai/api/v1/jobs/createTask": [("", 422)]])
        do { _ = try await KIE.start(prompt: "p", images: [], mask: URL(string: "https://f.example/mask.png")!, key: "k", send: bare.send); XCTFail() } catch { XCTAssertEqual(error as? KIE.Problem, .failed("error 422")) }
    }

    func testSuccessWithoutURLs() async {
        for result in [#"{"resultUrls":[]}"#, "not json"] {
            let fake = Fake([Self.info: [Self.state("success", result: result)]])
            do {
                _ = try await KIE.wait(task: "t1", key: "k", send: fake.send, sleep: Self.noSleep)
                XCTFail("should fail")
            } catch { XCTAssertEqual(error as? KIE.Problem, .unreadable) }
        }
    }

    /// Only an https address is fetched: any other is an answer that can't be read.
    func testResultMustBeHTTPS() async throws {
        for address in ["http://f.example/out.png", "file:///etc/hosts", "ftp://f.example/out.png", "f.example/out.png", "https:///out.png"] {
            let fake = Fake([Self.info: [Self.state("success", result: #"{"resultUrls":["\#(address)"]}"#)]])
            do {
                _ = try await KIE.wait(task: "t1", key: "k", send: fake.send, sleep: Self.noSleep)
                XCTFail("\(address) should not be fetched")
            } catch { XCTAssertEqual(error as? KIE.Problem, .unreadable, address) }
        }
        let fake = Fake([Self.info: [Self.state("success", result: #"{"resultUrls":["HTTPS://f.example/out.png"]}"#)]])
        let url = try await KIE.wait(task: "t1", key: "k", send: fake.send, sleep: Self.noSleep)
        XCTAssertEqual(url.host, "f.example")
    }

    func testWordsForTheDefaultRoomAndAWish() {
        let plain = KIE.words("  ")
        XCTAssertTrue(plain.hasPrefix("Widen this photograph into the person's studio. You are given three images."), "it names the pictures and the set before the rules")
        XCTAssertTrue(plain.contains("The set never changes: a walnut desk; on it an open black MacBook Pro with a Cut The Edge sticker, a notebook with a pen, a matte black Cut The Edge mug, and the microphone on its slim stand"))
        XCTAssertTrue(plain.contains("show that same set from this photo's exact camera position, in this photo's light"))
        XCTAssertTrue(plain.contains("Leave every pixel of the photo as it is."))
        XCTAssertTrue(plain.contains("The desk's far edge is the top of the brown shape"), "the canvas shows where the desk goes")
        XCTAssertTrue(plain.contains("an ordinary home desk"), "a normal desk, not a slab from wall to wall")
        XCTAssertTrue(plain.contains("no fisheye, no warped walls"))
        XCTAssertTrue(plain.contains("No boom arm, no springs, no clamp, no gooseneck, no shock mount, no pop filter."), "never an arm across the desk")
        XCTAssertTrue(plain.contains("The third image is the microphone sheet."))
        XCTAssertTrue(plain.contains("It never grows into a long tube or a barrel."))
        XCTAssertTrue(plain.contains("the rod stays a thin rod: about a fifth as wide as the microphone's body is here"), "never a thick stand")
        XCTAssertTrue(plain.contains("It is a thin wire: about a tenth as wide as the microphone's body is here"), "never a thick cable")
        XCTAssertTrue(plain.contains("A photo with no microphone at its bottom edge gets no microphone, no stand and no cable."))
        XCTAssertTrue(plain.contains("Only the viewpoint and the light follow the photo"), "the things are fixed, how the camera sees them is the take's")
        XCTAssertTrue(plain.contains("The second image is the reference room"))
        XCTAssertTrue(plain.contains("the same open black MacBook Pro seen from behind, with the Apple logo and the same Cut The Edge sticker"))
        XCTAssertTrue(plain.contains("the same matte black Cut The Edge mug"))
        XCTAssertTrue(plain.contains("no other things, no second cup, no other cables"))
        XCTAssertTrue(plain.hasSuffix(KIE.defaultRoom))
        XCTAssertTrue(plain.contains("the same framed poster"))
        XCTAssertTrue(plain.contains("the same walnut bookcase"))
        XCTAssertTrue(plain.contains("Where the reference is gray, the room is the photo's own room"), "the frame's own walls carry on: with the reference's walls there, the frame looked pasted in")
        XCTAssertFalse(plain.contains(KIE.ownRoom))
        XCTAssertEqual(KIE.words(KIE.defaultRoom), plain, "a saved room keeps the default room's words: still the default room")
        let asked = KIE.words("a loft with brick walls")
        XCTAssertTrue(asked.hasSuffix("The room\na loft with brick walls\n" + KIE.ownRoom))
        XCTAssertTrue(asked.contains("the same open black MacBook Pro"), "the desk, the laptop and the mug are in every room")
        XCTAssertFalse(asked.contains("the same framed poster"))
        XCTAssertFalse(plain.contains("\u{2014}") || asked.contains("\u{2014}"))
    }

    func testProblemWords() {
        XCTAssertEqual(KIE.Problem.failed("x").errorDescription, "KIE couldn't make it: x")
        XCTAssertEqual(KIE.Problem.timedOut.errorDescription, "KIE took more than 5 minutes.")
    }
}
