import AIIMEAI

enum AICandidateFeedbackStorage {
    static let shared = AICandidateFeedbackStore(
        fileURL: AIIMEPreferences.aiCandidateFeedbackURL
    )
}

enum AICandidateCacheStorage {
    static let shared = AICandidateCacheStore(
        fileURL: AIIMEPreferences.aiCandidateCacheURL
    )
}

enum TranslationCacheStorage {
    static let shared = TranslationCacheStore(
        fileURL: AIIMEPreferences.translationCacheURL
    )
}
