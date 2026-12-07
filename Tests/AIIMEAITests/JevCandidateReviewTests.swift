import Foundation
import Testing
@testable import AIIMEAI

private let sampleReview = JevCandidateReviewInput(
    pinyin: "youxiang",
    localCandidates: ["邮箱", "又想"],
    generatedCandidate: "油箱",
    previousText: "汽车"
)

@Test func jevRequestUsesTypedChoiceAndSeparateCredential() throws {
    let request = try JevCandidateReviewClient().makeRequest(
        input: sampleReview,
        apiKey: "test-only-key"
    )
    #expect(request.url?.absoluteString == "https://api.typesafe.ai/v1/systemone")
    #expect(request.value(forHTTPHeaderField: "Authorization") == "Bearer test-only-key")
    let body = try #require(request.httpBody)
    let object = try #require(JSONSerialization.jsonObject(with: body) as? [String: Any])
    #expect(object["model"] as? String == "jev-latest")
    let state = try #require(object["state"] as? [String: Any])
    #expect(state["previous_text"] as? String == "汽车")
    #expect(state["generated_candidate"] as? String == "油箱")
    let questions = try #require(object["questions"] as? [String: Any])
    let choice = try #require(questions["best_candidate"] as? [String: Any])
    #expect(choice["type"] as? String == "choice")
    #expect(choice["criteria"] as? [String: String] == [
        "c0": "邮箱", "c1": "又想", "c2": "油箱",
    ])
    #expect(!JevCandidateReviewPolicy.shouldReview(.init(
        pinyin: "youxiang", localCandidates: ["油箱", "邮箱"],
        generatedCandidate: "油箱"
    )))
}

@Test func jevReviewOnlyApprovesValidHighConfidenceGeneratedChoice() throws {
    func response(_ choice: String, _ confidence: Double) -> Data {
        Data("{\"answers\":{\"best_candidate\":{\"type\":\"choice\",\"choice\":\"\(choice)\",\"confidence\":\(confidence)}}}".utf8)
    }
    #expect(try JevCandidateReviewClient.parseResponse(
        response("c2", 0.91), generatedIndex: 2, candidateCount: 3
    ).approved)
    #expect(!(try JevCandidateReviewClient.parseResponse(
        response("c2", 0.74), generatedIndex: 2, candidateCount: 3
    )).approved)
    #expect(!(try JevCandidateReviewClient.parseResponse(
        response("c0", 0.99), generatedIndex: 2, candidateCount: 3
    )).approved)
    for invalid in [response("c3", 0.99), response("c2other", 0.99),
                    Data(#"{"best_candidate":{"choice":"c2","confidence":1}}"#.utf8)] {
        #expect(throws: JevCandidateReviewError.invalidResponse) {
            try JevCandidateReviewClient.parseResponse(
                invalid, generatedIndex: 2, candidateCount: 3
            )
        }
    }
}

private final class JevFixtureProtocol: URLProtocol, @unchecked Sendable {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() {
        let body = Data(#"{"answers":{"best_candidate":{"type":"choice","choice":"c2","confidence":0.91}}}"#.utf8)
        let response = HTTPURLResponse(
            url: request.url!, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": "application/json"]
        )!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: body)
        client?.urlProtocolDidFinishLoading(self)
    }
    override func stopLoading() {}
}

@Test func jevReviewConsumesOfficialAnswerEnvelope() async throws {
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [JevFixtureProtocol.self]
    let session = URLSession(configuration: configuration)
    defer { session.invalidateAndCancel() }
    let result = try await JevCandidateReviewClient(session: session).review(
        input: sampleReview,
        apiKey: "test-only-key"
    )
    #expect(result.approved)
    #expect(result.confidence == 0.91)
}
