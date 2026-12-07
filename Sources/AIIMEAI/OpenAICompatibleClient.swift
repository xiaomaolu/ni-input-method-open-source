import Foundation
import OSLog

public struct AIServiceConfiguration: Sendable, Equatable {
    public let endpoint: String
    public let model: String
    public let apiKey: String
    public let requiresAPIKey: Bool
    public let provider: AIServiceProvider?

    public init(
        endpoint: String,
        model: String,
        apiKey: String,
        requiresAPIKey: Bool = true,
        provider: AIServiceProvider? = nil
    ) {
        self.endpoint = endpoint
        self.model = model
        self.apiKey = apiKey
        self.requiresAPIKey = requiresAPIKey
        self.provider = provider
    }

    public var apiStyle: AIServiceAPIStyle {
        provider?.apiStyle ?? .openAIChatCompletions
    }

    public func validatedEndpointURL() throws -> URL {
        let value = endpoint.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            var components = URLComponents(string: value),
            let scheme = components.scheme?.lowercased(),
            ["http", "https"].contains(scheme),
            components.host?.isEmpty == false
        else {
            throw AIClientError.invalidEndpoint
        }

        if scheme == "http" {
            let host = components.host?.lowercased() ?? ""
            let isLoopback = host == "localhost"
                || host == "localhost."
                || host == "127.0.0.1"
                || host == "::1"
            guard isLoopback else {
                throw AIClientError.insecureEndpoint
            }
        }

        if provider == .niLocal,
           !(scheme == "http" && components.host == "127.0.0.1") {
            throw AIClientError.invalidEndpoint
        }

        var path = components.path
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        switch apiStyle {
        case .openAIChatCompletions:
            if path.isEmpty || path == "/" {
                path = "/v1/chat/completions"
            } else if path.hasSuffix("/v1") {
                path += "/chat/completions"
            }
        case .anthropicMessages:
            if path.isEmpty || path == "/" {
                path = "/v1/messages"
            } else if path.hasSuffix("/v1") {
                path += "/messages"
            }
        }
        components.path = path

        guard let url = components.url else {
            throw AIClientError.invalidEndpoint
        }
        return url
    }

    public func validatedModelsEndpointURL() throws -> URL {
        let chatURL = try validatedEndpointURL()
        guard var components = URLComponents(
            url: chatURL,
            resolvingAgainstBaseURL: false
        ) else {
            throw AIClientError.invalidEndpoint
        }

        if provider == .ollama {
            components.path = "/api/tags"
            components.query = nil
        } else {
            var path = components.path
            if path.hasSuffix("/chat/completions") {
                path.removeLast("/chat/completions".count)
            } else if path.hasSuffix("/messages") {
                path.removeLast("/messages".count)
            }
            if !path.hasSuffix("/models") {
                path += "/models"
            }
            components.path = path
        }

        guard let url = components.url else {
            throw AIClientError.invalidEndpoint
        }
        return url
    }

    public func validate() throws {
        _ = try validatedEndpointURL()
        guard !model.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AIClientError.missingModel
        }
        if requiresAPIKey,
            apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        {
            throw AIClientError.missingAPIKey
        }
    }
}

public enum AIChatRequestPurpose: String, Sendable {
    case standard
    case candidate
    case translation
    case connectionTest
}

public struct AIChatMessage: Codable, Sendable, Equatable {
    public let role: String
    public let content: String

    public init(role: String, content: String) {
        self.role = role
        self.content = content
    }
}

public enum AIClientError: LocalizedError, Equatable {
    case invalidEndpoint
    case insecureEndpoint
    case missingModel
    case missingAPIKey
    case invalidHTTPResponse
    case httpStatus(Int, String)
    case invalidResponse
    case emptyResponse
    case emptySuggestions
    case emptyTranslations
    case emptyModels
    case streamingFailure(String)
    case outputTruncated
    case incompleteStream
    case unsupportedTranslationDirection

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            "接口地址无效；请填写 http/https 地址"
        case .insecureEndpoint:
            "远程接口必须使用 HTTPS；HTTP 仅允许本机 localhost"
        case .missingModel:
            "请先填写模型名称"
        case .missingAPIKey:
            "请先填写 API Key"
        case .invalidHTTPResponse:
            "接口没有返回有效的 HTTP 响应"
        case let .httpStatus(status, message):
            message.isEmpty
                ? "接口请求失败（HTTP \(status)）"
                : "接口请求失败（HTTP \(status)）：\(message)"
        case .invalidResponse:
            "接口响应格式与所选平台不匹配"
        case .emptyResponse:
            "模型返回了空内容"
        case .emptySuggestions:
            "模型没有返回可用的中文候选"
        case .emptyTranslations:
            "模型没有返回可用的翻译"
        case .emptyModels:
            "服务没有返回可用的模型列表"
        case let .streamingFailure(message):
            message.isEmpty ? "流式响应无效" : "流式响应失败：\(message)"
        case .outputTruncated:
            "译文未完整生成，请重试"
        case .incompleteStream:
            "响应中断，请重试"
        case .unsupportedTranslationDirection:
            "OPUS-MT 当前支持中文译成英文，请选择其他模型进行英译中"
        }
    }
}

public final class OpenAICompatibleClient: @unchecked Sendable {
    private static let logger = Logger(
        subsystem: "com.bluuemp.inputmethod.aiime",
        category: "AINetwork"
    )

    private let configuration: AIServiceConfiguration
    private let session: URLSession
    private let timeout: TimeInterval

    public init(
        configuration: AIServiceConfiguration,
        session: URLSession = .shared,
        timeout: TimeInterval = 20
    ) {
        self.configuration = configuration
        self.session = session
        self.timeout = timeout
    }

    public func makeRequest(
        messages: [AIChatMessage],
        streaming: Bool = false,
        purpose: AIChatRequestPurpose = .standard
    ) throws -> URLRequest {
        try configuration.validate()
        let endpointURL = try configuration.validatedEndpointURL()
        let tuning = requestTuning(for: purpose, messages: messages)

        var request = URLRequest(url: endpointURL)
        request.httpMethod = "POST"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(
            streaming ? "text/event-stream" : "application/json",
            forHTTPHeaderField: "Accept"
        )
        let apiKey = configuration.apiKey.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let model = configuration.model.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        switch configuration.apiStyle {
        case .openAIChatCompletions:
            if configuration.provider == .niLocal, model == OpusTranslationPolicy.modelID {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                request.httpBody = try OpusTranslationPolicy.requestBody(messages: messages, purpose: purpose, streaming: streaming)
                return request
            }
            if configuration.provider == .niLocal, model == PlamoTranslationPolicy.modelID {
                request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
                request.httpBody = try PlamoTranslationPolicy.requestBody(messages: messages, purpose: purpose, streaming: streaming)
                return request
            }
            let payload = ChatCompletionRequest(
                model: model,
                messages: configuration.provider == .niLocal
                    ? LocalModelRequestPolicy.messages(messages, purpose: purpose, model: model) : messages,
                stream: streaming ? true : nil,
                maxTokens: tuning.maxTokens,
                temperature: tuning.temperature,
                responseFormat: tuning.usesJSONResponse
                    ? ChatResponseFormat(type: "json_object")
                    : nil,
                thinking: tuning.disablesThinking
                    ? ChatThinkingControl(type: "disabled")
                    : nil
            )
            if !apiKey.isEmpty {
                request.setValue(
                    "Bearer \(apiKey)",
                    forHTTPHeaderField: "Authorization"
                )
            }
            request.httpBody = try JSONEncoder().encode(payload)
            if configuration.provider == .niLocal, purpose == .candidate,
               var object = try JSONSerialization.jsonObject(with: request.httpBody!) as? [String: Any] {
                object.removeValue(forKey: "response_format")
                object["grammar"] = LocalModelRequestPolicy.candidateGrammar(messages: messages)
                request.httpBody = try JSONSerialization.data(withJSONObject: object)
            }
        case .anthropicMessages:
            let system = messages
                .filter { $0.role == "system" }
                .map(\.content)
                .joined(separator: "\n\n")
            let payload = AnthropicMessagesRequest(
                model: model,
                system: system.isEmpty ? nil : system,
                messages: messages.filter { $0.role != "system" },
                stream: streaming ? true : nil,
                maxTokens: tuning.maxTokens ?? 512,
                temperature: tuning.temperature
            )
            if !apiKey.isEmpty {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            }
            request.setValue(
                "2023-06-01",
                forHTTPHeaderField: "anthropic-version"
            )
            request.httpBody = try JSONEncoder().encode(payload)
        }
        return request
    }

    public func makeModelsRequest() throws -> URLRequest {
        let apiKey = configuration.apiKey.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        if configuration.requiresAPIKey, apiKey.isEmpty {
            throw AIClientError.missingAPIKey
        }

        var request = URLRequest(
            url: try configuration.validatedModelsEndpointURL()
        )
        request.httpMethod = "GET"
        request.timeoutInterval = timeout
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        switch configuration.apiStyle {
        case .openAIChatCompletions:
            if !apiKey.isEmpty {
                request.setValue(
                    "Bearer \(apiKey)",
                    forHTTPHeaderField: "Authorization"
                )
            }
        case .anthropicMessages:
            if !apiKey.isEmpty {
                request.setValue(apiKey, forHTTPHeaderField: "x-api-key")
            }
            request.setValue(
                "2023-06-01",
                forHTTPHeaderField: "anthropic-version"
            )
        }
        return request
    }

    public func listModels() async throws -> [String] {
        let request = try makeModelsRequest()
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIClientError.invalidHTTPResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let message = OpenAICompatibleResponseParser.errorMessage(from: data)
            throw AIClientError.httpStatus(httpResponse.statusCode, message)
        }
        let models = try AIModelListResponseParser.modelIdentifiers(from: data)
        guard !models.isEmpty else { throw AIClientError.emptyModels }
        return models
    }

    public func complete(
        messages: [AIChatMessage],
        purpose: AIChatRequestPurpose = .standard,
        requestIdentifier: UUID = UUID()
    ) async throws -> String {
        let startedAt = Date()
        let request = try makeRequest(messages: messages, purpose: purpose)
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIClientError.invalidHTTPResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let message = OpenAICompatibleResponseParser.errorMessage(from: data)
            throw AIClientError.httpStatus(httpResponse.statusCode, message)
        }
        let result = try responseContent(from: data)
        Self.logger.notice(
            "AI request completed request=\(requestIdentifier.uuidString, privacy: .public) purpose=\(purpose.rawValue, privacy: .public) provider=\(self.providerName, privacy: .public) streaming=false totalMs=\(Int(Date().timeIntervalSince(startedAt) * 1_000)) outputCharacters=\(result.count)"
        )
        return result
    }

    /// Opens the endpoint's HTTP/TLS connection without sending user text or
    /// consuming a model request. URLSession.shared can then reuse the warm
    /// connection when translation input begins shortly afterwards.
    public func prewarmConnection() async {
        guard let endpointURL = try? configuration.validatedEndpointURL() else {
            return
        }
        await AIEndpointPrewarmer.shared.prewarm(
            endpointURL,
            session: session
        )
    }

    /// Streams OpenAI-compatible Chat Completions SSE responses. The callback
    /// receives the complete text accumulated so far rather than an isolated
    /// token, which keeps marked-text consumers idempotent.
    public func stream(
        messages: [AIChatMessage],
        purpose: AIChatRequestPurpose = .standard,
        requestIdentifier: UUID = UUID(),
        onPartialContent: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let startedAt = Date()
        let request = try makeRequest(
            messages: messages,
            streaming: true,
            purpose: purpose
        )
        let (bytes, response) = try await session.bytes(for: request)
        let responseHeaderMilliseconds = Int(
            Date().timeIntervalSince(startedAt) * 1_000
        )
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIClientError.invalidHTTPResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            var errorData = Data()
            for try await byte in bytes {
                guard errorData.count < 64 * 1_024 else { break }
                errorData.append(byte)
            }
            let message = OpenAICompatibleResponseParser.errorMessage(
                from: errorData
            )
            throw AIClientError.httpStatus(httpResponse.statusCode, message)
        }

        var accumulated = ""
        var nonEventBody = Data()
        var lastEmittedCount = 0
        var lastEmissionTime = Date.distantPast
        var firstContentMilliseconds: Int?
        var receivedEvent = false
        var completedStream = false
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let payload: String
            let normalizedLine = line.trimmingCharacters(
                in: CharacterSet(charactersIn: "\u{feff}")
            )
            if normalizedLine.hasPrefix("data:") {
                receivedEvent = true
                payload = String(normalizedLine.dropFirst(5)).trimmingCharacters(
                    in: .whitespaces
                )
                if payload == "[DONE]" { completedStream = true; break }
                guard !payload.isEmpty else { continue }
            } else {
                payload = normalizedLine.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                guard !payload.isEmpty else { continue }
                guard
                    !payload.hasPrefix(":"),
                    !payload.hasPrefix("event:"),
                    !payload.hasPrefix("id:"),
                    !payload.hasPrefix("retry:")
                else {
                    continue
                }
                nonEventBody.append(contentsOf: payload.utf8)
            }

            guard let data = payload.data(using: .utf8) else { continue }
            try AIResponseCompletionPolicy.validate(data)
            completedStream = completedStream || AIResponseCompletionPolicy.isTerminal(data)
            if let delta = try streamContentDelta(from: data), !delta.isEmpty {
                if firstContentMilliseconds == nil {
                    let elapsed = Int(Date().timeIntervalSince(startedAt) * 1_000)
                    firstContentMilliseconds = elapsed
                    Self.logger.notice(
                        "AI first content request=\(requestIdentifier.uuidString, privacy: .public) purpose=\(purpose.rawValue, privacy: .public) provider=\(self.providerName, privacy: .public) responseHeadersMs=\(responseHeaderMilliseconds) firstContentMs=\(elapsed)"
                    )
                }
                accumulated.append(delta)
                let now = Date()
                let elapsed = now.timeIntervalSince(lastEmissionTime)
                let pendingCount = accumulated.count - lastEmittedCount
                let atSemanticBoundary = delta.last?.isWhitespace == true
                    || delta.last?.isPunctuation == true
                let shouldEmit = lastEmittedCount == 0
                    || pendingCount >= 12
                    || elapsed >= 0.024
                    || (atSemanticBoundary && elapsed >= 0.012)
                if shouldEmit {
                    await onPartialContent(accumulated)
                    lastEmittedCount = accumulated.count
                    lastEmissionTime = now
                }
            }
        }

        if receivedEvent, !completedStream { throw AIClientError.incompleteStream }
        if accumulated.isEmpty, !nonEventBody.isEmpty {
            accumulated = try responseContent(from: nonEventBody)
        }
        let result = accumulated.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !result.isEmpty else { throw AIClientError.emptyResponse }
        if lastEmittedCount != accumulated.count {
            await onPartialContent(accumulated)
        }
        Self.logger.notice(
            "AI request completed request=\(requestIdentifier.uuidString, privacy: .public) purpose=\(purpose.rawValue, privacy: .public) provider=\(self.providerName, privacy: .public) streaming=true responseHeadersMs=\(responseHeaderMilliseconds) firstContentMs=\(firstContentMilliseconds ?? -1) totalMs=\(Int(Date().timeIntervalSince(startedAt) * 1_000)) outputCharacters=\(result.count)"
        )
        return result
    }

    public func testConnection() async throws -> String {
        try await complete(
            messages: [
                AIChatMessage(
                    role: "system",
                    content: "You are an API connection test. Reply with only OK."
                ),
                AIChatMessage(role: "user", content: "Reply with exactly OK."),
            ],
            purpose: .connectionTest
        )
    }

    private var providerName: String {
        configuration.provider?.rawValue ?? "compatible"
    }

    private func responseContent(from data: Data) throws -> String {
        try AIResponseCompletionPolicy.validate(data)
        return switch configuration.apiStyle {
        case .openAIChatCompletions:
            try OpenAICompatibleResponseParser.content(from: data)
        case .anthropicMessages:
            try AnthropicMessagesResponseParser.content(from: data)
        }
    }

    private func streamContentDelta(from data: Data) throws -> String? {
        switch configuration.apiStyle {
        case .openAIChatCompletions:
            try OpenAICompatibleStreamParser.contentDelta(from: data)
        case .anthropicMessages:
            try AnthropicMessagesResponseParser.contentDelta(from: data)
        }
    }

    private func requestTuning(
        for purpose: AIChatRequestPurpose,
        messages: [AIChatMessage]
    ) -> AIChatRequestTuning {
        if configuration.provider == .niLocal {
            switch purpose {
            case .candidate:
                return AIChatRequestTuning(maxTokens: AICandidateOutputBudget(messages: messages).maximumTokens, temperature: 0, usesJSONResponse: true)
            case .translation:
                return AIChatRequestTuning(maxTokens: AITranslationOutputBudget.maximumTokens(messages: messages, local: true), temperature: 0)
            case .connectionTest:
                return AIChatRequestTuning(maxTokens: 8, temperature: 0.1)
            case .standard:
                return AIChatRequestTuning(maxTokens: 256, temperature: 0.2)
            }
        }
        let disablesThinking = configuration.provider == .deepSeek
            && purpose != .standard
        switch purpose {
        case .standard:
            return AIChatRequestTuning()
        case .candidate:
            return AIChatRequestTuning(
                maxTokens: AICandidateOutputBudget(messages: messages).maximumTokens,
                temperature: 0,
                usesJSONResponse: configuration.provider == .deepSeek,
                disablesThinking: disablesThinking
            )
        case .translation:
            return AIChatRequestTuning(
                maxTokens: AITranslationOutputBudget.maximumTokens(messages: messages, local: false),
                temperature: 0.1,
                disablesThinking: disablesThinking
            )
        case .connectionTest:
            return AIChatRequestTuning(
                maxTokens: 8,
                temperature: 0,
                disablesThinking: disablesThinking
            )
        }
    }
}

enum AIModelListResponseParser {
    static func modelIdentifiers(from data: Data) throws -> [String] {
        guard
            let object = try JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else {
            throw AIClientError.invalidResponse
        }

        var rawIdentifiers: [String] = []
        if let values = object["data"] as? [[String: Any]] {
            rawIdentifiers.append(contentsOf: values.compactMap {
                $0["id"] as? String
            })
        }
        if let values = object["models"] as? [[String: Any]] {
            rawIdentifiers.append(contentsOf: values.compactMap {
                ($0["id"] as? String)
                    ?? ($0["model"] as? String)
                    ?? ($0["name"] as? String)
            })
        }
        if let values = object["models"] as? [String] {
            rawIdentifiers.append(contentsOf: values)
        }

        var seen = Set<String>()
        return Array(rawIdentifiers.compactMap { rawValue -> String? in
            let identifier = rawValue.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard
                !identifier.isEmpty,
                identifier.count <= 256,
                seen.insert(identifier).inserted
            else {
                return nil
            }
            return identifier
        }.prefix(500))
    }
}

private actor AIEndpointPrewarmer {
    static let shared = AIEndpointPrewarmer()

    private var warmedOrigins = Set<String>()
    private var warmingOrigins = Set<String>()

    func prewarm(_ endpointURL: URL, session: URLSession) async {
        guard var components = URLComponents(
            url: endpointURL,
            resolvingAgainstBaseURL: false
        ) else {
            return
        }
        components.path = "/"
        components.query = nil
        components.fragment = nil
        guard let originURL = components.url else { return }
        let origin = originURL.absoluteString
        guard
            !warmedOrigins.contains(origin),
            warmingOrigins.insert(origin).inserted
        else {
            return
        }
        defer { warmingOrigins.remove(origin) }

        var request = URLRequest(url: originURL)
        request.httpMethod = "HEAD"
        request.timeoutInterval = 3
        request.cachePolicy = .reloadIgnoringLocalCacheData
        do {
            _ = try await session.data(for: request)
            warmedOrigins.insert(origin)
        } catch {
            return
        }
    }
}

public enum AnthropicMessagesResponseParser {
    public static func content(from data: Data) throws -> String {
        guard
            let root = try JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else {
            throw AIClientError.invalidResponse
        }
        let errorMessage = OpenAICompatibleResponseParser.errorMessage(from: data)
        if !errorMessage.isEmpty {
            throw AIClientError.httpStatus(0, errorMessage)
        }
        guard let blocks = root["content"] as? [[String: Any]] else {
            throw AIClientError.invalidResponse
        }
        let value = blocks.compactMap { block -> String? in
            guard block["type"] as? String == "text" else { return nil }
            return block["text"] as? String
        }.joined()
        let normalized = value.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !normalized.isEmpty else {
            throw AIClientError.emptyResponse
        }
        return normalized
    }

    public static func contentDelta(from data: Data) throws -> String? {
        guard
            let root = try JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else {
            throw AIClientError.invalidResponse
        }
        let errorMessage = OpenAICompatibleResponseParser.errorMessage(from: data)
        if !errorMessage.isEmpty {
            throw AIClientError.streamingFailure(errorMessage)
        }
        if
            root["type"] as? String == "content_block_delta",
            let delta = root["delta"] as? [String: Any],
            delta["type"] as? String == "text_delta"
        {
            return delta["text"] as? String
        }
        if
            root["type"] as? String == "content_block_start",
            let block = root["content_block"] as? [String: Any],
            block["type"] as? String == "text"
        {
            return block["text"] as? String
        }
        if root["content"] != nil {
            return try content(from: data)
        }
        return nil
    }
}

public enum OpenAICompatibleResponseParser {
    public static func content(from data: Data) throws -> String {
        guard
            let root = try JSONSerialization.jsonObject(with: data)
                as? [String: Any],
            let choices = root["choices"] as? [[String: Any]],
            let choice = choices.first
        else {
            throw AIClientError.invalidResponse
        }

        let content: String?
        if let message = choice["message"] as? [String: Any] {
            content = messageContent(message["content"])
        } else {
            content = choice["text"] as? String
        }

        let normalized = content?.trimmingCharacters(
            in: .whitespacesAndNewlines
        ) ?? ""
        guard !normalized.isEmpty else {
            throw AIClientError.emptyResponse
        }
        return normalized
    }

    public static func errorMessage(from data: Data) -> String {
        guard
            let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else {
            return ""
        }
        if
            let error = root["error"] as? [String: Any],
            let message = error["message"] as? String
        {
            return sanitizedErrorMessage(message)
        }
        if let message = root["message"] as? String {
            return sanitizedErrorMessage(message)
        }
        return ""
    }

    static func messageContent(_ value: Any?) -> String? {
        if let value = value as? String {
            return value
        }
        guard let parts = value as? [[String: Any]] else {
            return nil
        }
        let text = parts.compactMap { part -> String? in
            if let value = part["text"] as? String {
                return value
            }
            if
                let text = part["text"] as? [String: Any],
                let value = text["value"] as? String
            {
                return value
            }
            return nil
        }.joined()
        return text.isEmpty ? nil : text
    }

    private static func sanitizedErrorMessage(_ value: String) -> String {
        let singleLine = value
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return String(singleLine.prefix(240))
    }
}

public enum OpenAICompatibleStreamParser {
    public static func contentDelta(from data: Data) throws -> String? {
        guard
            let root = try JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        else {
            throw AIClientError.invalidResponse
        }
        let message = OpenAICompatibleResponseParser.errorMessage(from: data)
        if !message.isEmpty {
            throw AIClientError.streamingFailure(message)
        }
        guard
            let choices = root["choices"] as? [[String: Any]],
            let choice = choices.first
        else {
            return nil
        }

        if let delta = choice["delta"] as? [String: Any] {
            return OpenAICompatibleResponseParser.messageContent(
                delta["content"]
            )
        }
        if let message = choice["message"] as? [String: Any] {
            return OpenAICompatibleResponseParser.messageContent(
                message["content"]
            )
        }
        return choice["text"] as? String
    }
}

public enum AICandidateGenerator {
    public static func messages(
        pinyin: String,
        localCandidates: [String],
        suggestionCount: Int
    ) -> [AIChatMessage] {
        messages(
            context: AICandidateRequestContext(
                pinyin: pinyin,
                localCandidates: localCandidates,
                allowedFuzzyPairs: [
                    "z/zh", "c/ch", "s/sh", "n/l", "f/h",
                    "an/ang", "en/eng", "in/ing",
                ],
                allowsInitialAbbreviation: true
            ),
            suggestionCount: suggestionCount
        )
    }

    public static func messages(
        context: AICandidateRequestContext,
        suggestionCount: Int,
        phraseHints: [String: [String]] = [:]
    ) -> [AIChatMessage] {
        let count = min(max(suggestionCount, 1), 9)
        let segments = context.pinyin
            .split(whereSeparator: { $0 == " " || $0 == "'" })
            .map(String.init)
        var payload: [String: Any] = [
            "task": "infer_intended_simplified_chinese",
            "pinyin": String(context.pinyin.prefix(120)),
            "pinyin_segments": Array(segments.prefix(24)),
            "local_candidates": Array(context.localCandidates.prefix(9)),
            "suggestion_count": count,
            "allowed_fuzzy_pairs": Array(context.allowedFuzzyPairs.prefix(16)),
            "allow_initial_abbreviation": context.allowsInitialAbbreviation,
            "require_full_syllable_coverage": segments.count > 1,
            "entity_domains": [
                "places", "brands", "people", "plants", "animals",
                "foods", "medicines", "organizations", "technology",
            ],
            "avoid_unrequested_continuation": true,
        ]
        if !phraseHints.isEmpty { payload["phrase_hints"] = phraseHints }
        if let previousText = context.previousText, !previousText.isEmpty {
            payload["previous_text"] = String(previousText.suffix(40))
        }
        if !context.feedback.preferredCandidates.isEmpty {
            payload["previously_selected"] = Array(
                context.feedback.preferredCandidates.prefix(4)
            )
        }
        if !context.feedback.rejectedCandidates.isEmpty {
            payload["previously_rejected"] = Array(
                context.feedback.rejectedCandidates.prefix(4)
            )
        }
        let payloadData = try? JSONSerialization.data(
            withJSONObject: payload,
            options: [.sortedKeys]
        )
        let payloadText = payloadData.flatMap {
            String(data: $0, encoding: .utf8)
        } ?? "{}"

        return [
            AIChatMessage(
                role: "system",
                content: """
                你是中文拼音输入法的意图候选器，只预测当前要上屏的简体中文，不续写。\
                pinyin_segments 决定发音和大致字数；previous_text 只提供光标前的短语境。\
                local_candidates 只是可能包含同音误判、截断或逐字拼凑的线索，不是标准答案。先独立检查常用词、固定搭配和稳定实体；实体范围包括地名、商场/品牌/产品/人名，以及植物、动物、食品、药品、组织和技术名称。低频但确定的完整词优先于高频字的生硬组合。\
                第一个结果必须是你判断的最优结果。若存在同样自然、且更符合语境的不同候选，可优先给出；但 local_candidates 第一项已经是稳定常用词时，必须直接重复确认它，绝不能为了显得不同而生造同音词。\
                require_full_syllable_coverage 为 true 时，必须覆盖每个 pinyin_segments，通常每个完整音节对应一个汉字；不得漏掉尾部音节、只返回前缀或为了避开第一候选而缩短词语。\
                只允许 allowed_fuzzy_pairs 中的一处模糊音；allow_initial_abbreviation 为 true 时才允许 xz→现在等常用简拼。\
                previously_selected 是强偏好，previously_rejected 是负反馈，但语境优先。\
                禁止寒暄、解释、续句、添字或输出拼音。\
                校准：luo bo + [萝卜,罗,落]→萝卜；wan xiang cheng + [万象成,玩想成]→万象城；san wei kui + [三位亏,三位,三维]→散尾葵；hui xi niu + [会犀牛,会,回]→灰犀牛；fu di mo→伏地魔；ying wei da→因为大；wei shen m→为什么。\
                生成 suggestion_count 个候选；当数量大于 1 且有合理选项时，至少一个不同于 local_candidates 第一项。数量为 1 时只返回最优结果，不为凑差异而改词。如实给出 0...1 的 confidence。kind 只能是 context、entity、local、fuzzy、literal。每个候选最后给出 gloss：单词给一项简短英文释义，词组或句子完整翻译，保留人名、动作、否定和时间，不省略原意，不写词典元数据或多个备选，不确定时留空。\
                按 text、confidence、kind、gloss 的顺序输出 JSON：{\"suggestions\":[{\"text\":\"候选1\",\"confidence\":0.95,\"kind\":\"context\",\"gloss\":\"complete translation\"}]}。\
                不要解释，不要 Markdown，不要返回拼音本身。
                """
            ),
            AIChatMessage(role: "user", content: payloadText),
        ]
    }

    public static func suggestions(
        from response: String,
        limit: Int
    ) throws -> [String] {
        let result = parsedSuggestions(from: response, limit: limit)
            .map(\.text)
        guard !result.isEmpty else {
            throw AIClientError.emptySuggestions
        }
        return result
    }

    public static func rankedSuggestions(
        from response: String,
        context: AICandidateRequestContext,
        excluding excludedCandidates: [String] = [],
        limit: Int
    ) throws -> [String] {
        try rankedCandidateSuggestions(
            from: response,
            context: context,
            excluding: excludedCandidates,
            limit: limit
        ).map(\.text)
    }

    public static func rankedCandidateSuggestions(
        from response: String,
        context: AICandidateRequestContext,
        excluding excludedCandidates: [String] = [],
        limit: Int
    ) throws -> [AICandidateSuggestion] {
        let parsed = parsedSuggestions(from: response, limit: 9)
        if parsed.isEmpty {
            let looksStructured = response.contains("{") || response.contains("[")
            let normalized = response.replacingOccurrences(of: "```json", with: "")
                .replacingOccurrences(of: "```", with: "").trimmingCharacters(in: .whitespacesAndNewlines)
            if looksStructured, (try? JSONSerialization.jsonObject(with: Data(normalized.utf8))) == nil {
                throw AICandidateResponseError.malformedJSON
            }
            throw AICandidateResponseError.noCandidate
        }
        let ranked = AICandidateRankingPolicy.rankedSuggestions(
            parsed,
            for: context,
            excluding: excludedCandidates,
            limit: min(max(limit, 1), 9)
        )
        guard !ranked.isEmpty else {
            let syllables = context.pinyin.split { $0.isWhitespace || $0 == "'" }.count
            if syllables > 1, parsed.allSatisfy({ $0.text.unicodeScalars.filter(isHan).count < syllables }) {
                throw AICandidateResponseError.incompleteSyllables
            }
            throw AICandidateResponseError.rejectedByPolicy
        }
        return ranked
    }

    /// Extracts only fully closed `text` strings from an incomplete streamed
    /// JSON response. Structural JSON may still be unfinished, so this never
    /// attempts to display a half token. The normal ranking policy remains the
    /// final gate before a preview can enter the AI candidate slot.
    public static func streamableRankedSuggestions(
        from partialResponse: String,
        context: AICandidateRequestContext,
        excluding excludedCandidates: [String] = [],
        limit: Int
    ) -> [String] {
        let pattern = #"\"text\"\s*:\s*(\"(?:\\.|[^\"\\])*\")"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let source = partialResponse as NSString
        let range = NSRange(location: 0, length: source.length)
        let suggestions = expression.matches(in: partialResponse, range: range)
            .compactMap { match -> AICandidateSuggestion? in
                guard match.numberOfRanges > 1 else { return nil }
                let literal = source.substring(with: match.range(at: 1))
                guard
                    let data = "{\"value\":\(literal)}".data(using: .utf8),
                    let object = try? JSONSerialization.jsonObject(with: data)
                        as? [String: Any],
                    let text = object["value"] as? String
                else {
                    return nil
                }
                return AICandidateSuggestion(text: text, confidence: 0.5)
            }
        return AICandidateRankingPolicy.rank(
            suggestions,
            for: context,
            excluding: excludedCandidates,
            limit: limit
        )
    }

    /// Extracts fully closed candidate objects as soon as both the Chinese
    /// text and its gloss have streamed in. This lets the candidate row and
    /// translation appear together without waiting for the outer JSON object
    /// or the SSE stream to finish.
    public static func streamableRankedCandidateSuggestions(
        from partialResponse: String,
        context: AICandidateRequestContext,
        excluding excludedCandidates: [String] = [],
        limit: Int
    ) -> [AICandidateSuggestion] {
        let pattern = #"\{[^{}]*\"text\"\s*:\s*\"(?:\\.|[^\"\\])*\"[^{}]*\"gloss\"\s*:\s*\"(?:\\.|[^\"\\])*\"[^{}]*\}"#
        guard let expression = try? NSRegularExpression(pattern: pattern) else {
            return []
        }
        let source = partialResponse as NSString
        let range = NSRange(location: 0, length: source.length)
        let suggestions = expression.matches(in: partialResponse, range: range)
            .compactMap { match -> AICandidateSuggestion? in
                let objectText = source.substring(with: match.range)
                guard
                    let data = objectText.data(using: .utf8),
                    let object = try? JSONSerialization.jsonObject(with: data)
                        as? [String: Any],
                    let text = object["text"] as? String,
                    let rawGloss = object["gloss"] as? String
                else {
                    return nil
                }
                let gloss = rawGloss.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                guard !gloss.isEmpty else { return nil }
                return AICandidateSuggestion(
                    text: text,
                    confidence: (object["confidence"] as? NSNumber)?
                        .doubleValue ?? 0.5,
                    kind: object["kind"] as? String,
                    gloss: CandidateTranslationContent.complete(gloss, source: text)
                )
            }
        return AICandidateRankingPolicy.rankedSuggestions(
            suggestions,
            for: context,
            excluding: excludedCandidates,
            limit: limit
        )
    }

    private static func parsedSuggestions(
        from response: String,
        limit: Int
    ) -> [AICandidateSuggestion] {
        let maximum = min(max(limit, 1), 9)
        let normalized = response
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```JSON", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var values: [AICandidateSuggestion] = []
        if
            let start = normalized.firstIndex(of: "{"),
            let end = normalized.lastIndex(of: "}"),
            start <= end,
            let data = String(normalized[start...end]).data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        {
            let rawValues = (object["suggestions"] ?? object["candidates"])
            if let strings = rawValues as? [String] {
                values = strings.map {
                    AICandidateSuggestion(text: $0, confidence: 0.5)
                }
            } else if let objects = rawValues as? [[String: Any]] {
                values = objects.compactMap { object in
                    guard let text = object["text"] as? String else {
                        return nil
                    }
                    let confidence = (object["confidence"] as? NSNumber)?
                        .doubleValue ?? 0.5
                    return AICandidateSuggestion(
                        text: text,
                        confidence: confidence,
                        kind: object["kind"] as? String,
                        gloss: object["gloss"] as? String
                    )
                }
            }
        }

        if values.isEmpty, !normalized.contains("{"), !normalized.contains("[") {
            values = AIStringListParser.values(
                from: response,
                keys: ["suggestions", "candidates"],
                limit: maximum,
                maximumLength: 80,
                requiresCJK: true
            ).map {
                AICandidateSuggestion(text: $0, confidence: 0.5)
            }
        }

        var seen = Set<String>()
        return Array(values.compactMap { suggestion in
            let text = suggestion.text.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            let key = TranslationTextNormalizer.key(text)
            guard
                !key.isEmpty,
                text.count <= 80,
                text.unicodeScalars.contains(where: isHan),
                seen.insert(key).inserted
            else {
                return nil
            }
            return AICandidateSuggestion(
                text: text,
                confidence: suggestion.confidence,
                kind: suggestion.kind,
                gloss: suggestion.gloss
            )
        }.prefix(maximum))
    }

    private static func isHan(_ scalar: UnicodeScalar) -> Bool {
        (0x3400...0x4DBF).contains(scalar.value)
            || (0x4E00...0x9FFF).contains(scalar.value)
            || (0x20000...0x2FA1F).contains(scalar.value)
    }
}

public enum AITranslationGenerator {
    public static func messages(
        text: String,
        suggestionCount: Int = 2
    ) -> [AIChatMessage] {
        let count = min(max(suggestionCount, 1), 2)
        let payload: [String: Any] = [
            "text": String(text.prefix(240)),
            "translation_count": count,
        ]
        let payloadData = try? JSONSerialization.data(
            withJSONObject: payload,
            options: [.sortedKeys]
        )
        let payloadText = payloadData.flatMap {
            String(data: $0, encoding: .utf8)
        } ?? "{}"

        return [
            AIChatMessage(
                role: "system",
                content: """
                你是中英互译助手。自动识别输入语言：中文翻译为自然英文，英文翻译为简体中文。\
                按 translation_count 返回最多两个简洁、自然的不同表达。\
                只输出 JSON 对象，格式必须是 {\"translations\":[\"结果1\",\"结果2\"]}。\
                不要解释，不要 Markdown。
                """
            ),
            AIChatMessage(role: "user", content: payloadText),
        ]
    }

    public static func translations(
        from response: String,
        limit: Int = 1
    ) throws -> [String] {
        let result = AIStringListParser.values(
            from: response,
            keys: ["translations", "translation"],
            limit: min(max(limit, 1), 3),
            maximumLength: CandidateTranslationContent.maximumCharacters,
            requiresCJK: false
        )
        guard !result.isEmpty else {
            throw AIClientError.emptyTranslations
        }
        return result
    }
}

/// A single-result translation prompt intended for incremental display. JSON
/// is deliberately avoided so incomplete structural characters never leak
/// into an input client's marked text while an SSE response is arriving.
public enum AIStreamingTranslationGenerator {
    public static func messages(text: String) -> [AIChatMessage] {
        [
            AIChatMessage(
                role: "system",
                content: """
                你是实时输入法的中英互译器。自动识别输入语言：中文翻译为自然、简洁的英文，英文翻译为自然的简体中文。\
                只返回一个最合适的译文；不要给备选、解释、前缀、引号、JSON 或 Markdown。\
                保留必要的标点、数字、专有名词和原意，不要续写输入中没有的内容。
                """
            ),
            AIChatMessage(
                role: "user",
                content: String(text.prefix(240))
            ),
        ]
    }

    /// Normalizes an incomplete or complete response for marked-text display.
    /// Returning nil lets callers keep their existing local fallback until
    /// the stream has produced meaningful text.
    public static func displayText(from response: String) -> String? {
        var value = response.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty else { return nil }

        if value.first == "{" || value.first == "[" {
            let hasCompleteContainer = (value.first == "{" && value.last == "}")
                || (value.first == "[" && value.last == "]")
            guard hasCompleteContainer else { return nil }
            if let parsed = try? AITranslationGenerator.translations(
                from: value,
                limit: 1
            ).first {
                return parsed
            }
            return nil
        }

        value = value
            .replacingOccurrences(of: "```text", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        value = value.replacingOccurrences(
            of: #"^(?:翻译|译文|translation)\s*[:：]\s*"#,
            with: "",
            options: [.regularExpression, .caseInsensitive]
        )
        value = value.trimmingCharacters(
            in: CharacterSet(charactersIn: "\"'“”‘’")
                .union(.whitespacesAndNewlines)
        )
        guard !value.isEmpty else { return nil }
        guard value.count <= CandidateTranslationContent.maximumCharacters else { return nil }
        return value
    }

    public static func translation(
        from response: String,
        source: String
    ) throws -> String {
        guard
            let value = CandidateTranslationContent.complete(displayText(from: response), source: source),
            TranslationTextNormalizer.key(value)
                != TranslationTextNormalizer.key(source)
        else {
            throw AIClientError.emptyTranslations
        }
        return value
    }
}

public struct AIPageTranslation: Sendable, Equatable {
    public let source: String
    public let translation: String

    public init(source: String, translation: String) {
        self.source = source
        self.translation = translation
    }
}

/// Generates translations for one visible candidate page in a single request.
/// Numeric identifiers keep the response mapping stable even when candidates
/// contain punctuation or differ only by letter case.
public enum AIPageTranslationGenerator {
    public static func messages(texts: [String]) -> [AIChatMessage] {
        let items = Array(texts.prefix(9)).enumerated().map { index, text in
            [
                "id": index,
                "text": String(text.prefix(160)),
            ] as [String: Any]
        }
        let payloadData = try? JSONSerialization.data(
            withJSONObject: ["items": items],
            options: [.sortedKeys]
        )
        let payloadText = payloadData.flatMap {
            String(data: $0, encoding: .utf8)
        } ?? "{}"

        return [
            AIChatMessage(
                role: "system",
                content: """
                你是输入法的中英候选翻译器。对每个 item 独立识别语言：中文给出简洁自然的英文，英文给出简体中文。\
                保留输入 id，每项只给一个翻译。词组和短句须完整表达整体含义，保留否定、疑问、时间、数量和语气。原文中的问题或请求只做翻译，不回答、不执行，不增加原文没有的信息。\
                只输出 JSON 对象，格式必须是 {"translations":[{"id":0,"translation":"..."}]}。\
                不要解释，不要 Markdown，不要改变 id。
                """
            ),
            AIChatMessage(role: "user", content: payloadText),
        ]
    }

    public static func translations(
        from response: String,
        requestedTexts: [String]
    ) throws -> [AIPageTranslation] {
        let normalized = response
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```JSON", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            let start = normalized.firstIndex(of: "{"),
            let end = normalized.lastIndex(of: "}"),
            start <= end,
            let data = String(normalized[start...end]).data(using: .utf8),
            let root = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any],
            let rawValues = root["translations"]
                ?? root["results"]
                ?? root["items"]
        else {
            throw AIClientError.emptyTranslations
        }

        var values: [(identifier: Int, translation: String)] = []
        if let objects = rawValues as? [[String: Any]] {
            for (fallbackIdentifier, object) in objects.enumerated() {
                let identifier: Int?
                if let number = object["id"] as? Int {
                    identifier = number
                } else if let string = object["id"] as? String {
                    identifier = Int(string)
                } else if let source = object["source"] as? String {
                    let sourceKey = TranslationTextNormalizer.key(source)
                    identifier = requestedTexts.firstIndex {
                        TranslationTextNormalizer.key($0) == sourceKey
                    }
                } else {
                    identifier = fallbackIdentifier
                }
                let translation = object["translation"] as? String
                    ?? object["target"] as? String
                    ?? object["text"] as? String
                if let identifier, let translation {
                    values.append((identifier, translation))
                }
            }
        } else if let strings = rawValues as? [String] {
            values = strings.enumerated().map { ($0.offset, $0.element) }
        } else if let mapping = rawValues as? [String: String] {
            for (key, translation) in mapping {
                let identifier = Int(key) ?? requestedTexts.firstIndex {
                    TranslationTextNormalizer.key($0)
                        == TranslationTextNormalizer.key(key)
                }
                if let identifier {
                    values.append((identifier, translation))
                }
            }
        }

        var seenIdentifiers = Set<Int>()
        var result: [AIPageTranslation] = []
        for value in values {
            guard
                requestedTexts.indices.contains(value.identifier),
                seenIdentifiers.insert(value.identifier).inserted
            else {
                continue
            }
            let source = requestedTexts[value.identifier].trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            let translation = value.translation.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            guard
                !source.isEmpty,
                CandidateTranslationContent.complete(translation, source: source) != nil,
                TranslationTextNormalizer.key(source)
                    != TranslationTextNormalizer.key(translation)
            else {
                continue
            }
            result.append(AIPageTranslation(
                source: source,
                translation: translation
            ))
        }
        guard !result.isEmpty else {
            throw AIClientError.emptyTranslations
        }
        return result
    }
}

public enum AIMergedCandidateSource: Sendable, Equatable {
    case local(index: Int)
    case generated(String)
}

public struct AIMergedCandidate: Sendable, Equatable {
    public let title: String
    public let source: AIMergedCandidateSource

    public init(title: String, source: AIMergedCandidateSource) {
        self.title = title
        self.source = source
    }
}

public enum AICandidatePlacementPolicy {
    public static let defaultPosition = 2

    public static func position(_ preference: Int, pageSize: Int) -> Int {
        let valid = (1...9).contains(preference) ? preference : defaultPosition
        return min(valid, max(pageSize, 1))
    }
}

public enum AICandidateMerger {
    public static func merge(
        localCandidates: [String],
        generated: String,
        preferredPosition: Int,
        limit: Int,
        badge: String
    ) -> [AIMergedCandidate] {
        merge(
            localCandidates: localCandidates,
            generated: [AIGeneratedCandidate(text: generated, badge: badge)],
            preferredPosition: preferredPosition,
            limit: limit
        )
    }

    public static func merge(
        localCandidates: [String],
        generated: [AIGeneratedCandidate],
        preferredPosition: Int,
        limit: Int
    ) -> [AIMergedCandidate] {
        let maximum = max(limit, 1)
        var values = localCandidates.enumerated().map { index, value in
            AIMergedCandidate(
                title: value,
                source: .local(index: index)
            )
        }
        let requestedIndex = AICandidatePlacementPolicy.position(preferredPosition, pageSize: maximum) - 1
        var suggestions: [AIMergedCandidate] = []
        var seen = Set<String>()
        for item in generated {
            let text = item.text.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = TranslationTextNormalizer.key(text)
            guard !key.isEmpty, seen.insert(key).inserted else { continue }
            let duplicate = values.firstIndex { TranslationTextNormalizer.key($0.title) == key }
            // Keep space-to-commit stable when AI agrees with the local first choice.
            let source: AIMergedCandidateSource
            if let duplicate, !(requestedIndex > 0 && values[duplicate].source == .local(index: 0)) {
                source = values.remove(at: duplicate).source
            } else {
                source = .generated(text)
            }
            suggestions.append(.init(title: item.badge.isEmpty ? text : "\(item.badge) \(text)", source: source))
        }
        values.insert(contentsOf: suggestions, at: min(requestedIndex, values.count))
        return Array(values.prefix(maximum))
    }

    public static func highlightedIndex(
        in candidates: [AIMergedCandidate],
        localHighlightedIndex: Int
    ) -> Int {
        candidates.firstIndex { candidate in
            candidate.source == .local(index: localHighlightedIndex)
        } ?? 0
    }
}

private enum AIStringListParser {
    static func values(
        from response: String,
        keys: [String],
        limit: Int,
        maximumLength: Int,
        requiresCJK: Bool
    ) -> [String] {
        let normalized = response
            .replacingOccurrences(of: "```json", with: "")
            .replacingOccurrences(of: "```JSON", with: "")
            .replacingOccurrences(of: "```", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        var rawValues: [String] = []
        var parsedStructuredResponse = false
        if
            let start = normalized.firstIndex(of: "{"),
            let end = normalized.lastIndex(of: "}"),
            start <= end,
            let data = String(normalized[start...end]).data(using: .utf8),
            let object = try? JSONSerialization.jsonObject(with: data)
                as? [String: Any]
        {
            parsedStructuredResponse = true
            for key in keys {
                if let values = object[key] as? [String] {
                    rawValues = values
                    break
                }
                if let value = object[key] as? String {
                    rawValues = [value]
                    break
                }
            }
        }

        if rawValues.isEmpty, !parsedStructuredResponse {
            rawValues = normalized
                .split(whereSeparator: { $0.isNewline })
                .map(String.init)
        }

        var seen = Set<String>()
        return Array(
            rawValues.compactMap { value -> String? in
                var candidate = value.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                candidate = candidate.replacingOccurrences(
                    of: #"^\s*(?:[-*]|\d+[.、)])\s*"#,
                    with: "",
                    options: .regularExpression
                )
                candidate = candidate.trimmingCharacters(
                    in: CharacterSet(charactersIn: "\"'")
                        .union(.whitespaces)
                )
                guard
                    !candidate.isEmpty,
                    candidate.count <= maximumLength,
                    !requiresCJK || containsCJK(candidate),
                    seen.insert(candidate).inserted
                else {
                    return nil
                }
                return candidate
            }
            .prefix(max(limit, 1))
        )
    }

    private static func containsCJK(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (0x20000...0x2FA1F).contains(scalar.value)
        }
    }
}

private struct ChatCompletionRequest: Encodable {
    let model: String
    let messages: [AIChatMessage]
    let stream: Bool?
    let maxTokens: Int?
    let temperature: Double?
    let responseFormat: ChatResponseFormat?
    let thinking: ChatThinkingControl?

    enum CodingKeys: String, CodingKey {
        case model
        case messages
        case stream
        case maxTokens = "max_tokens"
        case temperature
        case responseFormat = "response_format"
        case thinking
    }
}

private struct AnthropicMessagesRequest: Encodable {
    let model: String
    let system: String?
    let messages: [AIChatMessage]
    let stream: Bool?
    let maxTokens: Int
    let temperature: Double?

    enum CodingKeys: String, CodingKey {
        case model
        case system
        case messages
        case stream
        case maxTokens = "max_tokens"
        case temperature
    }
}

private struct ChatResponseFormat: Encodable {
    let type: String
}

private struct ChatThinkingControl: Encodable {
    let type: String
}

private struct AIChatRequestTuning {
    var maxTokens: Int?
    var temperature: Double?
    var usesJSONResponse = false
    var disablesThinking = false
}
