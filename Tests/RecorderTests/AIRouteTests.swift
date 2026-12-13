@testable import Assist
import XCTest

final class AIRouteTests: XCTestCase {
    private func fresh() -> UserDefaults { UserDefaults(suiteName: "ai-route-" + UUID().uuidString)! }

    func testCarriesOldPick() {
        let d = fresh()
        XCTAssertNil(AIRoute.pickedDefault(d))
        d.set("chatgpt", forKey: "cleanUpWith")
        XCTAssertEqual(AIRoute.pickedDefault(d), .chatgpt)
        d.set("mac", forKey: "cleanUpWith")
        XCTAssertNil(AIRoute.pickedDefault(d), "Apple's AI is never a pick")
        d.set("ollama", forKey: AIRoute.defaultKey)
        XCTAssertEqual(AIRoute.pickedDefault(d), .ollama, "the new key wins")
    }

    func testFeaturePickWins() {
        let d = fresh()
        d.set("plan", forKey: AIRoute.defaultKey)
        d.set("ollama", forKey: AIRoute.engineKey(.fillers))
        XCTAssertEqual(AIRoute.resolve(.fillers, d, connected: [.plan, .ollama]), .use(.ollama))
        XCTAssertEqual(AIRoute.resolve(.cleanUp, d, connected: [.plan, .ollama]), .use(.plan))
        XCTAssertTrue(AIRoute.isChosen(.ollama, d))
        XCTAssertTrue(AIRoute.isChosen(.plan, d))
        XCTAssertFalse(AIRoute.isChosen(.chatgpt, d))
    }

    func testOrderWithNoPick() {
        let d = fresh()
        XCTAssertEqual(AIRoute.resolve(.cleanUp, d, connected: [.ollama, .chatgpt]), .use(.chatgpt))
        XCTAssertEqual(AIRoute.resolve(.cleanUp, d, connected: [.claude, .mac]), .use(.claude), "the key is last in the order")
        XCTAssertEqual(AIRoute.resolve(.cleanUp, d, connected: [.claude, .ollama]), .use(.ollama), "and after Ollama")
        XCTAssertEqual(AIRoute.resolve(.cleanUp, d, connected: [.plan, .chatgpt]), .use(.plan))
        d.set("plan", forKey: AIRoute.defaultKey)
        XCTAssertEqual(AIRoute.resolve(.cleanUp, d, connected: [.chatgpt]), .use(.chatgpt), "a sending pick that is gone falls to another that sends")
    }

    func testOllamaClosedNeverFallsToSending() {
        let d = fresh()
        d.set("ollama", forKey: AIRoute.engineKey(.fillers))
        XCTAssertEqual(AIRoute.resolve(.fillers, d, connected: [.plan]), .notOpen(.ollama))
        let e = fresh()
        e.set("ollama", forKey: AIRoute.defaultKey)
        XCTAssertEqual(AIRoute.resolve(.cleanUp, e, connected: [.plan]), .notOpen(.ollama))
    }

    func testUnknownConnectionsUsePickOnly() {
        let d = fresh()
        XCTAssertEqual(AIRoute.resolve(.cleanUp, d, connected: nil), .use(.mac))
        XCTAssertEqual(AIRoute.resolve(.scripts, d, connected: nil), .needsConnection)
        d.set("plan", forKey: AIRoute.defaultKey)
        XCTAssertEqual(AIRoute.resolve(.cleanUp, d, connected: nil), .use(.plan))
        XCTAssertEqual(AIRoute.resolve(.scripts, d, connected: nil), .use(.plan))
    }

    func testScriptsSkipUnpickedKey() {
        let d = fresh()
        d.set("ollama", forKey: AIRoute.defaultKey)
        XCTAssertEqual(AIRoute.resolve(.scripts, d, connected: [.claude, .ollama]), .needsConnection, "Ollama can't write scripts and the key wasn't picked")
        d.set("claude", forKey: AIRoute.engineKey(.scripts))
        XCTAssertEqual(AIRoute.resolve(.scripts, d, connected: [.claude, .ollama]), .use(.claude))
    }

    func testModelPerFeature() {
        let d = fresh()
        XCTAssertNil(AIRoute.model(.cleanUp, .plan, d))
        d.set("sonnet", forKey: "claudeModel")
        XCTAssertEqual(AIRoute.model(.cleanUp, .plan, d), "sonnet")
        d.set("haiku", forKey: AIRoute.modelKey(.scripts, .plan))
        XCTAssertEqual(AIRoute.model(.scripts, .plan, d), "haiku")
        XCTAssertEqual(AIRoute.model(.cleanUp, .plan, d), "sonnet", "only that feature changes")
        d.set("llama3", forKey: "ollamaModel")
        XCTAssertEqual(AIRoute.model(.fillers, .ollama, d), "llama3")
        XCTAssertNil(AIRoute.model(.fillers, .mac, d))
    }

    func testClaudeKeyRunSendsModel() async throws {
        final class Box: @unchecked Sendable { var models: [String] = [] }
        let box = Box()
        let send: Claude.Send = { request in
            let body = try JSONSerialization.jsonObject(with: request.httpBody ?? Data()) as? [String: Any]
            box.models.append(body?["model"] as? String ?? "")
            throw Trouble("offline")
        }
        for model in ["claude-sonnet-5-5", "nonsense"] {
            _ = try? await Claude.run(key: "k", send: send, model: model)("system", "text", "{}")
        }
        XCTAssertEqual(box.models, ["claude-sonnet-5-5", Claude.chosen], "an unknown model is the one picked before")
    }
}
