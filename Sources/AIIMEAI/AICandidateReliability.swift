import Foundation

/// Output budgets are independent of the candidate window's display width.
public struct AICandidateOutputBudget: Sendable, Equatable {
    public let maximumGlossCharacters: Int
    public let maximumTokens: Int

    public init(messages: [AIChatMessage]) {
        let payload = messages.last(where: { $0.role == "user" })?.content ?? ""
        let data = Data(payload.utf8)
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let pinyin = object?["pinyin"] as? String ?? ""
        let segments = pinyin.split { $0.isWhitespace || $0 == "'" }
        let longestLocal = (object?["local_candidates"] as? [String] ?? [])
            .map(\.count).max() ?? 0
        let units = min(80, max(segments.count, longestLocal))
        maximumGlossCharacters = min(1_024, max(96, units * 24))
        maximumTokens = min(768, max(128, 64 + units * 16))
    }
}

public enum AITranslationOutputBudget {
    public static func maximumTokens(messages: [AIChatMessage], local: Bool) -> Int {
        let content = messages.last(where: { $0.role == "user" })?.content ?? ""
        let object = (try? JSONSerialization.jsonObject(with: Data(content.utf8))) as? [String: Any]
        let items = object?["items"] as? [[String: Any]]
        let characters = items?.compactMap { $0["text"] as? String }.reduce(0) { $0 + $1.count }
            ?? (object?["text"] as? String)?.count ?? content.count
        // The embedded runtime has a 2,048-token context; leave room for input.
        return min(local ? 1_024 : 2_048, max(local ? 512 : 256, 64 + min(characters, 1_000) * 4))
    }
}

/// Never convert a presentation abbreviation into an insertable translation.
public enum CandidateTranslationContent {
    public static let maximumCharacters = 4_096

    public static func complete(_ value: String?, source: String? = nil) -> String? {
        guard let value else { return nil }
        let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
        let original = source?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let preservesEllipsis = original.hasSuffix("…") || original.hasSuffix("...")
        guard !text.isEmpty, text.count <= maximumCharacters,
              preservesEllipsis || (!text.hasSuffix("…") && !text.hasSuffix("...")),
              !text.contains("\u{0}") else { return nil }
        return text
    }

    public static func englishGloss(_ value: String?, source: String, limit: Int = maximumCharacters) -> String? {
        guard let text = complete(value, source: source), text.count < limit,
              TranslationTextNormalizer.key(text) != TranslationTextNormalizer.key(source),
              text.unicodeScalars.contains(where: { $0.isASCII && CharacterSet.letters.contains($0) }) else { return nil }
        return text
    }
}

public enum AICandidateResponseError: String, Error, Sendable {
    case malformedJSON = "candidate_json_invalid"
    case noCandidate = "candidate_empty"
    case incompleteSyllables = "candidate_syllables_incomplete"
    case rejectedByPolicy = "candidate_quality_rejected"
}

/// Safe for public telemetry: only controlled codes, never provider messages,
/// input text, endpoints, credentials or the model's raw response.
public enum AIRequestFailure: String, Sendable {
    case cancelled, timeout, connection, authentication, rateLimited, serviceUnavailable
    case configuration, invalidResponse, emptyResponse, truncated, interrupted
    case candidateJSON, candidateEmpty, candidateSyllables, candidateQuality, unknown

    public init(_ error: Error) {
        if AIClientCancellationPolicy.isCancellation(error) { self = .cancelled; return }
        if let error = error as? AICandidateResponseError {
            switch error {
            case .malformedJSON: self = .candidateJSON
            case .noCandidate: self = .candidateEmpty
            case .incompleteSyllables: self = .candidateSyllables
            case .rejectedByPolicy: self = .candidateQuality
            }
            return
        }
        if let error = error as? URLError {
            self = error.code == .timedOut ? .timeout : .connection
            return
        }
        guard let error = error as? AIClientError else { self = .unknown; return }
        switch error {
        case .invalidEndpoint, .insecureEndpoint, .missingModel, .missingAPIKey:
            self = .configuration
        case let .httpStatus(code, _):
            switch code {
            case 401, 403: self = .authentication
            case 429: self = .rateLimited
            case 500...599: self = .serviceUnavailable
            default: self = .invalidResponse
            }
        case .emptyResponse: self = .emptyResponse
        case .emptySuggestions: self = .candidateEmpty
        case .outputTruncated: self = .truncated
        case .incompleteStream: self = .interrupted
        default: self = .invalidResponse
        }
    }

    public var candidateHint: String? {
        switch self {
        case .cancelled: nil
        case .configuration, .authentication: "Ni AI 服务待配置"
        case .timeout: "Ni AI 响应超时"
        case .connection, .rateLimited, .serviceUnavailable, .interrupted: "Ni AI 暂不可用"
        default: "Ni AI 本次无合适候选"
        }
    }
}

public enum AICandidateRetryPolicy {
    public static let deadline: TimeInterval = 12

    public static func shouldRetry(_ error: Error, attempt: Int, remaining: TimeInterval) -> Bool {
        guard attempt == 0, remaining >= 2 else { return false }
        if let error = error as? URLError {
            return [.networkConnectionLost, .cannotConnectToHost].contains(error.code)
        }
        if case let .httpStatus(code, _) = error as? AIClientError {
            return [502, 503, 504].contains(code)
        }
        return false
    }

    /// One overall deadline, including backoff. A retry never renews the budget.
    public static func run(
        timeout: TimeInterval = deadline,
        mayRetry: @escaping @Sendable () async -> Bool,
        operation: @escaping @Sendable (Int, TimeInterval) async throws -> String
    ) async throws -> String {
        try await withThrowingTaskGroup(of: String.self) { group in
            group.addTask {
                let start = ContinuousClock.now
                for attempt in 0...1 {
                    try Task.checkCancellation()
                    let elapsed = start.duration(to: .now)
                    let seconds = Double(elapsed.components.seconds)
                        + Double(elapsed.components.attoseconds) / 1e18
                    let remaining = timeout - seconds
                    guard remaining > 0 else { throw URLError(.timedOut) }
                    do { return try await operation(attempt, remaining) }
                    catch {
                        try Task.checkCancellation()
                        let duration = start.duration(to: .now)
                        let timeLeft = timeout - Double(duration.components.seconds)
                            - Double(duration.components.attoseconds) / 1e18
                        guard shouldRetry(error, attempt: attempt, remaining: timeLeft),
                              await mayRetry() else { throw error }
                        try await Task.sleep(for: .milliseconds(120))
                    }
                }
                throw URLError(.timedOut)
            }
            group.addTask {
                try await Task.sleep(for: .seconds(max(timeout, 0)))
                throw URLError(.timedOut)
            }
            defer { group.cancelAll() }
            return try await group.next()!
        }
    }
}

/// Only closed fields can become a preview; an unfinished English string is
/// never promoted to a translation. Metadata must precede the optional gloss.
public enum AICandidateStreamPreview {
    public static func suggestion(from response: String) -> AICandidateSuggestion? {
        guard let marker = response.range(of: #""(?:suggestions|candidates)"\s*:\s*\[\s*\{"#,
                                          options: .regularExpression) else { return nil }
        let start = response.index(before: marker.upperBound)
        var inString = false
        var escaped = false
        var depth = 0
        var lastObject: [String: Any]?
        for index in response[start...].indices {
            let character = response[index]
            if inString {
                if escaped { escaped = false }
                else if character == "\\" { escaped = true }
                else if character == "\"" { inString = false }
                continue
            }
            if character == "\"" { inString = true; continue }
            if character == "{" || character == "[" { depth += 1 }
            if character == "}" || character == "]" { depth -= 1 }
            if (character == "," && depth == 1) || (character == "}" && depth == 0) {
                let closed = String(response[start..<index]) + "}"
                lastObject = (try? JSONSerialization.jsonObject(with: Data(closed.utf8))) as? [String: Any]
                if depth == 0 { break }
            }
        }
        guard let object = lastObject, let text = object["text"] as? String,
              let confidence = object["confidence"] as? Double,
              confidence.isFinite, (0...1).contains(confidence),
              let kind = object["kind"] as? String,
              ["local", "context", "entity", "fuzzy", "literal"].contains(kind) else { return nil }
        return .init(text: text, confidence: confidence, kind: kind,
                     gloss: CandidateTranslationContent.complete(object["gloss"] as? String, source: text))
    }
}

public enum AIResponseCompletionPolicy {
    public static func validate(_ data: Data) throws {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let choice = (object["choices"] as? [[String: Any]])?.first
        let delta = object["delta"] as? [String: Any]
        let reason = choice?["finish_reason"] as? String
            ?? object["stop_reason"] as? String ?? delta?["stop_reason"] as? String
        if reason == "length" || reason == "max_tokens" { throw AIClientError.outputTruncated }
        if reason == "content_filter" || reason == "refusal" { throw AIClientError.invalidResponse }
    }

    public static func isTerminal(_ data: Data) -> Bool {
        guard let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return false }
        let choice = (object["choices"] as? [[String: Any]])?.first
        return (choice?["finish_reason"] as? String) != nil
            || object["type"] as? String == "message_stop"
    }
}
