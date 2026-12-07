import Editing
import Foundation

/// A model the person has in Ollama, on this Mac.
package enum Ollama {
    static let address = URL(string: "http://localhost:11434/api/")!
    /// Small models lose their place in long text.
    package static let words = 400, characters = 12_000

    private struct Tags: Decodable { struct Model: Decodable { let name: String; let remote_host: String? }; let models: [Model] }
    private struct Reply: Decodable { struct Message: Decodable { let content: String }; let message: Message; let done_reason: String? }

    /// Ones that really run elsewhere are left out, because the text would leave this Mac.
    package static func names(_ data: Data) -> [String] {
        ((try? JSONDecoder().decode(Tags.self, from: data))?.models ?? [])
            .filter { ($0.remote_host ?? "").isEmpty && !$0.name.hasSuffix("cloud") && !$0.name.contains("embed") }.map(\.name)
    }

    /// nil: Ollama isn't open.
    package static func models() async -> [String]? {
        var ask = URLRequest(url: address.appendingPathComponent("tags"))
        ask.timeoutInterval = 5
        return (try? await URLSession.shared.data(for: ask)).map { names($0.0) }
    }

    package static func request(_ model: String, _ system: String, _ text: String, _ schema: String) throws -> URLRequest {
        var out = URLRequest(url: address.appendingPathComponent("chat"))
        out.httpMethod = "POST"
        out.timeoutInterval = 600
        let messages = [["role": "system", "content": system], ["role": "user", "content": text]]
        let options: [String: Any] = ["num_ctx": 16384, "num_predict": 4096, "temperature": 0]
        out.httpBody = try JSONSerialization.data(withJSONObject: ["model": model, "stream": false, "think": false, "messages": messages,
                                                                  "format": JSONSerialization.jsonObject(with: Data(schema.utf8)), "options": options] as [String: Any])
        return out
    }

    package static func answer(_ data: Data, status: Int) throws -> Data {
        if status == 404 { throw Trouble("Ollama doesn't have that model any more. Pick another in the AI settings.") }
        guard status == 200, let reply = try? JSONDecoder().decode(Reply.self, from: data) else { throw Trouble("Ollama couldn't run that model. Try a smaller one.") }
        if reply.done_reason == "length" { throw Trouble("The model got lost. Try again, or pick another in the AI settings.") }
        return Data(reply.message.content.utf8)
    }

    /// With no model picked, the first one.
    package static func run(model: String) -> ClaudeCode.Run {
        { system, text, schema in
            guard let all = await models() else { throw Trouble("Ollama isn't open. Open it and try again.") }
            guard let name = all.contains(model) ? model : all.first else { throw Trouble("Ollama has no models yet. Get one in Ollama first.") }
            do {
                let (data, response) = try await URLSession.shared.data(for: request(name, system, text, schema))
                return try answer(data, status: (response as? HTTPURLResponse)?.statusCode ?? 0)
            } catch let error as URLError {
                if error.code == .cancelled { throw CancellationError() }
                throw Trouble(error.code == .timedOut ? "Ollama took too long. Try a smaller model." : "Ollama stopped. Open it and try again.")
            }
        }
    }
}
