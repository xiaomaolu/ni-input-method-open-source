import Foundation

public struct JevCandidateReviewInput: Sendable, Equatable {
    public let pinyin: String
    public let localCandidates: [String]
    public let generatedCandidate: String
    public let previousText: String?

    public init(
        pinyin: String,
        localCandidates: [String],
        generatedCandidate: String,
        previousText: String? = nil
    ) {
        self.pinyin = pinyin
        self.localCandidates = localCandidates
        self.generatedCandidate = generatedCandidate
        self.previousText = previousText
    }
}

public enum JevCandidateReviewPolicy {
    public static let minimumConfidence = 0.75

    /// A matching first local candidate needs no second network decision.
    public static func shouldReview(_ input: JevCandidateReviewInput) -> Bool {
        guard let first = input.localCandidates.first else { return false }
        let generated = input.generatedCandidate.trimmingCharacters(in: .whitespacesAndNewlines)
        return !input.pinyin.isEmpty && !generated.isEmpty && generated != first
    }
}

public enum JevCandidateReviewError: LocalizedError, Equatable {
    case missingCredential
    case invalidInput
    case invalidResponse
    case httpStatus(Int)

    public var errorDescription: String? {
        switch self {
        case .missingCredential: "请先保存 TypeSafe API Key"
        case .invalidInput: "当前候选不适合 Jev 审核"
        case .invalidResponse: "Jev 返回了无法识别的选择结果"
        case let .httpStatus(code): "TypeSafe 接口返回 HTTP \(code)"
        }
    }
}

public struct JevCandidateReviewResult: Sendable, Equatable {
    public let approved: Bool
    public let confidence: Double

    public init(approved: Bool, confidence: Double) {
        self.approved = approved
        self.confidence = confidence
    }
}

/// TypeSafe's Choice API evaluates the generated suggestion against existing
/// local candidates. It never creates a candidate or changes Rime learning.
public final class JevCandidateReviewClient: Sendable {
    private static let endpoint = URL(string: "https://api.typesafe.ai/v1/systemone")!
    private let session: URLSession

    public init(session: URLSession = .shared) {
        self.session = session
    }

    private static func localCandidates(for input: JevCandidateReviewInput) -> [String] {
        var local = [String]()
        for candidate in input.localCandidates {
            let text = candidate.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty, text.count <= 80,
                  text != input.generatedCandidate, !local.contains(text) else { continue }
            local.append(text)
            if local.count == 4 { break }
        }
        return local
    }

    public func makeRequest(
        input: JevCandidateReviewInput,
        apiKey: String
    ) throws -> URLRequest {
        let key = apiKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw JevCandidateReviewError.missingCredential }
        guard JevCandidateReviewPolicy.shouldReview(input) else {
            throw JevCandidateReviewError.invalidInput
        }

        let local = Self.localCandidates(for: input)
        guard !local.isEmpty, input.pinyin.count <= 120,
              input.generatedCandidate.count <= 80 else {
            throw JevCandidateReviewError.invalidInput
        }

        let candidates = local + [input.generatedCandidate]
        var criteria = [String: String]()
        for (index, candidate) in candidates.enumerated() {
            criteria["c\(index)"] = candidate
        }
        let previousText = input.previousText.map { String($0.suffix(40)) } ?? ""
        let body: [String: Any] = [
            "model": "jev-latest",
            "state": [
                "previous_text": previousText,
                "pinyin": input.pinyin,
                "local_candidates": local,
                "generated_candidate": input.generatedCandidate,
            ],
            "questions": [
                "best_candidate": [
                    "type": "choice",
                    "instructions": "根据光标前文本和完整拼音，选择最符合用户当前输入意图的候选；不要续写。",
                    "criteria": criteria,
                ],
            ],
        ]
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 3
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        return request
    }

    public func review(
        input: JevCandidateReviewInput,
        apiKey: String
    ) async throws -> JevCandidateReviewResult {
        try Task.checkCancellation()
        let request = try makeRequest(input: input, apiKey: apiKey)
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard let response = response as? HTTPURLResponse else {
            throw JevCandidateReviewError.invalidResponse
        }
        guard (200...299).contains(response.statusCode) else {
            throw JevCandidateReviewError.httpStatus(response.statusCode)
        }
        let generatedIndex = Self.localCandidates(for: input).count
        return try Self.parseResponse(
            data,
            generatedIndex: generatedIndex,
            candidateCount: generatedIndex + 1
        )
    }

    public static func parseResponse(
        _ data: Data,
        generatedIndex: Int,
        candidateCount: Int
    ) throws -> JevCandidateReviewResult {
        struct Choice: Decodable {
            let type: String
            let choice: String
            let confidence: Double
        }
        struct Response: Decodable {
            let answers: [String: Choice]
        }
        guard let decoded = try? JSONDecoder().decode(Response.self, from: data),
              let answer = decoded.answers["best_candidate"],
              answer.type == "choice",
              answer.confidence.isFinite,
              (0...1).contains(answer.confidence),
              answer.choice.first == "c",
              let selectedIndex = Int(answer.choice.dropFirst()),
              (0..<candidateCount).contains(selectedIndex),
              (0..<candidateCount).contains(generatedIndex) else {
            throw JevCandidateReviewError.invalidResponse
        }
        return JevCandidateReviewResult(
            approved: selectedIndex == generatedIndex
                && answer.confidence >= JevCandidateReviewPolicy.minimumConfidence,
            confidence: answer.confidence
        )
    }
}
