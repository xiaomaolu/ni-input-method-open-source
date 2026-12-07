import AIIMEAI
import AIIMEDiagnostics
import Foundation
import AIIMELocalModels

enum CandidateLayout: String, CaseIterable, Identifiable {
    case horizontal
    case vertical

    var id: String { rawValue }
    var title: String {
        switch self {
        case .horizontal: "横向"
        case .vertical: "纵向"
        }
    }
}

enum CandidateAppearance: String, CaseIterable, Identifiable {
    case system
    case light
    case dark

    var id: String { rawValue }
    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        }
    }
}

enum CandidateColorDefaults {
    static let accentHex = "#0A84FF"
    static let fillHex = "#F5F5F7"
    static let borderHex = "#8E8E93"
}

enum PagingShortcut: String, CaseIterable, Identifiable {
    case minus = "-"
    case equal = "="
    case leftBracket = "["
    case rightBracket = "]"

    var id: String { rawValue }
    var title: String { rawValue }

    static let previousOptions: [PagingShortcut] = [.minus, .leftBracket]
    static let nextOptions: [PagingShortcut] = [.equal, .rightBracket]
}

enum InlineTranslationShortcut: String, CaseIterable, Identifiable {
    case tripleSpace
    case doubleSpace
    case controlOptionT
    case disabled

    var id: String { rawValue }

    var title: String {
        switch self {
        case .tripleSpace: "快速按三次空格"
        case .doubleSpace: "快速按两次空格"
        case .controlOptionT: "Control + Option + T"
        case .disabled: "关闭快捷键"
        }
    }

    var repeatedSpaceCount: Int? {
        switch self {
        case .tripleSpace: 3
        case .doubleSpace: 2
        case .controlOptionT, .disabled: nil
        }
    }

    var helpText: String {
        switch self {
        case .tripleSpace:
            "快速按三次空格触发所选翻译交互。"
        case .doubleSpace:
            "快速按两次空格触发所选翻译交互。"
        case .controlOptionT:
            "按 Control + Option + T 触发所选翻译交互。"
        case .disabled:
            "原位翻译快捷键已关闭；持续翻译输入仍可从菜单栏开启。"
        }
    }
}

enum TranslationInteractionMode: String, CaseIterable, Identifiable {
    case inlineReplacement
    case continuousInput

    var id: String { rawValue }

    var title: String {
        switch self {
        case .inlineReplacement: "完成后原位替换"
        case .continuousInput: "边输入边自动翻译"
        }
    }

    var summary: String {
        switch self {
        case .inlineReplacement:
            "先输入完整内容，再触发快捷键；翻译完成后会逐字删除原句并写入译文，长文自动加速。"
        case .continuousInput:
            "触发快捷键进入持续模式，之后输入的内容会边输入边翻译；再次触发即可退出。"
        }
    }
}

enum PinyinInputScheme: String, CaseIterable, Identifiable {
    case full
    case flypy
    case ziranma

    var id: String { rawValue }

    var title: String {
        switch self {
        case .full: "全拼"
        case .flypy: "小鹤双拼"
        case .ziranma: "自然码双拼"
        }
    }

    var example: String {
        switch self {
        case .full: "nihao → 你好 · zhongguo → 中国"
        case .flypy: "nihc → 你好 · vsgo → 中国"
        case .ziranma: "nihk → 你好 · vsgo → 中国"
        }
    }

    func schemaIdentifier(fuzzyMode: PinyinFuzzyMode) -> String {
        switch self {
        case .full: fuzzyMode.schemaIdentifier
        case .flypy: "aiime_double_pinyin_flypy"
        case .ziranma: "aiime_double_pinyin_ziranma"
        }
    }
}

enum PinyinFuzzyMode: String, CaseIterable, Identifiable {
    case precise
    case balanced
    case broad

    var id: String { rawValue }

    var title: String {
        switch self {
        case .precise: "关闭"
        case .balanced: "常用"
        case .broad: "宽松"
        }
    }

    var summary: String {
        switch self {
        case .precise:
            "按标准读音匹配。"
        case .balanced:
            "兼容 z/zh、c/ch、s/sh、en/eng、in/ing。"
        case .broad:
            "额外兼容 n/l、f/h、an/ang 等易混读音。"
        }
    }

    var schemaIdentifier: String {
        switch self {
        case .precise: "aiime_pinyin_precise"
        case .balanced: "aiime_pinyin"
        case .broad: "aiime_pinyin_broad"
        }
    }

    var allowsInitialAbbreviation: Bool {
        self != .precise
    }

    var allowedAICandidateFuzzyPairs: [String] {
        switch self {
        case .precise:
            []
        case .balanced:
            [
                "z/zh", "c/ch", "s/sh", "en/eng", "in/ing",
            ]
        case .broad:
            [
                "z/zh", "c/ch", "s/sh", "n/l", "f/h",
                "an/ang", "en/eng", "in/ing",
            ]
        }
    }
}

extension NiInputLanguage {
    var title: String {
        switch self {
        case .simplifiedChinese: "简体中文"
        case .japanese: "日本語"
        case .korean: "한국어"
        case .vietnamese: "Tiếng Việt"
        }
    }

    var localizedTitle: String {
        switch self {
        case .simplifiedChinese: "简体中文"
        case .japanese: "日语"
        case .korean: "韩语"
        case .vietnamese: "越南语"
        }
    }

    var summary: String {
        switch self {
        case .simplifiedChinese:
            "全拼、小鹤双拼、自然码双拼与本地词库。"
        case .japanese:
            "罗马字输入，提供常用汉字、平假名和片假名候选。"
        case .korean:
            "使用标准 두벌식 键位实时组合韩文。"
        case .vietnamese:
            "使用 Telex 输入声调和越南语字母。"
        }
    }

    var inputExample: String {
        switch self {
        case .simplifiedChinese: "nihao → 你好"
        case .japanese: "nihon → 日本 · にほん · ニホン"
        case .korean: "dkssudgktpdy → 안녕하세요"
        case .vietnamese: "tieengs Vieejt → tiếng Việt"
        }
    }
}

typealias AIProvider = AIServiceProvider

enum AICandidateModelSource: String, CaseIterable {
    case off, local, api, jev
}

enum AITranslationModelSource: String, CaseIterable {
    case local, api, system
}

enum AIContextScope: String, CaseIterable, Identifiable {
    case composition
    case currentSentence
    case none

    var id: String { rawValue }
    var title: String {
        switch self {
        case .composition: "当前拼音与本地候选"
        case .currentSentence: "当前短句（光标前最多 40 字）"
        case .none: "仅当前拼音"
        }
    }

    static let availableCases: [AIContextScope] = [
        .composition,
        .currentSentence,
        .none,
    ]
}

struct CandidatePreferencesSnapshot {
    let count: Int
    let fontSize: CGFloat
    let layout: CandidateLayout
    let appearance: CandidateAppearance
    let showPreedit: Bool
    let showNumbers: Bool
    let panelOpacity: CGFloat
    let accentUsesSystem: Bool
    let accentColorHex: String
    let fillUsesSystem: Bool
    let fillColorHex: String
    let borderEnabled: Bool
    let borderUsesSystem: Bool
    let borderColorHex: String
    let translationMeaningCount: Int
    let previousPageKey: String
    let nextPageKey: String

    init(
        count: Int,
        fontSize: CGFloat,
        layout: CandidateLayout,
        appearance: CandidateAppearance,
        showPreedit: Bool,
        showNumbers: Bool,
        panelOpacity: CGFloat,
        accentUsesSystem: Bool = true,
        accentColorHex: String = CandidateColorDefaults.accentHex,
        fillUsesSystem: Bool = true,
        fillColorHex: String = CandidateColorDefaults.fillHex,
        borderEnabled: Bool = true,
        borderUsesSystem: Bool = true,
        borderColorHex: String = CandidateColorDefaults.borderHex,
        previousPageKey: String,
        nextPageKey: String,
        translationMeaningCount: Int = 1
    ) {
        self.count = count
        self.fontSize = fontSize
        self.layout = layout
        self.appearance = appearance
        self.showPreedit = showPreedit
        self.showNumbers = showNumbers
        self.panelOpacity = panelOpacity
        self.accentUsesSystem = accentUsesSystem
        self.accentColorHex = accentColorHex
        self.fillUsesSystem = fillUsesSystem
        self.fillColorHex = fillColorHex
        self.borderEnabled = borderEnabled
        self.borderUsesSystem = borderUsesSystem
        self.borderColorHex = borderColorHex
        self.translationMeaningCount = min(max(translationMeaningCount, 1), 2)
        self.previousPageKey = previousPageKey
        self.nextPageKey = nextPageKey
    }
}

struct AIPreferencesSnapshot {
    let serviceProfileID: UUID?
    let localAPIKey: String?
    let allowed: Bool
    let candidateReferenceEnabled: Bool
    let candidatePosition: Int
    let translationEnabled: Bool
    let systemTranslationEnabled: Bool
    let automaticTranslationNetworkEnabled: Bool
    let provider: AIProvider
    let endpoint: String
    let model: String
    let translationModel: String
    let contextScope: AIContextScope
    let confirmBeforeSending: Bool

    func requestAPIKey() throws -> String {
        if provider == .niLocal { return localAPIKey ?? "" }
        if !provider.requiresAPIKey { return "" }
        guard let serviceProfileID else { throw AIIMEKeychain.KeychainError.credentialNotReady }
        return try AIIMEKeychain.inputAPIKey(profileID: serviceProfileID)
    }

    func requestAPIKeyWhenReady() async throws -> String {
        if provider == .niLocal { return localAPIKey ?? "" }
        if !provider.requiresAPIKey { return "" }
        guard let serviceProfileID else { throw AIIMEKeychain.KeychainError.credentialNotReady }
        return try await AIIMEKeychain.inputAPIKeyWhenReady(profileID: serviceProfileID)
    }

    var resolvedTranslationModel: String {
        let value = translationModel.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        return value.isEmpty ? model : value
    }
}

struct PinyinPreferencesSnapshot {
    let inputScheme: PinyinInputScheme
    let fuzzyMode: PinyinFuzzyMode
    let abbreviationEnabled: Bool
    let typoCorrectionEnabled: Bool
    let fullPinyinCompatible: Bool

    var schemaIdentifier: String {
        if inputScheme != .full {
            let identifier = inputScheme.schemaIdentifier(fuzzyMode: .precise)
            return fullPinyinCompatible ? identifier + "_mixed" : identifier
        }
        if abbreviationEnabled == (fuzzyMode != .precise),
           typoCorrectionEnabled == (fuzzyMode != .precise) {
            return fuzzyMode.schemaIdentifier
        }
        return "aiime_pinyin_\(fuzzyMode.rawValue)_a\(abbreviationEnabled ? 1 : 0)_t\(typoCorrectionEnabled ? 1 : 0)"
    }

    var allowedAICandidateFuzzyPairs: [String] {
        guard inputScheme == .full else { return [] }
        return fuzzyMode.allowedAICandidateFuzzyPairs
            + (typoCorrectionEnabled ? ["相邻字母错序", "漏键"] : [])
    }

    var allowsInitialAbbreviation: Bool {
        inputScheme != .full || abbreviationEnabled
    }
}

struct SmartPreferencesSnapshot {
    let locationCandidateEnabled: Bool
    let addressFormat: SmartAddressFormat
    let marketCandidateEnabled: Bool
    let liveQuotesEnabled: Bool
    let stockQuoteProxyEndpoint: String
}

enum AIIMEPreferences {
    static let migratedAIProfileID = UUID(
        uuidString: "4D7997F1-5859-4A75-AB89-BE7CD4477178"
    )!

    enum Key {
        static let personalEnglishLearningEnabled = "personalEnglishLearningEnabled"
        static let inputLanguage = "input.language"
        static let candidateCount = "candidate.count"
        static let candidateFontSize = "candidate.fontSize"
        static let candidateLayout = "candidate.layout"
        static let candidateAppearance = "candidate.appearance"
        static let candidateShowPreedit = "candidate.showPreedit"
        static let candidateShowNumbers = "candidate.showNumbers"
        static let candidatePanelOpacity = "candidate.panelOpacity"
        static let candidateAccentUsesSystem = "candidate.accentUsesSystem"
        static let candidateAccentColorHex = "candidate.accentColorHex"
        static let candidateFillUsesSystem = "candidate.fillUsesSystem"
        static let candidateFillColorHex = "candidate.fillColorHex"
        static let candidateBorderEnabled = "candidate.borderEnabled"
        static let candidateBorderUsesSystem = "candidate.borderUsesSystem"
        static let candidateBorderColorHex = "candidate.borderColorHex"
        static let candidateTranslationMeaningCount =
            "candidate.translationMeaningCount"
        static let previousPageKey = "shortcut.previousPage"
        static let nextPageKey = "shortcut.nextPage"
        static let quickSendEnabled = "shortcut.quickSendEnabled"
        static let symbolPaletteShortcut = "shortcut.symbolPalette"
        static let translationInputTripleSpaceEnabled =
            "shortcut.translationInputTripleSpaceEnabled"
        static let inlineTranslationShortcut =
            "shortcut.inlineTranslationShortcut"
        static let translationInteractionMode =
            "shortcut.translationInteractionMode"
        static let pinyinFuzzyMode = "pinyin.fuzzyMode"
        static let pinyinInputScheme = "pinyin.inputScheme"
        static let pinyinLastDoubleScheme = "pinyin.lastDoubleScheme"
        static let pinyinAbbreviationEnabled = "pinyin.abbreviationEnabled"
        static let pinyinTypoCorrectionEnabled = "pinyin.typoCorrectionEnabled"
        static let pinyinFullCompatible = "pinyin.fullCompatible"
        static let smartLocationCandidateEnabled =
            "smart.locationCandidateEnabled"
        static let smartAddressFormat = "smart.addressFormat"
        static let smartMarketCandidateEnabled =
            "smart.marketCandidateEnabled"
        static let smartLiveQuotesEnabled = "smart.liveQuotesEnabled"
        static let smartStockQuoteProxyEndpoint =
            "smart.stockQuoteProxyEndpoint"
        static let aiAllowed = "ai.allowed"
        static let aiCandidateModelSource = "ai.candidateModelSource"
        static let aiTranslationModelSource = "ai.translationModelSource"
        static let aiServiceProfiles = "ai.serviceProfiles.v1"
        static let aiActiveServiceProfileID = "ai.activeServiceProfileID"
        static let aiProvider = "ai.provider"
        static let aiEndpoint = "ai.endpoint"
        static let aiModel = "ai.model"
        static let aiTranslationModel = "ai.translationModel"
        static let aiContextScope = "ai.contextScope"
        static let aiConfirmBeforeSending = "ai.confirmBeforeSending"
        // Keep the original storage key so 0.3.6 preferences migrate in place.
        static let aiCandidateReferenceEnabled = "ai.candidateCompletionEnabled"
        static let aiCandidatePosition = "ai.candidatePosition"
        static let aiTranslationEnabled = "ai.translationEnabled"
        static let aiSystemTranslationEnabled = "ai.systemTranslationEnabled"
        static let aiAutomaticTranslationNetworkEnabled =
            "ai.automaticTranslationNetworkEnabled"
        static let jevCandidateReviewEnabled = "jev.candidateReviewEnabled"
        static let jevIncludeContext = "jev.includeContext"
    }

    static let applicationSupportURL = FileManager.default
        .homeDirectoryForCurrentUser
        .appendingPathComponent(
            "Library/Application Support/AIIME",
            isDirectory: true
        )
    static let userDataURL = applicationSupportURL
    static let rimeUserDataURL = applicationSupportURL
        .appendingPathComponent("Rime", isDirectory: true)
    static let translationMemoryURL = applicationSupportURL
        .appendingPathComponent("TranslationMemory.json")
    static let translationCacheURL = applicationSupportURL
        .appendingPathComponent("TranslationCache.json")
    static let aiCandidateCacheURL = applicationSupportURL
        .appendingPathComponent("AICandidateCache.json")
    static let aiCandidateFeedbackURL = applicationSupportURL
        .appendingPathComponent("AICandidateFeedback.json")
    static let localCandidateMemoryURL = applicationSupportURL
        .appendingPathComponent("LocalCandidateMemory.json")

    static func registerDefaults() {
        let defaults = UserDefaults.standard
        // Preserve the old precise/common/broad behavior when separating controls.
        let legacyMode = PinyinFuzzyMode(rawValue: defaults.string(forKey: Key.pinyinFuzzyMode) ?? "") ?? .balanced
        for key in [Key.pinyinAbbreviationEnabled, Key.pinyinTypoCorrectionEnabled] {
            if defaults.object(forKey: key) == nil {
                defaults.set(legacyMode != .precise, forKey: key)
            }
        }
        let needsInlineShortcutMigration = defaults.object(
            forKey: Key.inlineTranslationShortcut
        ) == nil
        let legacyTripleSpaceEnabled = defaults.object(
            forKey: Key.translationInputTripleSpaceEnabled
        ) as? Bool
        defaults.register(defaults: [
            Key.inputLanguage: NiInputLanguage.simplifiedChinese.rawValue,
            Key.candidateCount: 5,
            Key.candidateFontSize: 16.0,
            Key.candidateLayout: CandidateLayout.vertical.rawValue,
            Key.candidateAppearance: CandidateAppearance.system.rawValue,
            Key.candidateShowPreedit: true,
            Key.candidateShowNumbers: true,
            Key.candidatePanelOpacity: 0.92,
            Key.candidateAccentUsesSystem: true,
            Key.candidateAccentColorHex: CandidateColorDefaults.accentHex,
            Key.candidateFillUsesSystem: true,
            Key.candidateFillColorHex: CandidateColorDefaults.fillHex,
            Key.candidateBorderEnabled: true,
            Key.candidateBorderUsesSystem: true,
            Key.candidateBorderColorHex: CandidateColorDefaults.borderHex,
            Key.candidateTranslationMeaningCount: 1,
            Key.previousPageKey: PagingShortcut.minus.rawValue,
            Key.nextPageKey: PagingShortcut.equal.rawValue,
            Key.quickSendEnabled: false,
            Key.symbolPaletteShortcut: SymbolPalettePolicy.defaultTrigger,
            Key.translationInputTripleSpaceEnabled: true,
            Key.inlineTranslationShortcut:
                InlineTranslationShortcut.tripleSpace.rawValue,
            Key.translationInteractionMode:
                TranslationInteractionMode.inlineReplacement.rawValue,
            Key.pinyinFuzzyMode: PinyinFuzzyMode.balanced.rawValue,
            Key.pinyinInputScheme: PinyinInputScheme.full.rawValue,
            Key.pinyinLastDoubleScheme: PinyinInputScheme.flypy.rawValue,
            Key.pinyinFullCompatible: false,
            Key.smartLocationCandidateEnabled: true,
            Key.smartAddressFormat: SmartAddressFormat.full.rawValue,
            Key.smartMarketCandidateEnabled: true,
            Key.smartLiveQuotesEnabled: false,
            Key.smartStockQuoteProxyEndpoint: "",
            Key.aiAllowed: false,
            Key.aiProvider: AIProvider.openAICompatible.rawValue,
            Key.aiEndpoint: "https://api.openai.com/v1",
            Key.aiModel: "",
            Key.aiTranslationModel: "",
            Key.aiContextScope: AIContextScope.composition.rawValue,
            Key.aiConfirmBeforeSending: true,
            Key.aiCandidateReferenceEnabled: true,
            Key.aiCandidatePosition: 2,
            Key.aiTranslationEnabled: true,
            Key.aiSystemTranslationEnabled: true,
            Key.aiAutomaticTranslationNetworkEnabled: false,
            Key.jevCandidateReviewEnabled: false,
            Key.jevIncludeContext: true,
        ])
        // Freeze the old shared source once so choosing a model for one
        // purpose cannot silently change the other purpose.
        let legacySource = AIInferenceSource.selected(in: defaults)
        if defaults.object(forKey: Key.aiCandidateModelSource) == nil {
            let legacyEnabled = legacySource == .local
                ? AIInferenceSource.localCandidatesEnabled(in: defaults)
                : defaults.bool(forKey: Key.aiCandidateReferenceEnabled)
            let candidateSource: AICandidateModelSource = !legacyEnabled ? .off
                : (legacySource == .local
                    ? (defaults.bool(forKey: Key.jevCandidateReviewEnabled) ? .jev : .local)
                    : .api)
            defaults.set(candidateSource.rawValue,
                         forKey: Key.aiCandidateModelSource)
        }
        if defaults.object(forKey: Key.aiTranslationModelSource) == nil {
            defaults.set(legacySource == .local ? AITranslationModelSource.local.rawValue
                         : AITranslationModelSource.api.rawValue,
                         forKey: Key.aiTranslationModelSource)
        }
        if needsInlineShortcutMigration, legacyTripleSpaceEnabled == false {
            defaults.set(
                InlineTranslationShortcut.disabled.rawValue,
                forKey: Key.inlineTranslationShortcut
            )
        }
        _ = ensureAIServiceProfiles(in: defaults)
    }

    static var aiServiceProfiles: [AIServiceProfile] {
        ensureAIServiceProfiles(in: .standard)
    }

    static var activeAIServiceProfileID: UUID {
        let defaults = UserDefaults.standard
        let profiles = ensureAIServiceProfiles(in: defaults)
        return resolvedActiveProfileID(in: profiles, defaults: defaults)
    }

    static var activeAIServiceProfile: AIServiceProfile {
        let defaults = UserDefaults.standard
        let profiles = ensureAIServiceProfiles(in: defaults)
        let activeID = resolvedActiveProfileID(
            in: profiles,
            defaults: defaults
        )
        return profiles.first(where: { $0.id == activeID }) ?? profiles[0]
    }

    static func saveAIServiceProfiles(
        _ profiles: [AIServiceProfile],
        activeProfileID requestedActiveID: UUID
    ) {
        let defaults = UserDefaults.standard
        let normalized = normalizedAIServiceProfiles(profiles)
        let activeProfile = normalized.first {
            $0.id == requestedActiveID
        } ?? normalized[0]
        if let data = try? JSONEncoder().encode(normalized) {
            defaults.set(data, forKey: Key.aiServiceProfiles)
        }
        defaults.set(
            activeProfile.id.uuidString,
            forKey: Key.aiActiveServiceProfileID
        )
        mirrorLegacyAISettings(from: activeProfile, defaults: defaults)
        AIIMEKeychain.invalidateInputCredentials()
    }

    private static func ensureAIServiceProfiles(
        in defaults: UserDefaults
    ) -> [AIServiceProfile] {
        if
            let data = defaults.data(forKey: Key.aiServiceProfiles),
            let decoded = try? JSONDecoder().decode(
                [AIServiceProfile].self,
                from: data
            ),
            !decoded.isEmpty
        {
            let normalized = normalizedAIServiceProfiles(decoded)
            let activeID = resolvedActiveProfileID(
                in: normalized,
                defaults: defaults
            )
            if normalized != decoded {
                saveAIServiceProfiles(
                    normalized,
                    activeProfileID: activeID
                )
            }
            return normalized
        }

        let provider = AIProvider(
            rawValue: defaults.string(forKey: Key.aiProvider) ?? ""
        ) ?? .openAICompatible
        let migrated = AIServiceProfile(
            id: migratedAIProfileID,
            name: provider.suggestedProfileName,
            provider: provider,
            endpoint: defaults.string(forKey: Key.aiEndpoint)
                ?? provider.suggestedEndpoint,
            model: defaults.string(forKey: Key.aiModel)
                ?? provider.suggestedModel,
            translationModel: defaults.string(
                forKey: Key.aiTranslationModel
            ) ?? ""
        )
        saveAIServiceProfiles([migrated], activeProfileID: migrated.id)
        return [migrated]
    }

    private static func normalizedAIServiceProfiles(
        _ profiles: [AIServiceProfile]
    ) -> [AIServiceProfile] {
        var seen = Set<UUID>()
        let unique = profiles.compactMap { profile -> AIServiceProfile? in
            guard seen.insert(profile.id).inserted else { return nil }
            var result = profile
            result.name = result.name.trimmingCharacters(
                in: .whitespacesAndNewlines
            )
            if result.name.isEmpty {
                result.name = result.provider.suggestedProfileName
            }
            return result
        }
        return unique.isEmpty
            ? [AIServiceProfile.preset(
                .openAICompatible,
                id: migratedAIProfileID
            )]
            : unique
    }

    private static func resolvedActiveProfileID(
        in profiles: [AIServiceProfile],
        defaults: UserDefaults
    ) -> UUID {
        if
            let rawValue = defaults.string(
                forKey: Key.aiActiveServiceProfileID
            ),
            let value = UUID(uuidString: rawValue),
            profiles.contains(where: { $0.id == value })
        {
            return value
        }
        let value = profiles[0].id
        defaults.set(value.uuidString, forKey: Key.aiActiveServiceProfileID)
        mirrorLegacyAISettings(from: profiles[0], defaults: defaults)
        return value
    }

    private static func mirrorLegacyAISettings(
        from profile: AIServiceProfile,
        defaults: UserDefaults
    ) {
        defaults.set(profile.provider.rawValue, forKey: Key.aiProvider)
        defaults.set(profile.endpoint, forKey: Key.aiEndpoint)
        defaults.set(profile.model, forKey: Key.aiModel)
        defaults.set(
            profile.translationModel,
            forKey: Key.aiTranslationModel
        )
    }

    static var candidateSnapshot: CandidatePreferencesSnapshot {
        let defaults = UserDefaults.standard
        return CandidatePreferencesSnapshot(
            count: min(max(defaults.integer(forKey: Key.candidateCount), 3), 9),
            fontSize: min(
                max(defaults.double(forKey: Key.candidateFontSize), 13),
                24
            ),
            layout: CandidateLayout(
                rawValue: defaults.string(forKey: Key.candidateLayout) ?? ""
            ) ?? .vertical,
            appearance: CandidateAppearance(
                rawValue: defaults.string(forKey: Key.candidateAppearance) ?? ""
            ) ?? .system,
            showPreedit: defaults.bool(forKey: Key.candidateShowPreedit),
            showNumbers: defaults.bool(forKey: Key.candidateShowNumbers),
            panelOpacity: min(
                max(defaults.double(forKey: Key.candidatePanelOpacity), 0.55),
                1
            ),
            accentUsesSystem: defaults.bool(
                forKey: Key.candidateAccentUsesSystem
            ),
            accentColorHex: defaults.string(
                forKey: Key.candidateAccentColorHex
            ) ?? CandidateColorDefaults.accentHex,
            fillUsesSystem: defaults.bool(
                forKey: Key.candidateFillUsesSystem
            ),
            fillColorHex: defaults.string(
                forKey: Key.candidateFillColorHex
            ) ?? CandidateColorDefaults.fillHex,
            borderEnabled: defaults.bool(
                forKey: Key.candidateBorderEnabled
            ),
            borderUsesSystem: defaults.bool(
                forKey: Key.candidateBorderUsesSystem
            ),
            borderColorHex: defaults.string(
                forKey: Key.candidateBorderColorHex
            ) ?? CandidateColorDefaults.borderHex,
            previousPageKey: defaults.string(forKey: Key.previousPageKey)
                ?? PagingShortcut.minus.rawValue,
            nextPageKey: defaults.string(forKey: Key.nextPageKey)
                ?? PagingShortcut.equal.rawValue,
            translationMeaningCount: min(
                max(
                    defaults.integer(
                        forKey: Key.candidateTranslationMeaningCount
                    ),
                    1
                ),
                2
            )
        )
    }

    static var quickSendEnabled: Bool {
        UserDefaults.standard.bool(forKey: Key.quickSendEnabled)
    }

    static var symbolPaletteShortcut: String {
        let value = UserDefaults.standard.string(
            forKey: Key.symbolPaletteShortcut
        ) ?? SymbolPalettePolicy.defaultTrigger
        return SymbolPalettePolicy.isAllowedTrigger(value)
            ? value
            : SymbolPalettePolicy.defaultTrigger
    }

    static var inlineTranslationShortcut: InlineTranslationShortcut {
        let value = UserDefaults.standard.string(
            forKey: Key.inlineTranslationShortcut
        ) ?? ""
        return InlineTranslationShortcut(rawValue: value) ?? .tripleSpace
    }

    static var translationInteractionMode: TranslationInteractionMode {
        let value = UserDefaults.standard.string(
            forKey: Key.translationInteractionMode
        ) ?? ""
        return TranslationInteractionMode(rawValue: value)
            ?? .inlineReplacement
    }

    static var pinyinSnapshot: PinyinPreferencesSnapshot {
        let rawValue = UserDefaults.standard.string(
            forKey: Key.pinyinFuzzyMode
        ) ?? ""
        return PinyinPreferencesSnapshot(
            inputScheme: PinyinInputScheme(rawValue: UserDefaults.standard.string(
                forKey: Key.pinyinInputScheme
            ) ?? "") ?? .full,
            fuzzyMode: PinyinFuzzyMode(rawValue: rawValue) ?? .balanced,
            abbreviationEnabled: UserDefaults.standard.bool(forKey: Key.pinyinAbbreviationEnabled),
            typoCorrectionEnabled: UserDefaults.standard.bool(forKey: Key.pinyinTypoCorrectionEnabled),
            fullPinyinCompatible: UserDefaults.standard.bool(forKey: Key.pinyinFullCompatible)
        )
    }

    static var inputLanguage: NiInputLanguage {
        let rawValue = UserDefaults.standard.string(
            forKey: Key.inputLanguage
        ) ?? ""
        return NiInputLanguage(rawValue: rawValue) ?? .simplifiedChinese
    }

    static var smartSnapshot: SmartPreferencesSnapshot {
        let defaults = UserDefaults.standard
        return SmartPreferencesSnapshot(
            locationCandidateEnabled: defaults.bool(
                forKey: Key.smartLocationCandidateEnabled
            ),
            addressFormat: SmartAddressFormat(
                rawValue: defaults.string(forKey: Key.smartAddressFormat) ?? ""
            ) ?? .full,
            marketCandidateEnabled: defaults.bool(
                forKey: Key.smartMarketCandidateEnabled
            ),
            liveQuotesEnabled: defaults.bool(
                forKey: Key.smartLiveQuotesEnabled
            ),
            stockQuoteProxyEndpoint: defaults.string(
                forKey: Key.smartStockQuoteProxyEndpoint
            ) ?? ""
        )
    }

    static var translationEnabled: Bool {
        UserDefaults.standard.bool(forKey: Key.aiTranslationEnabled)
    }

    static var aiSnapshot: AIPreferencesSnapshot {
        snapshot(for: candidateModelSource == .api ? .online : .local,
                 candidateDisabled: candidateModelSource == .off)
    }

    static var candidateModelSource: AICandidateModelSource {
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: Key.aiCandidateModelSource),
           let source = AICandidateModelSource(rawValue: value) { return source }
        let source = AIInferenceSource.selected(in: defaults)
        let enabled = source == .local
            ? AIInferenceSource.localCandidatesEnabled(in: defaults)
            : defaults.bool(forKey: Key.aiCandidateReferenceEnabled)
        return !enabled ? .off : (source == .local ? .local : .api)
    }

    static var translationModelSource: AITranslationModelSource {
        let defaults = UserDefaults.standard
        if let value = defaults.string(forKey: Key.aiTranslationModelSource),
           let source = AITranslationModelSource(rawValue: value) { return source }
        return AIInferenceSource.selected(in: defaults) == .local ? .local : .api
    }

    static var candidateTranslationCacheScope: String {
        let preferences = translationSnapshot
        let source = translationModelSource
        let model = source == .local
            ? (UserDefaults.standard.string(forKey: LocalModelCenter.selectedKey) ?? preferences.model)
            : preferences.resolvedTranslationModel
        return CandidateTranslationPolicy.cacheScope(
            provider: "\(source.rawValue):\(preferences.provider.rawValue):system=\(preferences.systemTranslationEnabled)",
            endpoint: source == .api ? preferences.endpoint : "",
            model: model
        )
    }

    static var aiCandidatePosition: Int {
        AICandidatePlacementPolicy.position(UserDefaults.standard.integer(forKey: Key.aiCandidatePosition),
                                            pageSize: candidateSnapshot.count)
    }

    static var translationSnapshot: AIPreferencesSnapshot {
        let source = translationModelSource
        return snapshot(for: source == .api ? .online : .local,
                        systemOnly: source == .system)
    }

    private static func snapshot(for source: AIInferenceSource,
                                 systemOnly: Bool = false,
                                 candidateDisabled: Bool = false) -> AIPreferencesSnapshot {
        let defaults = UserDefaults.standard
        // Local selection never falls through to a paid/cloud service while
        // loading, disabled by an error, or restarting after a crash.
        if source == .local || systemOnly {
            let configuration = defaults.bool(forKey: LocalModelCenter.enabledKey)
                && !systemOnly ? LocalModelConnection.shared.configuration : nil
            return AIPreferencesSnapshot(
                serviceProfileID: nil,
                localAPIKey: configuration?.apiKey,
                allowed: configuration != nil,
                candidateReferenceEnabled: !candidateDisabled
                    && LocalModelCatalog.model(defaults.string(forKey: LocalModelCenter.selectedKey))?.supportsCandidates != false
                    && AIInferenceSource.localCandidatesEnabled(in: defaults),
                candidatePosition: aiCandidatePosition,
                translationEnabled: translationEnabled,
                systemTranslationEnabled: systemOnly || (configuration?.model != PlamoTranslationPolicy.modelID
                    && configuration?.model != OpusTranslationPolicy.modelID
                    && defaults.bool(forKey: Key.aiSystemTranslationEnabled)),
                automaticTranslationNetworkEnabled: true,
                provider: .niLocal, endpoint: configuration?.endpoint ?? "",
                model: configuration?.model ?? "", translationModel: "",
                contextScope: AIContextScope(rawValue: defaults.string(forKey: Key.aiContextScope) ?? "") ?? .composition,
                confirmBeforeSending: false
            )
        }
        return AIPreferencesSnapshot(
            serviceProfileID: activeAIServiceProfileID,
            localAPIKey: nil,
            allowed: defaults.bool(forKey: Key.aiAllowed),
            candidateReferenceEnabled: !candidateDisabled && defaults.bool(
                forKey: Key.aiCandidateReferenceEnabled
            ),
            candidatePosition: aiCandidatePosition,
            translationEnabled: translationEnabled,
            systemTranslationEnabled: defaults.bool(
                forKey: Key.aiSystemTranslationEnabled
            ),
            automaticTranslationNetworkEnabled: defaults.bool(
                forKey: Key.aiAutomaticTranslationNetworkEnabled
            ),
            provider: AIProvider(
                rawValue: defaults.string(forKey: Key.aiProvider) ?? ""
            ) ?? .openAICompatible,
            endpoint: defaults.string(forKey: Key.aiEndpoint) ?? "",
            model: defaults.string(forKey: Key.aiModel) ?? "",
            translationModel: defaults.string(
                forKey: Key.aiTranslationModel
            ) ?? "",
            contextScope: AIContextScope(
                rawValue: defaults.string(forKey: Key.aiContextScope) ?? ""
            ) ?? .composition,
            confirmBeforeSending: defaults.bool(
                forKey: Key.aiConfirmBeforeSending
            )
        )
    }

    static var jevCandidateReviewEnabled: Bool {
        candidateModelSource == .jev
    }

    static var jevIncludeContext: Bool {
        UserDefaults.standard.bool(forKey: Key.jevIncludeContext)
    }
}
