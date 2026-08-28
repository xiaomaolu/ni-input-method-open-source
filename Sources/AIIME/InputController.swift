@preconcurrency import AppKit
import AIIMEAI
import AIIMEBridge
import AIIMEDiagnostics
import InputMethodKit
import OSLog

private enum AIRequestKind: Sendable {
    case candidateReference
    case translation(source: String)

    var badge: String {
        switch self {
        case .candidateReference: "✦"
        case .translation: "译"
        }
    }

    var title: String {
        switch self {
        case .candidateReference: "AI 候选"
        case .translation: "翻译"
        }
    }
}

private enum AIOverlayState {
    case idle
    case confirmation(AIRequestKind)
    case loading(AIRequestKind)
    case candidates(
        AIRequestKind,
        [AIMergedCandidate],
        highlightedIndex: Int
    )
    case message(AIRequestKind, String)
}

private enum LocalCandidateSource: Equatable {
    case rime(index: Int)
    case memory(text: String)
    case english(word: String)
    case ai(text: String)
}

private struct LocalDisplayCandidate {
    let item: CandidateDisplayItem
    let source: LocalCandidateSource
}

private struct ResolvedCandidateTranslation {
    let text: String
    let isProvisional: Bool
}

/// Swift owns the input-engine state and candidate UI, but deliberately does
/// not subclass IMKInputController. InputMethodKit creates the Objective-C MRC
/// shim declared in AIIMEInputControllerShim, which forwards callbacks here.
@objc(AIIMEInputSession)
final class InputSession: NSObject, @unchecked Sendable {
    private static let logger = Logger(
        subsystem: "com.bluuemp.inputmethod.aiime",
        category: "InputSession"
    )
    private static let bundledTranslationDictionary: LocalTranslationDictionary = {
        guard
            let dictionaryURL = Bundle.main.url(
                forResource: "LocalTranslationDictionary",
                withExtension: "json"
            ),
            let dictionary = try? LocalTranslationDictionary(
                contentsOf: dictionaryURL,
                forwardGlossaryURL: Bundle.main.url(
                    forResource: "LocalTranslationGlossary",
                    withExtension: "tsv"
                )
            )
        else {
            return LocalTranslationDictionary(entries: [])
        }
        return dictionary
    }()

    private let rimeSession: AIIMERimeSession
    private var activeRimeSchemaIdentifier: String
    private let candidateWindow: CandidateWindowController
    private let localTranslationDictionary: LocalTranslationDictionary
    private let translationMemory: TranslationMemoryStore
    private let translationCache: TranslationCacheStore
    private let translationFailureCache = TranslationFailureCache()
    private let localCandidateMemory: LocalCandidateMemoryStore
    private let automaticAICandidateCacheStore: AICandidateCacheStore
    private let englishWordRecognizer: EnglishWordRecognizer
    private let suppressAutomaticServicesForDiagnostics: Bool
    private var hasMarkedText = false
    private var currentPreedit = ""
    private var currentLocalCandidates: [String] = []
    private var currentLocalHighlightedIndex = 0
    private var currentDisplayCandidates: [LocalDisplayCandidate] = []
    private var currentDisplayHighlightedIndex = 0
    private var aiOverlay = AIOverlayState.idle
    private var aiRequestTask: Task<Void, Never>?
    private var aiRequestIdentifier: UUID?
    private var aiInputClient: (any IMKTextInput)?
    private var generatedCandidates: [AIGeneratedCandidate] = []
    private var translationAwaitsRemoteConfirmation = false
    private var automaticTranslationTask: Task<Void, Never>?
    private var automaticTranslationIdentifier: UUID?
    private var automaticTranslationClient: (any IMKTextInput)?
    private var automaticAICandidateTask: Task<Void, Never>?
    private var automaticAICandidateIdentifier: UUID?
    private var automaticAICandidateClient: (any IMKTextInput)?
    private var automaticAICandidate: String?
    private var automaticAICandidateHint: String?
    private var automaticAICandidateCache: [String: String] = [:]
    private var automaticAICandidateCacheOrder: [String] = []

    override init() {
        AIIMEPreferences.registerDefaults()
        let sharedDataPath = Bundle.main.resourceURL?
            .appendingPathComponent("RimeData", isDirectory: true).path ?? ""
        let diagnosticUserDataPath = ProcessInfo.processInfo.environment[
            "AIIME_DIAGNOSTIC_RIME_USER_DATA"
        ]
        suppressAutomaticServicesForDiagnostics = diagnosticUserDataPath != nil
        let userDataPath = diagnosticUserDataPath
            ?? AIIMEPreferences.rimeUserDataURL.path
        let initialSchemaIdentifier = AIIMEPreferences.pinyinSnapshot
            .fuzzyMode.schemaIdentifier
        rimeSession = AIIMERimeSession(
            sharedDataPath: sharedDataPath,
            userDataPath: userDataPath,
            schemaIdentifier: initialSchemaIdentifier
        )
        activeRimeSchemaIdentifier = initialSchemaIdentifier
        localTranslationDictionary = Self.bundledTranslationDictionary
        let translationMemoryURL: URL
        if let diagnosticUserDataPath {
            translationMemoryURL = URL(fileURLWithPath: diagnosticUserDataPath)
                .appendingPathComponent("TranslationMemory.json")
        } else {
            translationMemoryURL = AIIMEPreferences.translationMemoryURL
        }
        translationMemory = TranslationMemoryStore(fileURL: translationMemoryURL)
        let localCandidateMemoryURL = diagnosticUserDataPath.map {
            URL(fileURLWithPath: $0)
                .appendingPathComponent("LocalCandidateMemory.json")
        } ?? AIIMEPreferences.localCandidateMemoryURL
        localCandidateMemory = LocalCandidateMemoryStore(
            fileURL: localCandidateMemoryURL
        )
        let translationCacheURL = diagnosticUserDataPath.map {
            URL(fileURLWithPath: $0)
                .appendingPathComponent("TranslationCache.json")
        } ?? AIIMEPreferences.translationCacheURL
        translationCache = TranslationCacheStore(fileURL: translationCacheURL)
        let aiCandidateCacheURL = diagnosticUserDataPath.map {
            URL(fileURLWithPath: $0)
                .appendingPathComponent("AICandidateCache.json")
        } ?? AIIMEPreferences.aiCandidateCacheURL
        automaticAICandidateCacheStore = AICandidateCacheStore(
            fileURL: aiCandidateCacheURL
        )
        englishWordRecognizer = MainActor.assumeIsolated {
            EnglishWordRecognizer()
        }
        candidateWindow = MainActor.assumeIsolated {
            CandidateWindowController()
        }
        super.init()

        if rimeSession.ready {
            Self.logger.notice(
                "Input session ready, Rime version=\(self.rimeSession.version, privacy: .public)"
            )
        } else {
            Self.logger.error(
                "Rime initialization failed: \(self.rimeSession.errorMessage, privacy: .public)"
            )
        }
    }

    deinit {
        aiRequestTask?.cancel()
        automaticTranslationTask?.cancel()
        automaticAICandidateTask?.cancel()
    }

    @objc(aiimeActivateWithClient:)
    func activate(client _: Any?) {
        Self.logger.notice("Input method activated")
    }

    @objc(aiimeDeactivateWithClient:)
    func deactivate(client sender: Any?) {
        clearComposition(client: sender)
        Self.logger.notice("Input method deactivated")
    }

    @objc(aiimeCommitWithClient:)
    func commit(client sender: Any?) {
        clearComposition(client: sender)
    }

    @objc(aiimeRecognizedEventsForClient:)
    func recognizedEvents(client _: Any?) -> UInt {
        UInt(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    @objc(aiimeHandleEvent:client:)
    func aiimeHandle(_ event: NSEvent?, client sender: Any?) -> Bool {
        guard let event, event.type == .keyDown, rimeSession.ready else {
            return false
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if Self.shouldPassThroughToClient(flags) {
            Self.logger.debug(
                "Passing modified key event through to the client"
            )
            return false
        }

        guard let rimeKey = preferredRimeKey(
            keyCode: event.keyCode,
            characters: event.charactersIgnoringModifiers
        ) else {
            return false
        }

        let characters = KeyEventDescription.printable(
            event.charactersIgnoringModifiers
        )
        let modifiers = Self.rimeModifiers(for: flags)
        Self.logger.info(
            "Received event keyCode=\(event.keyCode) characters=\(characters, privacy: .public) rimeKey=\(rimeKey) modifiers=\(modifiers)"
        )
        return processKey(rimeKey, modifiers: UInt(modifiers), client: sender)
    }

    @objc(aiimeInputText:client:)
    func aiimeInputSimple(_ string: String?, client sender: Any?) -> Bool {
        let liveFlags = NSEvent.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
        if Self.shouldPassThroughToClient(liveFlags) {
            Self.logger.debug(
                "Passing modified text input through to the client"
            )
            return false
        }
        guard rimeSession.ready, let string, !string.isEmpty else {
            return false
        }

        Self.logger.info(
            "Received text characters=\(KeyEventDescription.printable(string), privacy: .public)"
        )
        var handledAny = false
        for scalar in string.unicodeScalars where scalar.isASCII {
            let characters = String(scalar)
            guard let rimeKey = preferredRimeKey(
                keyCode: 0,
                characters: characters
            ) else {
                continue
            }
            let modifiers = rimeKey == 0xff09
                ? UInt(Self.rimeModifiers(for: liveFlags))
                : 0
            let handled = processKey(
                rimeKey,
                modifiers: modifiers,
                client: sender
            )
            handledAny = handledAny || handled
        }
        return handledAny
    }

    @objc(aiimeInputText:key:modifiers:client:)
    func aiimeInputDetailed(
        _ string: String?,
        key keyCode: Int,
        modifiers flags: UInt,
        client sender: Any?
    ) -> Bool {
        let eventFlags = NSEvent.ModifierFlags(rawValue: flags)
            .intersection(.deviceIndependentFlagsMask)
        if Self.shouldPassThroughToClient(eventFlags) {
            Self.logger.debug(
                "Passing unpacked modified key through to the client"
            )
            return false
        }
        guard
            rimeSession.ready,
            let rimeKey = preferredRimeKey(
                keyCode: UInt16(truncatingIfNeeded: keyCode),
                characters: string
            )
        else {
            return false
        }

        let modifiers = Self.rimeModifiers(for: eventFlags)
        Self.logger.info(
            "Received unpacked keyCode=\(keyCode) characters=\(KeyEventDescription.printable(string), privacy: .public) rimeKey=\(rimeKey) modifiers=\(modifiers)"
        )
        return processKey(rimeKey, modifiers: UInt(modifiers), client: sender)
    }

    @objc(aiimeCommandNamed:client:)
    func aiimeCommand(_ selectorName: String, client sender: Any?) -> Bool {
        let rimeKey: Int
        var modifiers: UInt = 0
        switch selectorName {
        case "copy:", "cut:", "paste:", "selectAll:", "undo:", "redo:":
            Self.logger.debug(
                "Passing standard edit command=\(selectorName, privacy: .public) through to the client"
            )
            return false
        case "deleteBackward:":
            rimeKey = 0xff08
        case "insertNewline:", "insertLineBreak:":
            rimeKey = 0xff0d
        case "insertTab:":
            rimeKey = 0xff09
        case "insertBacktab:":
            rimeKey = 0xff09
            modifiers = 1
        case "cancelOperation:":
            rimeKey = 0xff1b
        case "moveLeft:":
            rimeKey = 0xff51
        case "moveRight:":
            rimeKey = 0xff53
        case "moveDown:":
            rimeKey = 0xff54
        case "moveUp:":
            rimeKey = 0xff52
        default:
            return false
        }
        Self.logger.info(
            "Received command=\(selectorName, privacy: .public) rimeKey=\(rimeKey) modifiers=\(modifiers)"
        )
        return processKey(rimeKey, modifiers: modifiers, client: sender)
    }

    @MainActor
    @objc(aiimeMenuForClient:)
    func aiimeMenu(client _: Any?) -> NSMenu {
        let menu = NSMenu(title: ProductBrand.displayName)
        menu.autoenablesItems = false
        let settingsItem = NSMenuItem(
            title: "\(ProductBrand.displayName) 设置…",
            action: NSSelectorFromString("showPreferences:"),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        menu.addItem(settingsItem)

        let updateController = SoftwareUpdateController.shared
        let updateItem = NSMenuItem(
            title: "检查更新…",
            action: #selector(SoftwareUpdateController.checkForUpdates(_:)),
            keyEquivalent: ""
        )
        updateItem.target = updateController
        menu.addItem(updateItem)
        menu.addItem(.separator())

        let userDataItem = NSMenuItem(
            title: "打开用户数据文件夹…",
            action: NSSelectorFromString("openUserDataDirectory:"),
            keyEquivalent: ""
        )
        menu.addItem(userDataItem)
        return menu
    }

    @MainActor
    @objc(aiimeShowPreferencesWithClient:)
    func aiimeShowPreferences(client _: Any?) {
        SettingsWindowController.shared.show()
    }

    @MainActor
    @objc(aiimeOpenUserDataDirectoryWithClient:)
    func aiimeOpenUserDataDirectory(client _: Any?) {
        SettingsPlatformActions.openUserDataDirectory()
    }

    @objc(aiimeHidePalettes)
    func aiimeHidePalettes() {
        resetAIOverlay(hideWindow: true)
    }

    @objc(aiimeDiagnosticCandidatePresentation)
    func diagnosticCandidatePresentation() -> [String] {
        currentDisplayCandidates.map { candidate in
            "\(candidate.item.text)\t\(candidate.item.comment ?? "")"
        }
    }

    private func processKey(
        _ rimeKey: Int,
        modifiers: UInt,
        client sender: Any?
    ) -> Bool {
        syncRimeSchemaIfNeeded()
        let preferences = AIIMEPreferences.candidateSnapshot
        rimeSession.setCandidatePageSize(preferences.count)

        if hasMarkedText, let client = sender as? IMKTextInput {
            if let handled = handleAIOverlayKey(
                rimeKey,
                modifiers: modifiers,
                client: client
            ) {
                return handled
            }
            if rimeKey == 0xff09,
                beginAIShortcut(
                    translation: modifiers & 1 != 0,
                    client: client
                )
            {
                return true
            }
            if
                rimeKey == 0xff0d,
                modifiers == 0,
                AIIMEPreferences.quickSendEnabled
            {
                guard selectCurrentDisplayCandidate(client: client) else {
                    return false
                }
                Self.logger.notice("Quick send committed the highlighted candidate")
                return false
            }
            switch rimeKey {
            case 0x31...0x39:
                let index = rimeKey - 0x31
                if currentDisplayCandidates.indices.contains(index) {
                    _ = selectDisplayCandidate(at: index, client: client)
                    return true
                }
            case 0x20:
                if !currentDisplayCandidates.isEmpty {
                    return selectCurrentDisplayCandidate(client: client)
                }
            case 0xff52, 0xff54:
                if !currentDisplayCandidates.isEmpty {
                    moveDisplayHighlight(
                        by: rimeKey == 0xff52 ? -1 : 1,
                        client: client
                    )
                    return true
                }
            default:
                break
            }
        }

        let specializedResult: AIIMERimeResult?
        if hasMarkedText {
            switch rimeKey {
            case 0xff55:
                specializedResult = rimeSession.changeCandidatePageBackward(true)
            case 0xff56:
                specializedResult = rimeSession.changeCandidatePageBackward(false)
            default:
                specializedResult = nil
            }
        } else {
            specializedResult = nil
        }

        let result: AIIMERimeResult
        if let specializedResult, specializedResult.handled {
            result = specializedResult
        } else {
            result = rimeSession.processKey(rimeKey, modifiers: modifiers)
        }
        guard let client = sender as? IMKTextInput else {
            Self.logger.error("Input client does not conform to IMKTextInput")
            return false
        }

        return applyRimeResult(result, client: client)
    }

    private func syncRimeSchemaIfNeeded() {
        guard currentPreedit.isEmpty, !hasMarkedText else { return }
        let requestedIdentifier = AIIMEPreferences.pinyinSnapshot
            .fuzzyMode.schemaIdentifier
        guard requestedIdentifier != activeRimeSchemaIdentifier else { return }
        if rimeSession.selectSchemaIdentifier(requestedIdentifier) {
            activeRimeSchemaIdentifier = requestedIdentifier
            Self.logger.notice(
                "Switched Rime schema to \(requestedIdentifier, privacy: .public)"
            )
        } else {
            Self.logger.error(
                "Unable to switch Rime schema to \(requestedIdentifier, privacy: .public)"
            )
        }
    }

    private func applyRimeResult(
        _ result: AIIMERimeResult,
        client: any IMKTextInput
    ) -> Bool {
        guard result.handled else {
            return false
        }
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)

        currentPreedit = result.preedit
        currentLocalCandidates = result.candidates
        currentLocalHighlightedIndex = result.highlightedCandidateIndex
        rebuildDisplayCandidates()

        if let commitText = result.commitText, !commitText.isEmpty {
            client.insertText(
                commitText,
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            hasMarkedText = false
            currentPreedit = ""
            currentLocalCandidates = []
            currentLocalHighlightedIndex = 0
            currentDisplayCandidates = []
            currentDisplayHighlightedIndex = 0
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
            Self.logger.notice("Committed text=\(commitText, privacy: .public)")
        }

        updateMarkedText(result.preedit, client: client)
        if !currentDisplayCandidates.isEmpty {
            Self.logger.debug(
                "Candidates=\(result.candidates.joined(separator: " | "), privacy: .public)"
            )
            showLocalCandidates(client: client)
            startAutomaticAICandidate(client: client)
            startAutomaticTranslationEnrichment(client: client)
        } else {
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
        }
        return true
    }

    private func rebuildDisplayCandidates(
        preservingDisplayedSelection: Bool = false
    ) {
        let selectedSource = preservingDisplayedSelection
            && currentDisplayCandidates.indices.contains(
                currentDisplayHighlightedIndex
            )
            ? currentDisplayCandidates[currentDisplayHighlightedIndex].source
            : nil
        var values = currentLocalCandidates.enumerated().map { index, text in
            LocalDisplayCandidate(
                item: CandidateDisplayItem(
                    text: text,
                    comment: instantCandidateTranslation(for: text)
                ),
                source: .rime(index: index)
            )
        }

        var supplementalInsertionIndex = min(1, values.count)
        let rememberedCandidates = localCandidateMemory.suggestions(
            for: currentPreedit,
            limit: 2
        )
        for rememberedCandidate in rememberedCandidates {
            let key = Self.translationKey(rememberedCandidate)
            // Never disturb the best local engine candidate. If a remembered
            // value already exists later in Rime, promote that existing source
            // so selecting it continues to train Rime as well.
            if
                let first = values.first,
                Self.translationKey(first.item.text) == key
            {
                continue
            }
            let reusableIndex = values.indices.first { index in
                index >= 1
                    && Self.translationKey(values[index].item.text) == key
            }
            let candidate: LocalDisplayCandidate
            if let reusableIndex {
                let existing = values.remove(at: reusableIndex)
                candidate = LocalDisplayCandidate(
                    item: CandidateDisplayItem(
                        text: existing.item.text,
                        comment: instantCandidateTranslation(
                            for: existing.item.text
                        ) ?? existing.item.comment
                    ),
                    source: existing.source
                )
            } else {
                candidate = LocalDisplayCandidate(
                    item: CandidateDisplayItem(
                        text: rememberedCandidate,
                        comment: instantCandidateTranslation(
                            for: rememberedCandidate
                        )
                    ),
                    source: .memory(text: rememberedCandidate)
                )
            }
            let insertionIndex = min(supplementalInsertionIndex, values.count)
            values.insert(candidate, at: insertionIndex)
            supplementalInsertionIndex = insertionIndex + 1
        }

        let englishMatch = MainActor.assumeIsolated {
            englishWordRecognizer.match(
                preedit: currentPreedit,
                dictionary: localTranslationDictionary
            )
        }
        if let englishMatch,
            !values.contains(where: {
                $0.item.text.localizedCaseInsensitiveCompare(englishMatch.word)
                    == .orderedSame
            })
        {
            let insertionIndex = min(supplementalInsertionIndex, values.count)
            values.insert(
                LocalDisplayCandidate(
                    item: CandidateDisplayItem(
                        text: englishMatch.word,
                        comment: instantCandidateTranslation(
                            for: englishMatch.word
                        ) ?? englishMatch.comment
                    ),
                    source: .english(word: englishMatch.word)
                ),
                at: insertionIndex
            )
            Self.logger.notice(
                "Recognized local English candidate=\(englishMatch.word, privacy: .public)"
            )
        }

        if let automaticAICandidate, !values.isEmpty {
            let key = Self.translationKey(automaticAICandidate)
            let insertionIndex = min(
                AICandidatePlacementPolicy.fixedPosition - 1,
                values.count
            )
            // Keep the first local candidate before the fixed AI slot unchanged.
            // A matching later Rime candidate can move into the slot and keep
            // its source, so selecting it still contributes to user learning.
            let reusableIndex = values.indices.first { index in
                index >= insertionIndex
                    && Self.translationKey(values[index].item.text) == key
            }
            let candidate: LocalDisplayCandidate
            if let reusableIndex {
                let existing = values.remove(at: reusableIndex)
                candidate = LocalDisplayCandidate(
                    item: CandidateDisplayItem(
                        text: existing.item.text,
                        comment: instantCandidateTranslation(
                            for: existing.item.text
                        ) ?? existing.item.comment,
                        badge: .ni
                    ),
                    source: existing.source
                )
            } else {
                candidate = LocalDisplayCandidate(
                    item: CandidateDisplayItem(
                        text: automaticAICandidate,
                        comment: instantCandidateTranslation(
                            for: automaticAICandidate
                        ),
                        badge: .ni
                    ),
                    source: .ai(text: automaticAICandidate)
                )
            }
            values.insert(candidate, at: min(insertionIndex, values.count))
        }

        let limit = AIIMEPreferences.candidateSnapshot.count
        currentDisplayCandidates = Array(values.prefix(limit))
        if
            let selectedSource,
            let preservedIndex = currentDisplayCandidates.firstIndex(where: {
                $0.source == selectedSource
            })
        {
            currentDisplayHighlightedIndex = preservedIndex
            return
        }
        currentDisplayHighlightedIndex = currentDisplayCandidates.firstIndex {
            if case let .rime(index) = $0.source {
                return index == currentLocalHighlightedIndex
            }
            return false
        } ?? 0
    }

    private func instantCandidateTranslation(for source: String) -> String? {
        resolvedCandidateTranslation(for: source)?.text
    }

    private func resolvedCandidateTranslation(
        for source: String
    ) -> ResolvedCandidateTranslation? {
        guard AIIMEPreferences.aiSnapshot.translationEnabled else {
            return nil
        }
        let sources = [
            (
                translationMemory.suggestions(for: source, limit: 1),
                false
            ),
            (
                localTranslationDictionary.curatedSuggestions(
                    for: source,
                    limit: 1
                ),
                false
            ),
            (
                translationCache.suggestions(for: source, limit: 1),
                false
            ),
            (
                localTranslationDictionary.fallbackSuggestions(
                    for: source,
                    limit: 1
                ),
                true
            ),
        ]
        let sourceKey = Self.translationKey(source)
        for (values, isProvisional) in sources {
            for value in values {
                let normalized = value.trimmingCharacters(
                    in: .whitespacesAndNewlines
                )
                if
                    !normalized.isEmpty,
                    Self.translationKey(normalized) != sourceKey
                {
                    return ResolvedCandidateTranslation(
                        text: String(normalized.prefix(96)),
                        isProvisional: isProvisional
                    )
                }
            }
        }
        return nil
    }

    private func showLocalCandidates(client: any IMKTextInput) {
        guard !currentPreedit.isEmpty, !currentDisplayCandidates.isEmpty else {
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
            return
        }
        let caretRect = caretRect(client: client, preedit: currentPreedit)
        let candidateWindow = candidateWindow
        let preedit = currentPreedit
        let items = currentDisplayCandidates.map(\.item)
        let highlightedIndex = currentDisplayHighlightedIndex
        MainActor.assumeIsolated {
            candidateWindow.show(
                preedit: preedit,
                items: items,
                highlightedIndex: highlightedIndex,
                caretRect: caretRect,
                actionHint: automaticAICandidateHint
            )
        }
    }

    private func startAutomaticTranslationEnrichment(
        client: any IMKTextInput
    ) {
        let preferences = AIIMEPreferences.aiSnapshot
        guard
            !suppressAutomaticServicesForDiagnostics,
            preferences.translationEnabled,
            !currentPreedit.isEmpty
        else {
            return
        }
        var seen = Set<String>()
        let targets = currentDisplayCandidates.compactMap { candidate -> String? in
            let value = candidate.item.text
            let key = Self.translationKey(value)
            let resolution = resolvedCandidateTranslation(for: value)
            let shouldEnrich = resolution?.isProvisional ?? true
            guard
                !key.isEmpty,
                seen.insert(key).inserted,
                shouldEnrich
            else {
                return nil
            }
            return value
        }
        guard !targets.isEmpty else { return }

        let useSystemTranslation = preferences.systemTranslationEnabled
            && SystemTranslationService.isAvailable
        var remoteConfiguration: AIServiceConfiguration?
        if
            preferences.allowed,
            preferences.automaticTranslationNetworkEnabled,
            automaticAICandidateIdentifier == nil
        {
            do {
                let apiKey = try AIIMEKeychain.readAPIKey()
                let configuration = AIServiceConfiguration(
                    endpoint: preferences.endpoint,
                    model: preferences.model,
                    apiKey: apiKey,
                    requiresAPIKey: preferences.provider.requiresAPIKey
                )
                try configuration.validate()
                remoteConfiguration = configuration
            } catch {
                remoteConfiguration = nil
            }
        }
        guard useSystemTranslation || remoteConfiguration != nil else {
            return
        }

        let composition = currentPreedit
        let requestIdentifier = UUID()
        automaticTranslationIdentifier = requestIdentifier
        automaticTranslationClient = client
        automaticTranslationTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 140_000_000)
                if useSystemTranslation {
                    await SystemTranslationService.translateInstalledLanguages(
                        targets
                    ) { [weak self] source, translation in
                        guard !Task.isCancelled else { return }
                        self?.translationCache.store(
                            source: source,
                            translation: translation
                        )
                        await MainActor.run { [weak self] in
                            self?.refreshAutomaticTranslation(
                                requestIdentifier,
                                composition: composition,
                                source: source
                            )
                        }
                    }
                }

                if let remoteConfiguration, let strongSelf = self {
                    let missingTargets = targets.filter { source in
                        strongSelf.translationCache.suggestions(
                            for: source,
                            limit: 1
                        ).isEmpty
                            && strongSelf.translationFailureCache.shouldRetry(
                                source
                            )
                    }
                    if !missingTargets.isEmpty {
                        let service = OpenAICompatibleClient(
                            configuration: remoteConfiguration,
                            timeout: 12
                        )
                        do {
                            let response = try await service.complete(
                                messages: AIPageTranslationGenerator.messages(
                                    texts: missingTargets
                                )
                            )
                            let translations = try AIPageTranslationGenerator
                                .translations(
                                    from: response,
                                    requestedTexts: missingTargets
                                )
                            try Task.checkCancellation()
                            let returnedKeys = Set(translations.map {
                                Self.translationKey($0.source)
                            })
                            for item in translations {
                                strongSelf.translationFailureCache.recordSuccess(
                                    item.source
                                )
                                strongSelf.translationCache.store(
                                    source: item.source,
                                    translation: item.translation
                                )
                                await MainActor.run { [weak strongSelf] in
                                    strongSelf?.refreshAutomaticTranslation(
                                        requestIdentifier,
                                        composition: composition,
                                        source: item.source
                                    )
                                }
                            }
                            for source in missingTargets where !returnedKeys
                                .contains(Self.translationKey(source))
                            {
                                strongSelf.translationFailureCache.recordFailure(
                                    source
                                )
                            }
                        } catch is CancellationError {
                            throw CancellationError()
                        } catch {
                            for source in missingTargets {
                                strongSelf.translationFailureCache.recordFailure(
                                    source
                                )
                            }
                            Self.logger.debug(
                                "Automatic page translation did not return usable results"
                            )
                        }
                    }
                }
                await MainActor.run { [weak self] in
                    self?.finishAutomaticTranslation(requestIdentifier)
                }
            } catch is CancellationError {
                return
            } catch {
                Self.logger.debug(
                    "Automatic candidate translation did not return a result"
                )
                await MainActor.run { [weak self] in
                    self?.finishAutomaticTranslation(requestIdentifier)
                }
            }
        }
    }

    private func refreshAutomaticTranslation(
        _ requestIdentifier: UUID,
        composition: String,
        source: String
    ) {
        guard
            automaticTranslationIdentifier == requestIdentifier,
            currentPreedit == composition,
            currentDisplayCandidates.contains(where: {
                Self.translationKey($0.item.text)
                    == Self.translationKey(source)
            }),
            let client = automaticTranslationClient
        else {
            return
        }
        guard let resolution = resolvedCandidateTranslation(for: source) else {
            return
        }
        let sourceKey = Self.translationKey(source)
        var didChange = false
        currentDisplayCandidates = currentDisplayCandidates.map { candidate in
            guard Self.translationKey(candidate.item.text) == sourceKey else {
                return candidate
            }
            didChange = didChange || candidate.item.comment != resolution.text
            return LocalDisplayCandidate(
                item: CandidateDisplayItem(
                    text: candidate.item.text,
                    comment: resolution.text,
                    badge: candidate.item.badge
                ),
                source: candidate.source
            )
        }
        if didChange, isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        Self.logger.notice(
            "Automatic candidate translation enriched source=\(source, privacy: .public)"
        )
    }

    private func cancelAutomaticTranslation() {
        automaticTranslationTask?.cancel()
        automaticTranslationTask = nil
        automaticTranslationIdentifier = nil
        automaticTranslationClient = nil
    }

    private func finishAutomaticTranslation(_ requestIdentifier: UUID) {
        guard automaticTranslationIdentifier == requestIdentifier else {
            return
        }
        automaticTranslationTask = nil
        automaticTranslationIdentifier = nil
        automaticTranslationClient = nil
    }

    private func startAutomaticAICandidate(client: any IMKTextInput) {
        let preferences = AIIMEPreferences.aiSnapshot
        guard
            !suppressAutomaticServicesForDiagnostics,
            preferences.allowed,
            preferences.candidateReferenceEnabled,
            !currentPreedit.isEmpty
        else {
            return
        }

        let configuration: AIServiceConfiguration
        do {
            configuration = AIServiceConfiguration(
                endpoint: preferences.endpoint,
                model: preferences.model,
                apiKey: try AIIMEKeychain.readAPIKey(),
                requiresAPIKey: preferences.provider.requiresAPIKey
            )
            try configuration.validate()
        } catch {
            let reason = error.localizedDescription
            automaticAICandidateHint = "Ni AI 未配置"
            if isAIOverlayIdle {
                showLocalCandidates(client: client)
            }
            Self.logger.debug(
                "Automatic AI candidate skipped reason=\(reason, privacy: .public)"
            )
            return
        }

        let composition = currentPreedit
        let localCandidates: [String]
        switch preferences.contextScope {
        case .none:
            localCandidates = []
        case .composition, .currentSentence:
            localCandidates = currentDisplayCandidates.map(\.item.text)
        }
        let signature = automaticCandidateSignature(
            composition: composition,
            localCandidates: localCandidates,
            configuration: configuration
        )
        if let cached = cachedAutomaticCandidate(for: signature) {
            automaticAICandidate = cached
            automaticAICandidateHint = nil
            rebuildDisplayCandidates(preservingDisplayedSelection: true)
            if isAIOverlayIdle {
                showLocalCandidates(client: client)
            }
            Self.logger.notice("Automatic AI candidate cache hit")
            return
        }

        let requestIdentifier = UUID()
        automaticAICandidateIdentifier = requestIdentifier
        automaticAICandidateClient = client
        automaticAICandidateHint = "Ni AI 生成中…"
        if isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        let messages = AICandidateGenerator.messages(
            pinyin: composition,
            localCandidates: localCandidates,
            suggestionCount: 1
        )
        let service = OpenAICompatibleClient(
            configuration: configuration,
            timeout: 12
        )
        automaticAICandidateTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: 280_000_000)
                let startedAt = Date()
                let response = try await service.complete(messages: messages)
                try Task.checkCancellation()
                guard let generated = try AICandidateGenerator.suggestions(
                    from: response,
                    limit: 1
                ).first else {
                    throw AIClientError.emptySuggestions
                }
                await MainActor.run { [weak self] in
                    self?.finishAutomaticAICandidate(
                        requestIdentifier,
                        composition: composition,
                        signature: signature,
                        generated: generated,
                        elapsed: Date().timeIntervalSince(startedAt)
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let reason = error.localizedDescription
                await MainActor.run { [weak self] in
                    self?.failAutomaticAICandidate(
                        requestIdentifier,
                        reason: reason
                    )
                }
            }
        }
    }

    private func finishAutomaticAICandidate(
        _ requestIdentifier: UUID,
        composition: String,
        signature: String,
        generated: String,
        elapsed: TimeInterval
    ) {
        guard
            automaticAICandidateIdentifier == requestIdentifier,
            currentPreedit == composition,
            AIIMEPreferences.aiSnapshot.allowed,
            AIIMEPreferences.aiSnapshot.candidateReferenceEnabled,
            let client = automaticAICandidateClient
        else {
            return
        }
        automaticAICandidateTask = nil
        automaticAICandidateIdentifier = nil
        automaticAICandidateClient = nil
        automaticAICandidate = generated
        automaticAICandidateHint = nil
        storeAutomaticCandidate(generated, for: signature)
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        if isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        cancelAutomaticTranslation()
        startAutomaticTranslationEnrichment(client: client)
        Self.logger.notice(
            "Automatic AI candidate inserted elapsed=\(elapsed, format: .fixed(precision: 2))s"
        )
    }

    private func failAutomaticAICandidate(
        _ requestIdentifier: UUID,
        reason: String
    ) {
        guard automaticAICandidateIdentifier == requestIdentifier else {
            return
        }
        let client = automaticAICandidateClient
        automaticAICandidateTask = nil
        automaticAICandidateIdentifier = nil
        automaticAICandidateClient = nil
        automaticAICandidateHint = "Ni AI 暂未返回"
        if let client, isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        cancelAutomaticTranslation()
        if let client, !currentPreedit.isEmpty {
            startAutomaticTranslationEnrichment(client: client)
        }
        Self.logger.debug(
            "Automatic AI candidate failed reason=\(reason, privacy: .public)"
        )
    }

    private func cancelAutomaticAICandidate(clearCandidate: Bool) {
        automaticAICandidateTask?.cancel()
        automaticAICandidateTask = nil
        automaticAICandidateIdentifier = nil
        automaticAICandidateClient = nil
        if clearCandidate {
            automaticAICandidate = nil
            automaticAICandidateHint = nil
        }
    }

    private func automaticCandidateSignature(
        composition: String,
        localCandidates: [String],
        configuration: AIServiceConfiguration
    ) -> String {
        ([
            "intent-v3",
            Self.translationKey(configuration.endpoint),
            Self.translationKey(configuration.model),
            Self.translationKey(composition),
        ] + localCandidates.prefix(6).map {
            Self.translationKey($0)
        }).joined(separator: "\u{1f}")
    }

    private func cachedAutomaticCandidate(for signature: String) -> String? {
        if let value = automaticAICandidateCache[signature] {
            automaticAICandidateCacheOrder.removeAll { $0 == signature }
            automaticAICandidateCacheOrder.append(signature)
            return value
        }
        guard let value = automaticAICandidateCacheStore.candidate(
            for: signature
        ) else {
            return nil
        }
        automaticAICandidateCache[signature] = value
        automaticAICandidateCacheOrder.append(signature)
        return value
    }

    private func storeAutomaticCandidate(
        _ candidate: String,
        for signature: String
    ) {
        automaticAICandidateCache[signature] = candidate
        automaticAICandidateCacheStore.store(
            signature: signature,
            candidate: candidate
        )
        automaticAICandidateCacheOrder.removeAll { $0 == signature }
        automaticAICandidateCacheOrder.append(signature)
        while automaticAICandidateCacheOrder.count > 80 {
            let expired = automaticAICandidateCacheOrder.removeFirst()
            automaticAICandidateCache.removeValue(forKey: expired)
        }
    }

    private var isAIOverlayIdle: Bool {
        if case .idle = aiOverlay {
            return true
        }
        return false
    }

    private func moveDisplayHighlight(
        by delta: Int,
        client: any IMKTextInput
    ) {
        guard !currentDisplayCandidates.isEmpty else { return }
        currentDisplayHighlightedIndex = min(
            max(currentDisplayHighlightedIndex + delta, 0),
            currentDisplayCandidates.count - 1
        )
        if case let .rime(index) = currentDisplayCandidates[
            currentDisplayHighlightedIndex
        ].source {
            currentLocalHighlightedIndex = index
        }
        showLocalCandidates(client: client)
    }

    private func selectCurrentDisplayCandidate(
        client: any IMKTextInput
    ) -> Bool {
        selectDisplayCandidate(
            at: currentDisplayHighlightedIndex,
            client: client
        )
    }

    private func selectDisplayCandidate(
        at index: Int,
        client: any IMKTextInput
    ) -> Bool {
        guard currentDisplayCandidates.indices.contains(index) else {
            return false
        }
        switch currentDisplayCandidates[index].source {
        case let .rime(rimeIndex):
            let result = rimeSession.selectVisibleCandidate(at: rimeIndex)
            return applyRimeResult(result, client: client)
        case let .memory(text):
            rememberCandidateSelection(text)
            commitGeneratedCandidate(text, client: client)
            return true
        case let .english(word):
            commitEnglishCandidate(word, client: client)
            return true
        case let .ai(text):
            rememberCandidateSelection(text)
            commitGeneratedCandidate(text, client: client)
            return true
        }
    }

    private func commitEnglishCandidate(
        _ word: String,
        client: any IMKTextInput
    ) {
        rememberCandidateSelection(word)
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        client.insertText(
            word,
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        rimeSession.clear()
        hasMarkedText = false
        currentPreedit = ""
        currentLocalCandidates = []
        currentLocalHighlightedIndex = 0
        currentDisplayCandidates = []
        currentDisplayHighlightedIndex = 0
        resetAIOverlay(hideWindow: true)
        Self.logger.notice(
            "Committed local English candidate=\(word, privacy: .public)"
        )
    }

    private var highlightedDisplayText: String? {
        guard currentDisplayCandidates.indices.contains(
            currentDisplayHighlightedIndex
        ) else {
            return nil
        }
        switch currentDisplayCandidates[currentDisplayHighlightedIndex].source {
        case let .rime(index):
            return currentLocalCandidates.indices.contains(index)
                ? currentLocalCandidates[index]
                : nil
        case let .memory(text):
            return text
        case let .english(word):
            return word
        case let .ai(text):
            return text
        }
    }

    private func beginAIShortcut(
        translation: Bool,
        client: any IMKTextInput
    ) -> Bool {
        let preferences = AIIMEPreferences.aiSnapshot
        guard !currentPreedit.isEmpty else {
            return false
        }

        let requestKind: AIRequestKind
        if translation {
            guard preferences.translationEnabled else {
                return false
            }
            let source = highlightedDisplayText ?? currentPreedit
            Self.logger.notice(
                "Translation shortcut triggered source=\(source, privacy: .public)"
            )
            requestKind = .translation(source: source)
            aiInputClient = client
            generatedCandidates = localTranslationCandidates(for: source)
            translationAwaitsRemoteConfirmation = preferences.allowed
                && preferences.confirmBeforeSending

            if generatedCandidates.isEmpty {
                if translationAwaitsRemoteConfirmation {
                    aiOverlay = .confirmation(requestKind)
                } else {
                    aiOverlay = .loading(requestKind)
                }
            } else {
                showGeneratedCandidates(
                    for: requestKind,
                    client: client
                )
            }
            showAIOverlay(client: client)
            startTranslationPipeline(
                requestKind,
                includeRemote: preferences.allowed
                    && !preferences.confirmBeforeSending,
                client: client
            )
            return true
        } else {
            guard
                preferences.allowed,
                preferences.candidateReferenceEnabled
            else {
                return false
            }
            requestKind = .candidateReference
        }

        generatedCandidates = []
        if preferences.confirmBeforeSending {
            aiInputClient = client
            aiOverlay = .confirmation(requestKind)
            showAIOverlay(client: client)
        } else {
            startAIRequest(requestKind, client: client)
        }
        return true
    }

    private func handleAIOverlayKey(
        _ rimeKey: Int,
        modifiers: UInt,
        client: any IMKTextInput
    ) -> Bool? {
        switch aiOverlay {
        case .idle:
            return nil
        case let .confirmation(requestKind):
            switch rimeKey {
            case 0xff09:
                startAIRequest(requestKind, client: client)
                return true
            case 0xff1b:
                dismissAIOverlay(restoreLocalCandidates: true, client: client)
                return true
            default:
                dismissAIOverlay(restoreLocalCandidates: false, client: client)
                return nil
            }
        case .loading:
            if rimeKey == 0xff09 {
                return true
            }
            if rimeKey == 0xff1b {
                dismissAIOverlay(restoreLocalCandidates: true, client: client)
                return true
            }
            dismissAIOverlay(restoreLocalCandidates: false, client: client)
            return nil
        case let .message(requestKind, _):
            switch rimeKey {
            case 0xff09:
                startAIRequest(requestKind, client: client)
                return true
            case 0xff1b:
                dismissAIOverlay(restoreLocalCandidates: true, client: client)
                return true
            default:
                dismissAIOverlay(restoreLocalCandidates: false, client: client)
                return nil
            }
        case let .candidates(requestKind, candidates, highlightedIndex):
            switch rimeKey {
            case 0x31...0x39:
                let index = rimeKey - 0x31
                if candidates.indices.contains(index) {
                    selectAICandidate(
                        candidates[index],
                        requestKind: requestKind,
                        client: client
                    )
                }
                return true
            case 0x20:
                guard candidates.indices.contains(highlightedIndex) else {
                    return true
                }
                selectAICandidate(
                    candidates[highlightedIndex],
                    requestKind: requestKind,
                    client: client
                )
                return true
            case 0xff0d:
                guard candidates.indices.contains(highlightedIndex) else {
                    return true
                }
                selectAICandidate(
                    candidates[highlightedIndex],
                    requestKind: requestKind,
                    client: client
                )
                return AIIMEPreferences.quickSendEnabled
                    && modifiers == 0
                    ? false
                    : true
            case 0xff52, 0xff54:
                let delta = rimeKey == 0xff52 ? -1 : 1
                let newIndex = min(
                    max(highlightedIndex + delta, 0),
                    candidates.count - 1
                )
                aiOverlay = .candidates(
                    requestKind,
                    candidates,
                    highlightedIndex: newIndex
                )
                showAIOverlay(client: client)
                return true
            case 0xff09:
                startAIRequest(requestKind, client: client)
                return true
            case 0xff1b:
                dismissAIOverlay(restoreLocalCandidates: true, client: client)
                return true
            default:
                dismissAIOverlay(restoreLocalCandidates: false, client: client)
                return nil
            }
        }
    }

    private func startAIRequest(
        _ requestKind: AIRequestKind,
        client: any IMKTextInput
    ) {
        if case .translation = requestKind {
            translationAwaitsRemoteConfirmation = false
            startTranslationPipeline(
                requestKind,
                includeRemote: AIIMEPreferences.aiSnapshot.allowed,
                client: client
            )
            return
        }

        aiRequestTask?.cancel()
        aiRequestTask = nil
        aiRequestIdentifier = nil

        let preferences = AIIMEPreferences.aiSnapshot
        let apiKey: String
        do {
            apiKey = try AIIMEKeychain.readAPIKey()
        } catch {
            showAIMessage(
                requestKind,
                message: error.localizedDescription,
                client: client
            )
            return
        }

        let configuration = AIServiceConfiguration(
            endpoint: preferences.endpoint,
            model: preferences.model,
            apiKey: apiKey,
            requiresAPIKey: preferences.provider.requiresAPIKey
        )
        do {
            try configuration.validate()
        } catch {
            showAIMessage(
                requestKind,
                message: error.localizedDescription,
                client: client
            )
            return
        }

        let localCandidates: [String]
        switch preferences.contextScope {
        case .none:
            localCandidates = []
        case .composition, .currentSentence:
            localCandidates = currentLocalCandidates
        }
        let messages = AICandidateGenerator.messages(
            pinyin: currentPreedit,
            localCandidates: localCandidates,
            suggestionCount: 1
        )

        let composition = currentPreedit
        let requestIdentifier = UUID()
        aiRequestIdentifier = requestIdentifier
        aiInputClient = client
        aiOverlay = .loading(requestKind)
        showAIOverlay(client: client)
        Self.logger.notice(
            "User initiated an AI request kind=\(requestKind.title, privacy: .public)"
        )

        let service = OpenAICompatibleClient(
            configuration: configuration,
            timeout: 25
        )
        aiRequestTask = Task { [weak self] in
            do {
                let response = try await service.complete(messages: messages)
                try Task.checkCancellation()
                let suggestions = try AICandidateGenerator.suggestions(
                    from: response,
                    limit: 1
                )
                guard let generated = suggestions.first else {
                    throw AIClientError.emptySuggestions
                }
                await MainActor.run { [weak self] in
                    self?.finishAIRequest(
                        requestIdentifier,
                        composition: composition,
                        requestKind: requestKind,
                        generated: generated
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let message = String(error.localizedDescription.prefix(160))
                await MainActor.run { [weak self] in
                    self?.failAIRequest(
                        requestIdentifier,
                        composition: composition,
                        requestKind: requestKind,
                        message: message
                    )
                }
            }
        }
    }

    private func localTranslationCandidates(
        for source: String
    ) -> [AIGeneratedCandidate] {
        var result: [AIGeneratedCandidate] = []
        var seen = Set<String>()

        for value in translationMemory.suggestions(for: source, limit: 2) {
            let key = Self.translationKey(value)
            if seen.insert(key).inserted {
                result.append(AIGeneratedCandidate(text: value, badge: "忆"))
            }
        }
        for value in localTranslationDictionary.curatedSuggestions(
            for: source,
            limit: 2
        ) where result.count < 2 {
            let key = Self.translationKey(value)
            if seen.insert(key).inserted {
                result.append(AIGeneratedCandidate(text: value, badge: "词"))
            }
        }
        for value in translationCache.suggestions(
            for: source,
            limit: 2
        ) where result.count < 2 {
            let key = Self.translationKey(value)
            if seen.insert(key).inserted {
                result.append(AIGeneratedCandidate(text: value, badge: "缓"))
            }
        }
        for value in localTranslationDictionary.fallbackSuggestions(
            for: source,
            limit: 1
        ) where result.count < 2 {
            let key = Self.translationKey(value)
            if seen.insert(key).inserted {
                result.append(AIGeneratedCandidate(text: value, badge: "典"))
            }
        }
        return result
    }

    private func startTranslationPipeline(
        _ requestKind: AIRequestKind,
        includeRemote: Bool,
        client: any IMKTextInput
    ) {
        guard case let .translation(source) = requestKind else { return }

        aiRequestTask?.cancel()
        aiRequestTask = nil
        aiRequestIdentifier = nil

        let preferences = AIIMEPreferences.aiSnapshot
        let useSystemTranslation = preferences.systemTranslationEnabled
            && SystemTranslationService.isAvailable
        var remoteConfiguration: AIServiceConfiguration?
        var remoteConfigurationError: String?
        if includeRemote {
            do {
                let apiKey = try AIIMEKeychain.readAPIKey()
                let configuration = AIServiceConfiguration(
                    endpoint: preferences.endpoint,
                    model: preferences.model,
                    apiKey: apiKey,
                    requiresAPIKey: preferences.provider.requiresAPIKey
                )
                try configuration.validate()
                remoteConfiguration = configuration
            } catch {
                remoteConfigurationError = String(
                    error.localizedDescription.prefix(160)
                )
            }
        }

        let composition = currentPreedit
        let requestIdentifier = UUID()
        let initialCandidates = generatedCandidates
        aiRequestIdentifier = requestIdentifier
        aiInputClient = client
        if generatedCandidates.isEmpty && !translationAwaitsRemoteConfirmation {
            aiOverlay = .loading(requestKind)
            showAIOverlay(client: client)
        }

        aiRequestTask = Task { [weak self] in
            var seen = Set(initialCandidates.map {
                Self.translationKey($0.text)
            })

            if useSystemTranslation, seen.count < 2 {
                let systemResult = await SystemTranslationService
                    .translateInstalledLanguage(source)
                guard !Task.isCancelled else { return }
                if
                    let systemResult,
                    seen.insert(Self.translationKey(systemResult)).inserted
                {
                    await MainActor.run { [weak self] in
                        self?.appendTranslationCandidate(
                            requestIdentifier,
                            composition: composition,
                            requestKind: requestKind,
                            candidate: AIGeneratedCandidate(
                                text: systemResult,
                                badge: "离"
                            )
                        )
                    }
                }
            }

            var pipelineError = remoteConfigurationError
            if
                includeRemote,
                seen.count < 2,
                let remoteConfiguration
            {
                do {
                    let service = OpenAICompatibleClient(
                        configuration: remoteConfiguration,
                        timeout: 18
                    )
                    let response = try await service.complete(
                        messages: AITranslationGenerator.messages(
                            text: source,
                            suggestionCount: 2 - seen.count
                        )
                    )
                    try Task.checkCancellation()
                    let translations = try AITranslationGenerator.translations(
                        from: response,
                        limit: 2 - seen.count
                    )
                    for translation in translations where seen.count < 2 {
                        guard seen.insert(
                            Self.translationKey(translation)
                        ).inserted else {
                            continue
                        }
                        await MainActor.run { [weak self] in
                            self?.appendTranslationCandidate(
                                requestIdentifier,
                                composition: composition,
                                requestKind: requestKind,
                                candidate: AIGeneratedCandidate(
                                    text: translation,
                                    badge: "AI"
                                )
                            )
                        }
                    }
                } catch is CancellationError {
                    return
                } catch {
                    pipelineError = String(
                        error.localizedDescription.prefix(160)
                    )
                }
            }

            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                self?.completeTranslationPipeline(
                    requestIdentifier,
                    composition: composition,
                    requestKind: requestKind,
                    errorMessage: pipelineError
                )
            }
        }
    }

    private func appendTranslationCandidate(
        _ requestIdentifier: UUID,
        composition: String,
        requestKind: AIRequestKind,
        candidate: AIGeneratedCandidate
    ) {
        guard
            aiRequestIdentifier == requestIdentifier,
            currentPreedit == composition,
            generatedCandidates.count < 2,
            let client = aiInputClient
        else {
            return
        }
        let key = Self.translationKey(candidate.text)
        guard !generatedCandidates.contains(where: {
            Self.translationKey($0.text) == key
        }) else {
            return
        }
        generatedCandidates.append(candidate)
        showGeneratedCandidates(for: requestKind, client: client)
        showAIOverlay(client: client)
    }

    private func completeTranslationPipeline(
        _ requestIdentifier: UUID,
        composition: String,
        requestKind: AIRequestKind,
        errorMessage: String?
    ) {
        guard
            aiRequestIdentifier == requestIdentifier,
            currentPreedit == composition,
            let client = aiInputClient
        else {
            return
        }
        aiRequestTask = nil
        aiRequestIdentifier = nil

        if !generatedCandidates.isEmpty {
            showGeneratedCandidates(for: requestKind, client: client)
        } else if translationAwaitsRemoteConfirmation {
            aiOverlay = .confirmation(requestKind)
        } else if let errorMessage {
            aiOverlay = .message(requestKind, errorMessage)
        } else {
            aiOverlay = .message(
                requestKind,
                "本地没有匹配结果；可安装系统语言包或开启 AI 补充"
            )
        }
        showAIOverlay(client: client)
    }

    private func finishAIRequest(
        _ requestIdentifier: UUID,
        composition: String,
        requestKind: AIRequestKind,
        generated: String
    ) {
        guard
            aiRequestIdentifier == requestIdentifier,
            currentPreedit == composition,
            let client = aiInputClient
        else {
            return
        }
        aiRequestTask = nil
        aiRequestIdentifier = nil
        generatedCandidates = [AIGeneratedCandidate(
            text: generated,
            badge: requestKind.badge
        )]
        showGeneratedCandidates(for: requestKind, client: client)
        showAIOverlay(client: client)
        Self.logger.notice("AI request completed")
    }

    private func showGeneratedCandidates(
        for requestKind: AIRequestKind,
        client _: any IMKTextInput
    ) {
        let candidatePreferences = AIIMEPreferences.candidateSnapshot
        let preferredPosition: Int
        switch requestKind {
        case .candidateReference:
            preferredPosition = min(
                AICandidatePlacementPolicy.fixedPosition,
                candidatePreferences.count
            )
        case .translation:
            preferredPosition = 1
        }
        let mergedCandidates = AICandidateMerger.merge(
            localCandidates: currentLocalCandidates,
            generated: generatedCandidates,
            preferredPosition: preferredPosition,
            limit: candidatePreferences.count
        )
        let highlightedIndex = AICandidateMerger.highlightedIndex(
            in: mergedCandidates,
            localHighlightedIndex: currentLocalHighlightedIndex
        )
        aiOverlay = .candidates(
            requestKind,
            mergedCandidates,
            highlightedIndex: highlightedIndex
        )
    }

    private func failAIRequest(
        _ requestIdentifier: UUID,
        composition: String,
        requestKind: AIRequestKind,
        message: String
    ) {
        guard
            aiRequestIdentifier == requestIdentifier,
            currentPreedit == composition,
            let client = aiInputClient
        else {
            return
        }
        aiRequestTask = nil
        aiRequestIdentifier = nil
        aiOverlay = .message(requestKind, message)
        showAIOverlay(client: client)
        Self.logger.error("AI request failed")
    }

    private func showAIMessage(
        _ requestKind: AIRequestKind,
        message: String,
        client: any IMKTextInput
    ) {
        aiInputClient = client
        aiOverlay = .message(
            requestKind,
            String(message.prefix(160))
        )
        showAIOverlay(client: client)
    }

    private func showAIOverlay(client: any IMKTextInput) {
        let candidates: [String]
        let highlightedIndex: Int
        let showNumbersOverride: Bool?
        let title: String
        switch aiOverlay {
        case .idle:
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
            return
        case let .confirmation(requestKind):
            switch requestKind {
            case .candidateReference:
                let position = min(
                    AICandidatePlacementPolicy.fixedPosition,
                    AIIMEPreferences.candidateSnapshot.count
                )
                candidates = ["✦ 再按 Tab 获取 AI 候选（第 \(position) 位）"]
            case let .translation(source):
                candidates = ["译 再按 Tab 联网补充「\(String(source.prefix(18)))」"]
            }
            highlightedIndex = -1
            showNumbersOverride = false
            title = requestKind.title
        case let .loading(requestKind):
            candidates = ["\(requestKind.badge) \(requestKind.title)正在生成…"]
            highlightedIndex = -1
            showNumbersOverride = false
            title = requestKind.title
        case let .candidates(requestKind, values, index):
            candidates = values.map(\.title)
            highlightedIndex = index
            showNumbersOverride = nil
            if case .translation = requestKind,
                translationAwaitsRemoteConfirmation
            {
                title = "翻译 · Tab 联网补充"
            } else {
                title = requestKind.title
            }
        case let .message(requestKind, message):
            candidates = ["\(requestKind.badge) \(requestKind.title)：\(message)"]
            highlightedIndex = -1
            showNumbersOverride = false
            title = requestKind.title
        }

        let caretRect = caretRect(client: client, preedit: currentPreedit)
        let candidateWindow = candidateWindow
        let preedit = "\(currentPreedit)  ·  \(title)"
        MainActor.assumeIsolated {
            candidateWindow.show(
                preedit: preedit,
                candidates: candidates,
                highlightedIndex: highlightedIndex,
                caretRect: caretRect,
                showNumbersOverride: showNumbersOverride
            )
        }
    }

    private func selectAICandidate(
        _ candidate: AIMergedCandidate,
        requestKind: AIRequestKind,
        client: any IMKTextInput
    ) {
        switch candidate.source {
        case let .generated(text):
            rememberTranslationIfNeeded(requestKind, selectedText: text)
            if case .candidateReference = requestKind {
                rememberCandidateSelection(text)
            }
            commitGeneratedCandidate(text, client: client)
        case let .local(index):
            if currentLocalCandidates.indices.contains(index) {
                rememberTranslationIfNeeded(
                    requestKind,
                    selectedText: currentLocalCandidates[index]
                )
            }
            resetAIOverlay(hideWindow: false)
            let result = rimeSession.selectVisibleCandidate(at: index)
            _ = applyRimeResult(result, client: client)
        }
    }

    private func rememberTranslationIfNeeded(
        _ requestKind: AIRequestKind,
        selectedText: String
    ) {
        guard case let .translation(source) = requestKind else { return }
        let selectedKey = Self.translationKey(selectedText)
        guard generatedCandidates.contains(where: {
            Self.translationKey($0.text) == selectedKey
        }) else {
            return
        }
        translationMemory.record(source: source, translation: selectedText)
    }

    private func rememberCandidateSelection(_ text: String) {
        localCandidateMemory.record(
            composition: currentPreedit,
            candidate: text
        )
    }

    private func commitGeneratedCandidate(
        _ candidate: String,
        client: any IMKTextInput
    ) {
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        client.insertText(
            candidate,
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        rimeSession.clear()
        hasMarkedText = false
        currentPreedit = ""
        currentLocalCandidates = []
        currentLocalHighlightedIndex = 0
        currentDisplayCandidates = []
        currentDisplayHighlightedIndex = 0
        resetAIOverlay(hideWindow: true)
        Self.logger.notice("Committed a generated AI candidate")
    }

    private func dismissAIOverlay(
        restoreLocalCandidates: Bool,
        client: any IMKTextInput
    ) {
        resetAIOverlay(hideWindow: true)
        guard restoreLocalCandidates, !currentDisplayCandidates.isEmpty else {
            return
        }
        showLocalCandidates(client: client)
    }

    private func resetAIOverlay(hideWindow: Bool) {
        aiRequestTask?.cancel()
        aiRequestTask = nil
        aiRequestIdentifier = nil
        aiInputClient = nil
        generatedCandidates = []
        translationAwaitsRemoteConfirmation = false
        aiOverlay = .idle
        if hideWindow {
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
        }
    }

    private func updateMarkedText(_ text: String, client: IMKTextInput) {
        guard !text.isEmpty || hasMarkedText else {
            return
        }
        client.setMarkedText(
            text,
            selectionRange: NSRange(location: text.utf16.count, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        hasMarkedText = !text.isEmpty
    }

    private func clearComposition(client sender: Any?) {
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        resetAIOverlay(hideWindow: false)
        rimeSession.clear()
        currentPreedit = ""
        currentLocalCandidates = []
        currentLocalHighlightedIndex = 0
        currentDisplayCandidates = []
        currentDisplayHighlightedIndex = 0
        let candidateWindow = candidateWindow
        MainActor.assumeIsolated {
            candidateWindow.hide()
        }
        guard hasMarkedText, let client = sender as? IMKTextInput else {
            hasMarkedText = false
            return
        }
        updateMarkedText("", client: client)
    }

    private func caretRect(
        client: IMKTextInput,
        preedit: String
    ) -> NSRect {
        var lineRect = NSRect.zero
        let index = max(preedit.utf16.count - 1, 0)
        _ = client.attributes(
            forCharacterIndex: index,
            lineHeightRectangle: &lineRect
        )
        return lineRect
    }

    private static func rimeModifiers(for flags: NSEvent.ModifierFlags) -> Int {
        var result = 0
        if flags.contains(.shift) { result |= 1 << 0 }
        if flags.contains(.capsLock) { result |= 1 << 1 }
        if flags.contains(.control) { result |= 1 << 2 }
        if flags.contains(.option) { result |= 1 << 3 }
        if flags.contains(.command) { result |= 1 << 26 }
        return result
    }

    private static func shouldPassThroughToClient(
        _ flags: NSEvent.ModifierFlags
    ) -> Bool {
        !flags.intersection([.command, .control, .option]).isEmpty
    }

    private static func translationKey(_ value: String) -> String {
        value
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .folding(options: [.caseInsensitive, .widthInsensitive], locale: nil)
            .lowercased()
    }

    private static func containsCJK(_ value: String) -> Bool {
        value.unicodeScalars.contains { scalar in
            (0x3400...0x4DBF).contains(scalar.value)
                || (0x4E00...0x9FFF).contains(scalar.value)
                || (0xF900...0xFAFF).contains(scalar.value)
        }
    }

    private func preferredRimeKey(
        keyCode: UInt16,
        characters: String?
    ) -> Int? {
        if hasMarkedText, let characters {
            let shortcuts = AIIMEPreferences.candidateSnapshot
            if characters == shortcuts.previousPageKey {
                return 0xff55 // Page Up
            }
            if characters == shortcuts.nextPageKey {
                return 0xff56 // Page Down
            }
        }
        return Self.rimeKey(keyCode: keyCode, characters: characters)
    }

    private static func rimeKey(
        keyCode: UInt16,
        characters: String?
    ) -> Int? {
        switch keyCode {
        case 36, 76:
            return 0xff0d // Return
        case 48:
            return 0xff09 // Tab
        case 51:
            return 0xff08 // Backspace
        case 53:
            return 0xff1b // Escape
        case 123:
            return 0xff51 // Left
        case 124:
            return 0xff53 // Right
        case 125:
            return 0xff54 // Down
        case 126:
            return 0xff52 // Up
        default:
            guard let scalar = characters?.unicodeScalars.first,
                scalar.isASCII
            else {
                return nil
            }
            switch scalar.value {
            case 0x08, 0x7f:
                return 0xff08 // Backspace / Delete
            case 0x09, 0x19:
                return 0xff09 // Tab / Backtab from text callbacks
            case 0x0a, 0x0d:
                return 0xff0d // Return
            case 0x1b:
                return 0xff1b // Escape
            default:
                return Int(scalar.value)
            }
        }
    }
}
