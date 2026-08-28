import Foundation

public struct AIServiceConfiguration: Sendable, Equatable {
    public let endpoint: String
    public let model: String
    public let apiKey: String
    public let requiresAPIKey: Bool

    public init(
        endpoint: String,
        model: String,
        apiKey: String,
        requiresAPIKey: Bool = true
    ) {
        self.endpoint = endpoint
        self.model = model
        self.apiKey = apiKey
        self.requiresAPIKey = requiresAPIKey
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

        var path = components.path
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        if path.isEmpty || path == "/" {
            path = "/v1/chat/completions"
        } else if path.hasSuffix("/v1") {
            path += "/chat/completions"
        }
        components.path = path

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
    case missingModel
    case missingAPIKey
    case invalidHTTPResponse
    case httpStatus(Int, String)
    case invalidResponse
    case emptyResponse
    case emptySuggestions
    case emptyTranslations
    case streamingFailure(String)

    public var errorDescription: String? {
        switch self {
        case .invalidEndpoint:
            "接口地址无效；请填写 http/https 地址"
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
            "接口响应格式不是 OpenAI Chat Completions 格式"
        case .emptyResponse:
            "模型返回了空内容"
        case .emptySuggestions:
            "模型没有返回可用的中文候选"
        case .emptyTranslations:
            "模型没有返回可用的翻译"
        case let .streamingFailure(message):
            message.isEmpty ? "流式响应无效" : "流式响应失败：\(message)"
        }
    }
}

public final class OpenAICompatibleClient: @unchecked Sendable {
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
        streaming: Bool = false
    ) throws -> URLRequest {
        try configuration.validate()
        let endpointURL = try configuration.validatedEndpointURL()
        let payload = ChatCompletionRequest(
            model: configuration.model.trimmingCharacters(
                in: .whitespacesAndNewlines
            ),
            messages: messages,
            stream: streaming ? true : nil
        )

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
        if !apiKey.isEmpty {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        request.httpBody = try JSONEncoder().encode(payload)
        return request
    }

    public func complete(messages: [AIChatMessage]) async throws -> String {
        let request = try makeRequest(messages: messages)
        let (data, response) = try await session.data(for: request)
        guard let httpResponse = response as? HTTPURLResponse else {
            throw AIClientError.invalidHTTPResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            let message = OpenAICompatibleResponseParser.errorMessage(from: data)
            throw AIClientError.httpStatus(httpResponse.statusCode, message)
        }
        return try OpenAICompatibleResponseParser.content(from: data)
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
        onPartialContent: @escaping @Sendable (String) async -> Void
    ) async throws -> String {
        let request = try makeRequest(messages: messages, streaming: true)
        let (bytes, response) = try await session.bytes(for: request)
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
        for try await line in bytes.lines {
            try Task.checkCancellation()
            let payload: String
            let normalizedLine = line.trimmingCharacters(
                in: CharacterSet(charactersIn: "\u{feff}")
            )
            if normalizedLine.hasPrefix("data:") {
                payload = String(normalizedLine.dropFirst(5)).trimmingCharacters(
                    in: .whitespaces
                )
                if payload == "[DONE]" { break }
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
            if let delta = try OpenAICompatibleStreamParser.contentDelta(
                from: data
            ), !delta.isEmpty {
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

        if accumulated.isEmpty, !nonEventBody.isEmpty {
            accumulated = try OpenAICompatibleResponseParser.content(
                from: nonEventBody
            )
        }
        let result = accumulated.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !result.isEmpty else { throw AIClientError.emptyResponse }
        if lastEmittedCount != accumulated.count {
            await onPartialContent(accumulated)
        }
        return result
    }

    public func testConnection() async throws -> String {
        try await complete(messages: [
            AIChatMessage(
                role: "system",
                content: "You are an API connection test. Reply with only OK."
            ),
            AIChatMessage(role: "user", content: "Reply with exactly OK."),
        ])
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
        let count = min(max(suggestionCount, 1), 9)
        let segments = pinyin
            .split(whereSeparator: { $0 == " " || $0 == "'" })
            .map(String.init)
        let payload: [String: Any] = [
            "task": "infer_intended_simplified_chinese",
            "pinyin": String(pinyin.prefix(120)),
            "pinyin_segments": Array(segments.prefix(24)),
            "local_candidates": Array(localCandidates.prefix(9)),
            "suggestion_count": count,
            "allow_one_common_fuzzy_pinyin_correction": true,
            "avoid_unrequested_continuation": true,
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
                你是中文拼音输入法的“意图纠错候选器”。返回用户此刻最可能想输入的简体中文，不要机械地逐音节拼字。\
                按以下优先级决策：\
                1. 先按 pinyin_segments 逐段判断，优先给出音节数相当的常用词、固定搭配、人名、地名或作品专名；不要把专名机械拆成几个生僻单字。\
                2. 自然度、常用度和语义合理性优先于字母完全一致。拼音无声调，可含空格、未输完音节或一处常见模糊音/误按。\
                3. 只有在能得到明显更常用、更自然的表达时，才允许纠正一处模糊音，例如 yin/ying、in/ing、en/eng、z/zh、c/ch、s/sh、l/n。不得改动多个音节或生成无关内容。\
                4. local_candidates 是基础引擎的噪声参考，可用于判断分词和长度，但可能很不自然。若其中已有明显正确的常用表达，应直接选它；否则给出更好的新候选。\
                5. 长度应与当前拼音进度相当；输入尚未完成时可返回自然的半句，不要凭空续写整句。\
                校准例：fu di mo 应判断为“伏地魔”；ying wei da + [应为打,应为大] 应判断为“因为大”；wei shen m 应判断为“为什么”。\
                按 suggestion_count 返回结果；置信不足时宁可返回保守的常用候选。\
                只输出 JSON 对象，格式必须是 {\"suggestions\":[\"候选1\",\"候选2\"]}。\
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
        let result = AIStringListParser.values(
            from: response,
            keys: ["suggestions", "candidates"],
            limit: min(max(limit, 1), 9),
            maximumLength: 80,
            requiresCJK: true
        )
        guard !result.isEmpty else {
            throw AIClientError.emptySuggestions
        }
        return result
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
            maximumLength: 160,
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
        return String(value.prefix(240))
    }

    public static func translation(
        from response: String,
        source: String
    ) throws -> String {
        guard
            let value = displayText(from: response),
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
                保留输入 id，每项只给一个翻译。\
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
                !translation.isEmpty,
                TranslationTextNormalizer.key(source)
                    != TranslationTextNormalizer.key(translation)
            else {
                continue
            }
            result.append(AIPageTranslation(
                source: source,
                translation: String(translation.prefix(160))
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

/// Product-level placement rule for Ni's automatic candidate reference.
///
/// This intentionally is not a user preference: the first slot always belongs
/// to the best local candidate, while the single AI reference always occupies
/// the second slot when it is available.
public enum AICandidatePlacementPolicy {
    public static let fixedPosition = 2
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
        let requestedIndex = max(preferredPosition - 1, 0)
        var insertedCount = 0
        var seen = Set<String>()

        for item in generated {
            let normalizedText = item.text.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            let key = TranslationTextNormalizer.key(normalizedText)
            guard !key.isEmpty, seen.insert(key).inserted else {
                continue
            }

            let title = item.badge.isEmpty
                ? normalizedText
                : "\(item.badge) \(normalizedText)"
            let candidate: AIMergedCandidate
            // Values before the requested AI slot are protected. A matching
            // later local value may move into the slot while retaining its
            // local source so selecting it can still train the user lexicon.
            let protectedCount = min(requestedIndex + insertedCount, values.count)
            if let existingValueIndex = values.indices.first(where: { index in
                guard index >= protectedCount else { return false }
                return TranslationTextNormalizer.key(values[index].title) == key
            }) {
                let existing = values.remove(at: existingValueIndex)
                candidate = AIMergedCandidate(
                    title: title,
                    source: existing.source
                )
            } else {
                candidate = AIMergedCandidate(
                    title: title,
                    source: .generated(normalizedText)
                )
            }

            values.insert(
                candidate,
                at: min(requestedIndex + insertedCount, values.count)
            )
            insertedCount += 1
        }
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
}
