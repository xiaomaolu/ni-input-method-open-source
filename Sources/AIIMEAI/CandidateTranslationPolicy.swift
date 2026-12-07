import CryptoKit
import Foundation

public enum CandidateTranslationPolicy {
    public static func requiresWholePhrase(_ source: String) -> Bool {
        let chineseCount = source.unicodeScalars.filter {
            (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value)
        }.count
        return chineseCount >= 4 || source.split(whereSeparator: \.isWhitespace).count >= 3
    }

    public static func cacheScope(provider: String, endpoint: String, model: String) -> String {
        // Version the prompt contract and keep endpoints out of the cache file.
        let identity = ["candidate-translation-v3", provider, endpoint, model]
        let data = (try? JSONEncoder().encode(identity)) ?? Data()
        return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }
}
