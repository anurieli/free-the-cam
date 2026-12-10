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

    func testStartSendsModelAndInput() async throws {
        let fake = Fake(["api.kie.ai/api/v1/jobs/createTask": [(#"{"code":200,"data":{"taskId":"t1"}}"#, 200)]])
        let task = try await KIE.start(prompt: "p", images: [URL(string: "https://f.example/a.png")!], key: "k", send: fake.send)
        XCTAssertEqual(task, "t1")
        let request = try XCTUnwrap(fake.requests.first)
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer k")
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
        XCTAssertEqual(json["model"] as? String, "nano-banana-2-1")
        let input = try XCTUnwrap(json["input"] as? [String: Any])
        XCTAssertEqual(input["prompt"] as? String, "p")
        XCTAssertEqual(input["aspect_ratio"] as? String, "16:9")
        XCTAssertEqual(input["resolution"] as? String, "4K")
        XCTAssertEqual(input["output_format"] as? String, "png")
        XCTAssertEqual(input["image_input"] as? [String], ["https://f.example/a.png"])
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
            do { _ = try await KIE.start(prompt: "p", images: [], key: "k", send: fake.send); XCTFail("start \(code)") } catch { XCTAssertEqual(error as? KIE.Problem, problem) }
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

    func testSuccessWithoutURLs() async {
        for result in [#"{"resultUrls":[]}"#, "not json"] {
            let fake = Fake([Self.info: [Self.state("success", result: result)]])
            do {
                _ = try await KIE.wait(task: "t1", key: "k", send: fake.send, sleep: Self.noSleep)
                XCTFail("should fail")
            } catch { XCTAssertEqual(error as? KIE.Problem, .unreadable) }
        }
    }

    func testWordsDefaultAndAgain() {
        let plain = KIE.words("", again: false)
        XCTAssertTrue(plain.contains("The room: a spacious modern home office with a large dark walnut desk, a bookshelf and a plant"))
        XCTAssertTrue(plain.contains("pixel for pixel"))
        XCTAssertFalse(plain.contains("The second image"))
        let asked = KIE.words("a loft with brick walls", again: true)
        XCTAssertTrue(asked.contains("The room: a loft with brick walls"))
        XCTAssertTrue(asked.contains("The second image shows this same room: keep it the same room, same furniture and walls."))
        XCTAssertFalse(plain.contains("\u{2014}") || asked.contains("\u{2014}"))
    }

    func testProblemWords() {
        XCTAssertEqual(KIE.Problem.failed("x").errorDescription, "KIE couldn't make it: x")
        XCTAssertEqual(KIE.Problem.timedOut.errorDescription, "KIE took more than 5 minutes.")
    }
}
