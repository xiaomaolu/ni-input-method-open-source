import AIIMEAI

enum PersonalLexiconStore {
    static let shared = LocalCandidateMemoryStore(
        fileURL: AIIMEPreferences.localCandidateMemoryURL
    )
}
