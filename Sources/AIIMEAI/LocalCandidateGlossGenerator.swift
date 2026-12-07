import Foundation

/// Use one short translation task per word. Small local models can omit rows
/// or produce unrelated text when asked to translate an entire JSON page.
public enum LocalCandidateGlossGenerator {
    public static func normalizedSource(_ source: String) -> String {
        source.applyingTransform(StringTransform("Hant-Hans"), reverse: false) ?? source
    }

    public static func messages(source: String, model: String? = nil) -> [AIChatMessage] {
        let text = String(normalizedSource(source).prefix(160))
        return LocalModelRequestPolicy.translationMessages(source: text, model: model)
    }

    public static func translation(from response: String, source: String) throws -> AIPageTranslation {
        let value = try AIStreamingTranslationGenerator.translation(from: response, source: source)
        let sourceIsChinese = LocalModelRequestPolicy.translationTarget(for: source) == "English"
        let resultIsChinese = LocalModelRequestPolicy.translationTarget(for: value) == "English"
        let hasLatin = value.unicodeScalars.contains { (65...90).contains($0.value) || (97...122).contains($0.value) }
        guard value.count <= max(48, source.count * 12),
              sourceIsChinese ? (hasLatin && !resultIsChinese) : resultIsChinese else {
            throw AIClientError.emptyTranslations
        }
        return AIPageTranslation(source: source, translation: value)
    }
}
