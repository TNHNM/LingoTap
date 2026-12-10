import Foundation
import TranslatorTypeContracts

protocol HTTPTransport: Sendable {
    func data(for request: URLRequest) async throws -> (Data, URLResponse)
}

struct URLSessionHTTPTransport: HTTPTransport {
    func data(for request: URLRequest) async throws -> (Data, URLResponse) {
        try await URLSession.shared.data(for: request)
    }
}

typealias ProviderFactory = (OpenAIConfig, String) -> any TranslationProvider
typealias ModelListFetcher = @MainActor (OpenAIConfig, String) async throws -> [String]

struct OpenAICompatibleProvider: TranslationProvider {
    let id = "openai-compatible"
    let displayName = "OpenAI-Compatible"
    let config: OpenAIConfig
    let apiKey: String
    var transport: any HTTPTransport = URLSessionHTTPTransport()

    static func supportsTemperature(for model: String) -> Bool {
        let normalized = model.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let baseName = normalized.split(separator: "/").last.map(String.init) ?? normalized
        let unsupportedPrefixes = ["deepseek-reasoner", "o1", "o3", "o4", "gpt-5"]
        return !unsupportedPrefixes.contains { baseName.hasPrefix($0) }
    }

    private func normalizedBaseComponents() throws -> URLComponents {
        let base = config.baseURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard var parts = URLComponents(string: base, encodingInvalidCharacters: false),
              ["http", "https"].contains(parts.scheme?.lowercased()),
              let host = parts.host, !host.isEmpty else { throw TranslationError.invalidBaseURL }
        var path = parts.percentEncodedPath
        while path.last == "/" { path.removeLast() }
        parts.percentEncodedPath = path
        return parts
    }

    func completionsEndpoint() throws -> URL {
        var parts = try normalizedBaseComponents()
        var path = parts.percentEncodedPath
        if !path.hasSuffix("/chat/completions") { path += "/chat/completions" }
        parts.percentEncodedPath = path
        guard let url = parts.url else { throw TranslationError.invalidBaseURL }
        return url
    }

    func modelsEndpoint() throws -> URL {
        var parts = try normalizedBaseComponents()
        var path = parts.percentEncodedPath
        let completionsSuffix = "/chat/completions"
        if path.hasSuffix(completionsSuffix) {
            path.removeLast(completionsSuffix.count)
            while path.last == "/" { path.removeLast() }
        }
        if !path.hasSuffix("/models") { path += "/models" }
        parts.percentEncodedPath = path
        guard let url = parts.url else { throw TranslationError.invalidBaseURL }
        return url
    }

    private struct Completion: Decodable {
        struct Choice: Decodable {
            struct Message: Decodable { let content: String? }
            let message: Message
        }
        let choices: [Choice]
    }

    private struct ModelListResponse: Decodable {
        struct ModelItem: Decodable { let id: String }
        let data: [ModelItem]
    }

    private struct ErrorEnvelope: Decodable {
        struct Detail: Decodable { let message: String }
        let error: Detail
    }

    private func performRequest(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await transport.data(for: request)
        try Task.checkCancellation()
        guard let http = response as? HTTPURLResponse else { throw TranslationError.invalidResponse }
        guard (200..<300).contains(http.statusCode) else {
            let envelope = try? JSONDecoder().decode(ErrorEnvelope.self, from: data)
            let message = envelope?.error.message ?? String(decoding: data, as: UTF8.self)
            throw TranslationError.httpError(statusCode: http.statusCode, message: message)
        }
        return data
    }

    private func mapError(_ error: any Error) -> TranslationError {
        if Task.isCancelled || error is CancellationError || (error as? URLError)?.code == .cancelled {
            return .cancelled
        }
        if let error = error as? TranslationError { return error }
        return .networkError(error.localizedDescription)
    }

    func fetchAvailableModels() async throws -> [String] {
        do {
            try Task.checkCancellation()
            var request = URLRequest(url: try modelsEndpoint())
            request.timeoutInterval = max(1, config.timeoutSeconds)
            request.httpMethod = "GET"
            let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            let data = try await performRequest(request)
            guard let decoded = try? JSONDecoder().decode(ModelListResponse.self, from: data) else {
                throw TranslationError.invalidResponse
            }
            var seen = Set<String>()
            var models: [String] = []
            for item in decoded.data {
                var modelID = item.id.trimmingCharacters(in: .whitespacesAndNewlines)
                if modelID.hasPrefix("models/") {
                    modelID.removeFirst("models/".count)
                    modelID = modelID.trimmingCharacters(in: .whitespacesAndNewlines)
                }
                if !modelID.isEmpty, seen.insert(modelID).inserted {
                    models.append(modelID)
                }
            }
            return models.sorted { lhs, rhs in
                let order = lhs.caseInsensitiveCompare(rhs)
                return order == .orderedSame ? lhs < rhs : order == .orderedAscending
            }
        } catch {
            throw mapError(error)
        }
    }

    func translate(text: String, to targetLanguage: TargetLanguage) async throws -> String {
        try await translate(text: text, to: targetLanguage, precedingContext: nil)
    }

    func translate(text: String, to targetLanguage: TargetLanguage, precedingContext: String?) async throws -> String {
        do {
            try Task.checkCancellation()
            var request = URLRequest(url: try completionsEndpoint())
            request.timeoutInterval = max(1, config.timeoutSeconds)
            request.httpMethod = "POST"
            let trimmedKey = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmedKey.isEmpty {
                request.setValue("Bearer \(trimmedKey)", forHTTPHeaderField: "Authorization")
            }
            request.setValue("application/json", forHTTPHeaderField: "Accept")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            let model = config.model.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolvedModel = model.isEmpty ? OpenAIConfig.defaultModel : model
            let instruction: String
            let userMessage: String
            if let context = precedingContext?.trimmingCharacters(in: .whitespacesAndNewlines), !context.isEmpty {
                instruction = """
                    Translate only the text inside <text_to_translate> faithfully and naturally into \(targetLanguage.englishName). \
                    Use <preceding_context> strictly as read-only context to keep terminology, tense, pronouns, and tone consistent. \
                    Never repeat, rewrite, or include <preceding_context> in the output. \
                    Output only the translated text for <text_to_translate>, with no XML tags, quotes, explanations, or markdown wrappers. \
                    Preserve line breaks within <text_to_translate>.
                    """
                userMessage = """
                    <preceding_context>
                    \(context)
                    </preceding_context>
                    <text_to_translate>
                    \(text)
                    </text_to_translate>
                    """
            } else {
                instruction = """
                    Translate faithfully and naturally into \(targetLanguage.englishName). Output only the translated text, \
                    with no quotes, explanations, or markdown wrappers. Preserve line breaks.
                    """
                userMessage = text
            }
            var payload: [String: Any] = [
                "model": resolvedModel,
                "stream": false,
                "messages": [["role": "system", "content": instruction], ["role": "user", "content": userMessage]]
            ]
            if Self.supportsTemperature(for: resolvedModel) {
                payload["temperature"] = 0.2
            }
            request.httpBody = try JSONSerialization.data(withJSONObject: payload)
            let data = try await performRequest(request)
            guard let content = try? JSONDecoder().decode(Completion.self, from: data).choices.first?.message.content,
                  !content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw TranslationError.invalidResponse }
            return content
        } catch {
            throw mapError(error)
        }
    }
}
