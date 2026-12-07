@preconcurrency import AppKit
import AIIMEAI
import AIIMELocalModels
import AIIMEBridge
import AIIMEDiagnostics
import AIIMEInputControllerShim
import Carbon.HIToolbox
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
    case correction(text: String)
    case memory(text: String)
    case english(word: String)
    case multilingual(text: String)
    case ai(text: String)
    case smart(SmartCandidateAction)
}

private struct LocalDisplayCandidate {
    let item: CandidateDisplayItem
    let source: LocalCandidateSource
}

private struct ResolvedCandidateTranslation {
    let text: String
    let isProvisional: Bool
}

private enum TranslationInputBackend: Equatable, Sendable {
    case system
    case remote
}

private struct TranslationInputOutcome: Sendable {
    let text: String
    let backend: TranslationInputBackend
}

private enum InlineTranslationPreparationResult {
    case animationReady
    case keyboardSelectionRequired(InlineTranslationKeyboardSelectionRequest)
    case permissionRequired
    case unsupported
}

private final class TranslationInputModeCoordinator: @unchecked Sendable {
    static let shared = TranslationInputModeCoordinator()

    private let lock = NSLock()
    private var enabled = false

    var isEnabled: Bool {
        lock.lock()
        defer { lock.unlock() }
        return enabled
    }

    @discardableResult
    func setEnabled(_ value: Bool) -> Bool {
        lock.lock()
        enabled = value
        lock.unlock()
        return value
    }

    @discardableResult
    func toggle() -> Bool {
        lock.lock()
        enabled.toggle()
        let value = enabled
        lock.unlock()
        return value
    }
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
    private var activePinyinPreferences: PinyinPreferencesSnapshot
    private let candidateWindow: CandidateWindowController
    private let localTranslationDictionary: LocalTranslationDictionary
    private let translationMemory: TranslationMemoryStore
    private let translationCache: TranslationCacheStore
    private let translationFailureCache = TranslationFailureCache()
    private let localCandidateMemory: LocalCandidateMemoryStore
    private let automaticAICandidateCacheStore: AICandidateCacheStore
    private let aiCandidateFeedback: AICandidateFeedbackStore
    private let englishWordRecognizer: EnglishWordRecognizer
    private let currentLocationAddressService: CurrentLocationAddressService
    private let marketQuoteService = MarketQuoteService()
    private let suppressAutomaticServicesForDiagnostics: Bool
    private var credentialObserver: NSObjectProtocol?
    private var localModelObserver: NSObjectProtocol?
    private var gridExpanded = false
    private static let expandGridKey = 0x11005d // Private command outside Unicode.
    private static let gridColumns = 6
    private var hasMarkedText = false
    private var currentPreedit = ""
    private var currentLocalCandidates: [String] = []
    private var currentLocalHighlightedIndex = 0
    private var currentDisplayCandidates: [LocalDisplayCandidate] = []
    private var currentDisplayHighlightedIndex = 0
    private var symbolPaletteVisible = false
    private var symbolPalettePageIndex = 0
    private var symbolPaletteHighlightedIndex = 0
    private var englishRawComposition = ""
    private var personalTokenBuffer = PersonalTokenLearningBuffer()
    private var personalExpectedSelection: NSRange?
    private var processingPersonalBatch = false
    private var englishDirectMode = false
    private var currentEnglishIntent = EnglishIntentStrength.none
    private var activeInputLanguage = NiInputLanguage.simplifiedChinese
    private var multilingualRawComposition = ""
    private var aiOverlay = AIOverlayState.idle
    private var aiRequestTask: Task<Void, Never>?
    private var aiRequestIdentifier: UUID?
    private var aiInputClient: (any IMKTextInput)?
    private var generatedCandidates: [AIGeneratedCandidate] = []
    private var translationAwaitsRemoteConfirmation = false
    private var automaticTranslationTask: Task<Void, Never>?
    private var automaticTranslationRetryTask: Task<Void, Never>?
    private var automaticTranslationRetryAttempt = 0
    private var automaticTranslationIdentifier: UUID?
    private var automaticTranslationClient: (any IMKTextInput)?
    private var automaticTranslationNeedsRefresh = false
    private var automaticAICandidateTask: Task<Void, Never>?
    private var automaticAICandidateIdentifier: UUID?
    private var automaticAICandidateClient: (any IMKTextInput)?
    private var automaticAICandidate: String?
    private var automaticAICandidateGloss: String?
    private var candidateInteractionLocked = false
    private var automaticAICandidateHint: String?
    private var currentSmartCandidateAction: SmartCandidateAction?
    private var currentSmartMarketQuote: SmartMarketQuote?
    private var currentSmartMarketQuoteError: String?
    private var smartMarketQuoteTask: Task<Void, Never>?
    private var smartMarketQuoteIdentifier: UUID?
    private var smartMarketQuoteClient: (any IMKTextInput)?
    private var smartLocationClient: (any IMKTextInput)?
    private let translationInputMode = TranslationInputModeCoordinator.shared
    private var translationInputSource = ""
    private var translationInputResult: String?
    private var translationInputIsLoading = false
    private var translationInputTask: Task<Void, Never>?
    private var translationInputRequestIdentifier: UUID?
    private var translationInputClient: (any IMKTextInput)?
    private var hasTranslationInputMarkedText = false
    private var inlineTranslationSource = ""
    private var inlineTranslationCurrentText: String?
    private var inlineTranslationTask: Task<Void, Never>?
    private var inlineTranslationRequestIdentifier: UUID?
    private var inlineTranslationClient: (any IMKTextInput)?
    private var inlineTranslationReplacementRange: NSRange?
    private var inlineTranslationInitialSelectionRange: NSRange?
    private var inlineTranslationSelectionPrefix = ""
    private var inlineTranslationSelectionSuffix = ""
    private var inlineTranslationSelectionWrapperIsValid = false
    private var inlineTranslationAnimationHasMarkedText = false
    private var hasInlineTranslationMarkedText = false
    private var inlineTranslationKeyboardSelectionToken:
        InlineTranslationSyntheticKeyCoordinator.Token?
    private var inlineTranslationKeyboardSelectionRequest:
        InlineTranslationKeyboardSelectionRequest?
    private var tripleSpaceGesture = TripleSpaceGesture()
    private var tripleSpaceFlushTask: Task<Void, Never>?
    private var tripleSpaceFlushIdentifier: UUID?
    private var tripleSpaceClient: (any IMKTextInput)?
    private var hasTripleSpaceMarkedText = false
    private var pendingInlineTranslationContext: InlineTranslationContext?
    private var pendingTripleSpaceReplacedSelection = false
    private var lastInputClient: (any IMKTextInput)?
    private var inputSourceObserver: NSObjectProtocol?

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
        activePinyinPreferences = AIIMEPreferences.pinyinSnapshot
        let initialSchemaIdentifier = activePinyinPreferences.schemaIdentifier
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
        if let diagnosticUserDataPath {
            localCandidateMemory = LocalCandidateMemoryStore(
                fileURL: URL(fileURLWithPath: diagnosticUserDataPath)
                    .appendingPathComponent("LocalCandidateMemory.json")
            )
        } else {
            localCandidateMemory = PersonalLexiconStore.shared
        }
        if let diagnosticUserDataPath {
            translationCache = TranslationCacheStore(
                fileURL: URL(fileURLWithPath: diagnosticUserDataPath)
                    .appendingPathComponent("TranslationCache.json")
            )
            automaticAICandidateCacheStore = AICandidateCacheStore(
                fileURL: URL(fileURLWithPath: diagnosticUserDataPath)
                    .appendingPathComponent("AICandidateCache.json")
            )
            aiCandidateFeedback = AICandidateFeedbackStore(
                fileURL: URL(fileURLWithPath: diagnosticUserDataPath)
                    .appendingPathComponent("AICandidateFeedback.json")
            )
        } else {
            translationCache = TranslationCacheStorage.shared
            automaticAICandidateCacheStore = AICandidateCacheStorage.shared
            aiCandidateFeedback = AICandidateFeedbackStorage.shared
        }
        englishWordRecognizer = MainActor.assumeIsolated {
            EnglishWordRecognizer()
        }
        currentLocationAddressService = MainActor.assumeIsolated {
            CurrentLocationAddressService()
        }
        candidateWindow = MainActor.assumeIsolated {
            // InputMethodKit may keep several controller sessions alive while
            // focus moves between editors. A process-wide panel lets an old
            // session's cleanup hide the active session's candidates, so each
            // session must own its panel.
            CandidateWindowController()
        }
        super.init()
        credentialObserver = NotificationCenter.default.addObserver(
            forName: AIIMEKeychain.credentialsDidLoad, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self, !self.suppressAutomaticServicesForDiagnostics,
                  !self.currentPreedit.isEmpty,
                  let client = self.lastInputClient else { return }
            if self.automaticAICandidateTask == nil {
                self.startAutomaticAICandidate(client: client)
            }
            if self.automaticTranslationTask == nil {
                self.startAutomaticTranslationEnrichment(client: client)
            }
        }
        localModelObserver = NotificationCenter.default.addObserver(
            forName: LocalModelConnection.didChange, object: nil, queue: .main
        ) { [weak self] _ in
            guard let self,
                  AIIMEPreferences.translationModelSource == .local else { return }
            self.cancelAutomaticTranslation()
            self.translationFailureCache.reset()
            guard !self.suppressAutomaticServicesForDiagnostics,
                  !self.currentPreedit.isEmpty,
                  let client = self.lastInputClient else { return }
            self.startAutomaticTranslationEnrichment(client: client)
            self.showLocalCandidates(client: client)
        }
        activeInputLanguage = AIIMEPreferences.inputLanguage
        inputSourceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name(
                kTISNotifySelectedKeyboardInputSourceChanged as String
            ),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.selectedInputSourceDidChange()
        }

        if rimeSession.ready {
            Self.logger.notice(
                "Input session ready, Rime version=\(self.rimeSession.version, privacy: .public)"
            )
        } else {
            Self.logger.error(
                "Rime initialization failed: \(self.rimeSession.errorMessage, privacy: .private)"
            )
        }
    }

    deinit {
        if let credentialObserver { NotificationCenter.default.removeObserver(credentialObserver) }
        if let localModelObserver { NotificationCenter.default.removeObserver(localModelObserver) }
        aiRequestTask?.cancel()
        automaticTranslationTask?.cancel()
        automaticTranslationRetryTask?.cancel()
        automaticAICandidateTask?.cancel()
        smartMarketQuoteTask?.cancel()
        translationInputTask?.cancel()
        inlineTranslationTask?.cancel()
        tripleSpaceFlushTask?.cancel()
        if let inputSourceObserver {
            DistributedNotificationCenter.default().removeObserver(
                inputSourceObserver
            )
        }
    }

    @objc(aiimeActivateWithClient:)
    func activate(client sender: Any?) {
        personalTokenBuffer.reset()
        personalExpectedSelection = nil
        inputSourceTrace.recordOnce(.firstActivation)
        if let client = sender as? IMKTextInput {
            adoptInputClient(client)
        }
        prepareAICandidateService()
        Self.logger.notice("Input method activated")
    }

    @objc(aiimeDeactivateWithClient:)
    func deactivate(client sender: Any?) {
        if let token = inlineTranslationKeyboardSelectionToken,
            InlineTranslationSyntheticKeyCoordinator.shared.isActive(token)
        {
            // Synthetic Shift+Left can make InputMethodKit rotate controller
            // sessions for a web editor. Keep the owner session alive until
            // the process-wide selection ticket has completed.
            Self.logger.debug(
                "Deferred inline translation cleanup during synthetic selection"
            )
            return
        }
        if let client = (sender as? IMKTextInput) ?? lastInputClient {
            commitPendingComposition(client: client)
        } else {
            clearComposition(client: nil)
        }
        personalTokenBuffer.reset()
        lastInputClient = nil
        Self.logger.notice("Input method deactivated")
    }

    @objc(aiimeCommitWithClient:)
    func commit(client sender: Any?) {
        if let client = (sender as? IMKTextInput) ?? lastInputClient {
            commitPendingComposition(client: client)
        } else {
            clearComposition(client: nil)
        }
    }

    @objc(aiimeRecognizedEventsForClient:)
    func recognizedEvents(client _: Any?) -> UInt {
        UInt(NSEvent.EventTypeMask.keyDown.rawValue)
    }

    @objc(aiimeVerifySyntheticSelectionPassThroughWithClient:)
    func verifySyntheticSelectionPassThrough(client sender: Any?) -> Bool {
        let coordinator = InlineTranslationSyntheticKeyCoordinator.shared
        let token = coordinator.begin(expectedCount: 1)
        defer { coordinator.end(token) }
        let handled = aiimeInputDetailed(
            nil,
            key: 123,
            modifiers: NSEvent.ModifierFlags.shift.rawValue,
            client: sender
        )
        return !handled && coordinator.allEventsConsumed(for: token)
    }

    @objc(aiimeHandleEvent:client:)
    func aiimeHandle(_ event: NSEvent?, client sender: Any?) -> Bool {
        guard let event, event.type == .keyDown, rimeSession.ready else {
            return false
        }

        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
        if InlineTranslationSyntheticKeyCoordinator.shared.consumeIfExpected(
            keyCode: event.keyCode,
            modifiers: flags,
            client: sender as AnyObject?
        ) {
            return false
        }
        if
            let client = sender as? IMKTextInput,
            matchesDirectInlineTranslationShortcut(
                characters: event.charactersIgnoringModifiers,
                keyCode: event.keyCode,
                modifiers: flags
            )
        {
            return handleDirectInlineTranslationShortcut(
                client: client,
                isRepeat: event.isARepeat
            )
        }
        if Self.shouldPassThroughToClient(flags) {
            personalTokenBuffer.invalidate()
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

        let modifiers = Self.rimeModifiers(for: flags)
        return processKey(
            rimeKey,
            modifiers: UInt(modifiers),
            client: sender,
            isRepeat: event.isARepeat
        )
    }

    @objc(aiimeInputText:client:)
    func aiimeInputSimple(_ string: String?, client sender: Any?) -> Bool {
        let liveFlags = NSEvent.modifierFlags
            .intersection(.deviceIndependentFlagsMask)
        if
            let client = sender as? IMKTextInput,
            matchesDirectInlineTranslationShortcut(
                characters: string,
                keyCode: nil,
                modifiers: liveFlags
            )
        {
            return handleDirectInlineTranslationShortcut(
                client: client,
                isRepeat: false
            )
        }
        if Self.shouldPassThroughToClient(liveFlags) {
            personalTokenBuffer.invalidate()
            Self.logger.debug(
                "Passing modified text input through to the client"
            )
            return false
        }
        guard rimeSession.ready, let string, !string.isEmpty else {
            return false
        }

        Self.logger.info("Received text length=\(string.utf16.count)")
        return processInputString(
            string,
            flags: liveFlags,
            client: sender
        )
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
        if InlineTranslationSyntheticKeyCoordinator.shared.consumeIfExpected(
            keyCode: UInt16(truncatingIfNeeded: keyCode),
            modifiers: eventFlags,
            client: sender as AnyObject?
        ) {
            return false
        }
        if
            let client = sender as? IMKTextInput,
            matchesDirectInlineTranslationShortcut(
                characters: string,
                keyCode: UInt16(truncatingIfNeeded: keyCode),
                modifiers: eventFlags
            )
        {
            return handleDirectInlineTranslationShortcut(
                client: client,
                isRepeat: false
            )
        }
        if Self.shouldPassThroughToClient(eventFlags) {
            personalTokenBuffer.invalidate()
            Self.logger.debug(
                "Passing unpacked modified key through to the client"
            )
            return false
        }
        guard rimeSession.ready else {
            return false
        }

        if keyCode == 0, let string, string.unicodeScalars.count > 1 {
            Self.logger.info("Received unpacked text length=\(string.utf16.count)")
            return processInputString(
                string,
                flags: eventFlags,
                client: sender
            )
        }

        guard let rimeKey = preferredRimeKey(
            keyCode: UInt16(truncatingIfNeeded: keyCode),
            characters: string
        ) else { return false }

        let modifiers = Self.rimeModifiers(for: eventFlags)
        return processKey(rimeKey, modifiers: UInt(modifiers), client: sender)
    }

    @objc(aiimeCommandNamed:client:)
    func aiimeCommand(_ selectorName: String, client sender: Any?) -> Bool {
        if InlineTranslationSyntheticKeyCoordinator.shared
            .consumeSelectionCommandIfExpected(
                selectorName,
                client: sender as AnyObject?
            )
        {
            return false
        }
        let rimeKey: Int
        var modifiers: UInt = 0
        switch selectorName {
        case "copy:", "cut:", "paste:", "selectAll:", "undo:", "redo:":
            personalTokenBuffer.invalidate()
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
        return processKey(rimeKey, modifiers: modifiers, client: sender)
    }

    @MainActor
    @objc(aiimeMenuForClient:)
    func aiimeMenu(client sender: Any?) -> NSMenu {
        // IMK requesting our menu is not proof that the native source row is visible.
        inputSourceTrace.recordOnce(.firstMenuRequest)
        if let client = sender as? IMKTextInput {
            lastInputClient = client
        }
        let menu = NSMenu(title: ProductBrand.displayName)
        menu.autoenablesItems = false
        let quick = menu.addItem(withTitle: "快捷设置…", action: #selector(showQuickSettings(_:)), keyEquivalent: "")
        quick.target = self
        menu.addItem(.separator())

        let settingsItem = NSMenuItem(
            title: "\(ProductBrand.displayName) 设置…",
            action: NSSelectorFromString("showPreferences:"),
            keyEquivalent: ","
        )
        settingsItem.keyEquivalentModifierMask = [.command]
        menu.addItem(settingsItem)

        let updateItem = NSMenuItem(
            title: "检查更新…",
            action: #selector(SoftwareUpdateController.checkForUpdates(_:)),
            keyEquivalent: ""
        )
        if !suppressAutomaticServicesForDiagnostics {
            updateItem.target = SoftwareUpdateController.shared
        }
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

    @MainActor @objc func showQuickSettings(_ sender: Any?) {
        DispatchQueue.main.async { [self] in
            let menu = quickSettingsMenu()
            menu.popUp(positioning: menu.items.first, at: NSEvent.mouseLocation, in: nil)
        }
    }

    // Keep the submenu tree in this process. The system input menu can
    // report the first child even when a different child was selected.
    @MainActor @objc func quickSettingsMenu() -> NSMenu {
        let menu = NSMenu(title: "Ni 快捷设置")
        let currentLanguage = AIIMEPreferences.inputLanguage
        let candidates = AIIMEPreferences.candidateSnapshot
        let translated = translationInputMode.isEnabled
        func addChoices(_ label: String, _ value: String, _ choices: [(String, Bool)]) {
            let submenu = NSMenu(title: label)
            submenu.autoenablesItems = false
            for (title, selected) in choices {
                let item = submenu.addItem(withTitle: title, action: #selector(performNiMenuCommand(_:)), keyEquivalent: "")
                item.target = self
                item.state = selected ? .on : .off
            }
            let parent = menu.addItem(withTitle: "\(label)：\(value)", action: nil, keyEquivalent: "")
            parent.submenu = submenu
        }
        addChoices("输入语言", currentLanguage.localizedTitle, NiInputLanguage.allCases.map { ($0.title, $0 == currentLanguage) })
        addChoices("持续翻译输入模式", translated ? "开" : "关", [("开", translated), ("关", !translated)])
        addChoices("候选排列", candidates.layout.title, CandidateLayout.allCases.map { ($0.title, $0 == candidates.layout) })
        addChoices("每页候选", "\(candidates.count) 个", (3...9).map { ("\($0) 个", $0 == candidates.count) })

        return menu
    }

    @MainActor @objc func performNiMenuCommand(_ item: NSMenuItem) {
        applyMenuChoice(title: item.title)
    }

    @MainActor @objc(aiimeApplyMenuTitle:)
    func applyMenuChoice(title: String) {
        if let language = NiInputLanguage.allCases.first(where: { $0.title == title }) {
            _ = setInputLanguage(language, client: lastInputClient)
        } else if let layout = CandidateLayout.allCases.first(where: { $0.title == title }) {
            setCandidatePreferences(layout: layout.rawValue, count: 0)
        } else if let count = (3...9).first(where: { "\($0) 个" == title }) {
            setCandidatePreferences(layout: nil, count: count)
        } else if title == "开" || title == "关" {
            if translationInputMode.isEnabled != (title == "开") { _ = toggleTranslationInputModeFromMenu() }
        }
    }

    @MainActor
    @objc(aiimeSetCandidateLayout:count:)
    func setCandidatePreferences(layout: String?, count: Int) {
        if let layout, let direction = CandidateLayout(rawValue: layout) {
            UserDefaults.standard.set(direction.rawValue, forKey: AIIMEPreferences.Key.candidateLayout)
        } else if (3...9).contains(count) {
            UserDefaults.standard.set(count, forKey: AIIMEPreferences.Key.candidateCount)
        } else { return }
        guard hasMarkedText, isAIOverlayIdle, !gridExpanded, !englishDirectMode,
              !rimeSession.rawInput.isEmpty, let client = lastInputClient else { return }
        if count != 0 {
            rimeSession.setCandidatePageSize(count)
            _ = applyRimeResult(rimeSession.changeCandidatePageBackward(true), client: client)
        } else {
            showLocalCandidates(client: client)
        }
    }

    @MainActor
    @objc(aiimeSelectInputLanguageWithIdentifier:client:)
    func aiimeSelectInputLanguage(
        identifier: String,
        client sender: Any?
    ) -> Bool {
        guard let language = NiInputLanguage(rawValue: identifier) else {
            return false
        }
        let client = (sender as? IMKTextInput) ?? lastInputClient
        return setInputLanguage(language, client: client)
    }

    @MainActor
    private func setInputLanguage(
        _ language: NiInputLanguage,
        client: (any IMKTextInput)?
    ) -> Bool {
        if let client {
            lastInputClient = client
        }
        guard language != activeInputLanguage else { return true }
        if let client, hasPendingComposition {
            commitPendingComposition(client: client)
        } else if hasPendingComposition {
            clearComposition(client: nil)
        }
        UserDefaults.standard.set(
            language.rawValue,
            forKey: AIIMEPreferences.Key.inputLanguage
        )
        activeInputLanguage = language
        multilingualRawComposition = ""
        Self.logger.notice(
            "Selected input language \(language.rawValue, privacy: .public)"
        )
        return true
    }

    @MainActor
    private func toggleTranslationInputModeFromMenu() -> Bool {
        if let client = lastInputClient,
            hasInlineTranslationMarkedText || inlineTranslationTask != nil
        {
            cancelInlineTranslation(
                client: client,
                restoreSource: true,
                hideWindow: true
            )
        }
        guard let client = lastInputClient else {
            return translationInputMode.toggle()
        }
        return toggleContinuousTranslationInput(client: client)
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
        cancelTransientServices(hideWindow: true)
    }

    @objc(aiimeDiagnosticCandidatePresentation)
    func diagnosticCandidatePresentation() -> [String] {
        if symbolPaletteVisible {
            return currentSymbolPaletteEntries.map {
                "\($0.symbol)\t\($0.name)"
            }
        }
        return currentDisplayCandidates.map { candidate in
            "\(candidate.item.text)\t\(candidate.item.comment ?? "")"
        }
    }

    @objc(aiimeDiagnosticCandidateWindowIdentity)
    func diagnosticCandidateWindowIdentity() -> String {
        MainActor.assumeIsolated {
            String(describing: ObjectIdentifier(candidateWindow))
        }
    }

    @objc(aiimeDiagnosticAsyncCandidateStability)
    func diagnosticAsyncCandidateStability() -> Bool {
        guard suppressAutomaticServicesForDiagnostics, currentPreedit.isEmpty else { return false }
        defer {
            cancelAutomaticAICandidate(clearCandidate: true)
            currentPreedit = ""
            currentLocalCandidates = []
            currentDisplayCandidates = []
            currentDisplayHighlightedIndex = 0
            currentLocalHighlightedIndex = 0
        }
        let full = "Please send the document to my colleague tomorrow morning, and include all the revised attachments."
        let source = "明天请把文件发给同事"
        currentPreedit = "ming tian qing ba wen jian fa gei tong shi"
        currentLocalCandidates = [source, "明天", "名"]
        rebuildDisplayCandidates()
        let original = currentDisplayCandidates.map(\.item.text)
        currentDisplayHighlightedIndex = original.count - 1
        candidateInteractionLocked = true
        automaticAICandidate = source
        automaticAICandidateGloss = full
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        guard currentDisplayCandidates.map(\.item.text) == original,
              currentDisplayHighlightedIndex == original.count - 1,
              currentDisplayCandidates.first?.item.comment == full else { return false }
        candidateInteractionLocked = false
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        guard currentDisplayCandidates.map(\.item.text) == original,
              currentDisplayCandidates.filter({ $0.item.text == source }).count == 1,
              currentDisplayCandidates[0].source == .rime(index: 0) else { return false }
        automaticAICandidate = "名"
        rebuildDisplayCandidates()
        guard currentDisplayCandidates.map(\.item.text) == original else { return false }
        automaticAICandidate = "不同的候选"
        rebuildDisplayCandidates()
        let slot = min(AIIMEPreferences.aiCandidatePosition - 1, currentDisplayCandidates.count - 1)
        guard currentDisplayCandidates[slot].item.text == "不同的候选",
              currentDisplayCandidates[slot].item.badge == .ni else { return false }
        currentDisplayHighlightedIndex = 1
        candidateInteractionLocked = true
        let before = currentDisplayCandidates.map(\.item.text)
        automaticAICandidate = "测式"
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        guard currentDisplayCandidates.map(\.item.text) == before,
              currentDisplayHighlightedIndex == 1 else { return false }
        let currentID = UUID()
        automaticAICandidateIdentifier = currentID
        failAutomaticAICandidate(UUID(), failure: .timeout)
        guard automaticAICandidateIdentifier == currentID else { return false }
        failAutomaticAICandidate(currentID, failure: .candidateSyllables)
        return automaticAICandidateIdentifier == nil && automaticAICandidate == "测式"
    }

    private func processInputString(
        _ string: String,
        flags: NSEvent.ModifierFlags,
        client sender: Any?
    ) -> Bool {
        let scalars = Array(string.unicodeScalars)
        // Treat a callback as one atomic unit. Some editors batch multiple
        // characters; partially consuming a mixed Unicode callback duplicates
        // or drops the remainder in the host application.
        guard !scalars.isEmpty, scalars.allSatisfy(\.isASCII) else {
            return false
        }

        if let client = sender as? IMKTextInput {
            adoptInputClient(client)
            if personalTokenBuffer.hasPending {
                let range = client.selectedRange()
                if range.location == NSNotFound || personalExpectedSelection.map({ $0 != range }) == true {
                    personalTokenBuffer.reset()
                }
            }
        }
        let previousBatch = processingPersonalBatch
        processingPersonalBatch = true
        var handledAny = false
        defer {
            processingPersonalBatch = previousBatch
            if !handledAny { learnDeliveredText(string) }
            if personalTokenBuffer.hasPending, let client = sender as? IMKTextInput {
                let range = client.selectedRange()
                personalExpectedSelection = range.location == NSNotFound ? nil
                    : (handledAny ? range : NSRange(location: range.location + string.utf16.count, length: 0))
            } else {
                personalExpectedSelection = nil
            }
        }
        for scalar in scalars {
            guard let rimeKey = preferredRimeKey(
                keyCode: 0,
                characters: String(scalar)
            ) else {
                continue
            }
            let modifiers = rimeKey == 0xff09
                ? UInt(Self.rimeModifiers(for: flags))
                : 0
            handledAny = processKey(
                rimeKey,
                modifiers: modifiers,
                client: sender
            ) || handledAny
        }
        return handledAny
    }

    private func adoptInputClient(_ client: any IMKTextInput) {
        if let previous = lastInputClient,
            !Self.sameInputClient(previous, client)
        {
            personalTokenBuffer.reset()
            cancelTransientServices(hideWindow: true)
            if hasPendingComposition {
                commitPendingComposition(client: previous)
            }
        }
        lastInputClient = client
    }

    private static func sameInputClient(
        _ lhs: any IMKTextInput,
        _ rhs: any IMKTextInput
    ) -> Bool {
        (lhs as AnyObject) === (rhs as AnyObject)
    }

    private var hasPendingComposition: Bool {
        hasMarkedText
            || hasTranslationInputMarkedText
            || hasInlineTranslationMarkedText
            || hasTripleSpaceMarkedText
            || symbolPaletteVisible
            || !currentPreedit.isEmpty
            || !englishRawComposition.isEmpty
            || !multilingualRawComposition.isEmpty
            || !rimeSession.rawInput.isEmpty
            || !translationInputSource.isEmpty
            || tripleSpaceGesture.pendingCount > 0
    }

    private func selectedInputSourceDidChange() {
        guard
            let identifier = Self.selectedInputSourceIdentifier(),
            !identifier.hasPrefix("com.bluuemp.inputmethod.aiime")
        else {
            return
        }
        guard let client = lastInputClient else {
            cancelTransientServices(hideWindow: true)
            return
        }
        if hasPendingComposition {
            commitPendingComposition(client: client)
        } else {
            cancelTransientServices(hideWindow: true)
        }
        lastInputClient = nil
    }

    private static func selectedInputSourceIdentifier() -> String? {
        let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
        guard let property = TISGetInputSourceProperty(
            source,
            kTISPropertyInputSourceID
        ) else {
            return nil
        }
        return Unmanaged<CFString>.fromOpaque(property)
            .takeUnretainedValue() as String
    }

    private func cancelTransientServices(hideWindow: Bool) {
        if symbolPaletteVisible {
            dismissSymbolPalette(hideWindow: true)
        }
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: false)
        resetAIOverlay(hideWindow: false)
        translationInputTask?.cancel()
        translationInputTask = nil
        translationInputRequestIdentifier = nil
        translationInputClient = nil
        translationInputIsLoading = false
        if inlineTranslationTask != nil || hasInlineTranslationMarkedText {
            cancelInlineTranslation(
                client: inlineTranslationClient ?? lastInputClient,
                restoreSource: true,
                hideWindow: false
            )
        }
        if hideWindow {
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
        }
    }

    private func processKey(
        _ rimeKey: Int,
        modifiers: UInt,
        client sender: Any?,
        isRepeat: Bool = false
    ) -> Bool {
        guard let client = sender as? IMKTextInput else {
            Self.logger.error("Input client does not conform to IMKTextInput")
            return false
        }
        adoptInputClient(client)
        if !processingPersonalBatch, personalTokenBuffer.hasPending {
            let selection = client.selectedRange()
            if selection.location == NSNotFound || personalExpectedSelection.map({ $0 != selection }) == true {
                personalTokenBuffer.reset()
            }
        }
        var passedThrough = false
        var deliveredLength = 0
        defer {
            if (rimeKey == 0x20 || rimeKey == 0xff0d),
               !(processingPersonalBatch && passedThrough) {
                finishPersonalToken()
            } else if [0xff08, 0xff1b, 0xff51, 0xff52, 0xff53, 0xff54].contains(rimeKey) {
                personalTokenBuffer.invalidate()
            }
            if !processingPersonalBatch {
                if personalTokenBuffer.hasPending {
                    let range = client.selectedRange()
                    personalExpectedSelection = range.location == NSNotFound ? nil
                        : (deliveredLength > 0 ? NSRange(location: range.location + deliveredLength, length: 0) : range)
                } else {
                    personalExpectedSelection = nil
                }
            }
        }
        syncInputLanguageIfNeeded(client: client)

        if let handled = handleSymbolPaletteKey(
            rimeKey,
            modifiers: modifiers,
            client: client
        ) {
            if handled { personalTokenBuffer.invalidate() }
            return handled
        }

        if let handled = handleTranslationInputKey(
            rimeKey,
            modifiers: modifiers,
            isRepeat: isRepeat,
            client: client
        ) {
            if handled { personalTokenBuffer.invalidate() }
            return handled
        }

        if let handled = handleMultilingualInputKey(
            rimeKey,
            modifiers: modifiers,
            client: client
        ) {
            if handled { personalTokenBuffer.invalidate() }
            return handled
        }

        let typedPunctuation = EnglishInputPolicy.punctuationCharacter(
            for: rimeKey, shift: modifiers & 1 != 0)
        // A deliberately capitalized Latin token can contain digits even when
        // the same lowercase letters have pinyin candidates.
        if isAIOverlayIdle, !englishDirectMode, modifiers & ~3 == 0,
           let letter = EnglishInputPolicy.character(for: rimeKey, shift: modifiers & 1 != 0,
                                                       capsLock: modifiers & 2 != 0),
           letter.isUppercase {
            englishDirectMode = true
            englishRawComposition.append(letter)
            refreshEnglishDirectComposition(client: client)
            return true
        }
        if isAIOverlayIdle, modifiers & ~3 == 0, typedPunctuation == "@", !englishRawComposition.isEmpty,
           !englishRawComposition.contains("@"),
           PersonalCompletionToken.isEmailDraft(englishRawComposition + "@") {
            englishDirectMode = true
            englishRawComposition.append("@")
            refreshEnglishDirectComposition(client: client)
            return true
        }

        if isAIOverlayIdle, let handled = handleEnglishDirectKey(
            rimeKey,
            modifiers: modifiers,
            client: client
        ) {
            return handled
        }

        syncRimeSchemaIfNeeded()
        let preferences = AIIMEPreferences.candidateSnapshot
        // Grid navigation uses native indices for the entire 6 × 6 page.
        if gridExpanded && (!hasMarkedText || !([0xff55, 0xff56, 0xff51, 0xff52, 0xff53, 0xff54, 0x20, 0xff0d, 0xff1b, Self.expandGridKey].contains(rimeKey) || (0x31...0x39).contains(rimeKey))) {
            gridExpanded = false
        }
        rimeSession.setCandidatePageSize(gridExpanded ? Self.gridColumns * Self.gridColumns : preferences.count)
        if hasMarkedText, isAIOverlayIdle, !englishDirectMode, modifiers == 0 {
            if rimeKey == Self.expandGridKey {
                let opening = !gridExpanded
                gridExpanded = true
                rimeSession.setCandidatePageSize(Self.gridColumns * Self.gridColumns)
                return applyRimeResult(rimeSession.changeCandidatePageBackward(opening), client: client)
            }
            if !gridExpanded, preferences.layout == .horizontal, rimeKey == 0xff51 || rimeKey == 0xff53 {
                moveDisplayHighlight(by: rimeKey == 0xff51 ? -1 : 1, client: client)
                return true
            }
            if gridExpanded {
                if rimeKey == 0xff1b || (rimeKey == 0xff55 && rimeSession.firstCandidatePage) {
                    gridExpanded = false
                    rimeSession.setCandidatePageSize(preferences.count)
                    return applyRimeResult(rimeSession.changeCandidatePageBackward(true), client: client)
                }
                let steps = [0xff51: -1, 0xff53: 1, 0xff52: -Self.gridColumns, 0xff54: Self.gridColumns]
                if let step = steps[rimeKey] { moveDisplayHighlight(by: step, client: client); return true }
                if (0x31...0x39).contains(rimeKey) {
                    let column = rimeKey - 0x31
                    let index = currentDisplayHighlightedIndex / Self.gridColumns * Self.gridColumns + column
                    if column < Self.gridColumns, currentDisplayCandidates.indices.contains(index) {
                        return selectDisplayCandidate(at: index, client: client)
                    }
                    return true
                }
            }
        }

        if hasMarkedText {
            if let handled = handleAIOverlayKey(
                rimeKey,
                modifiers: modifiers,
                client: client
            ) {
                return handled
            }
            if !translationInputMode.isEnabled,
                rimeKey == 0xff09,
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
                !translationInputMode.isEnabled,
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
                fallthrough
            case 0x30:
                if modifiers == 0, !englishRawComposition.isEmpty,
                   englishRawComposition.utf8.allSatisfy({ (97...122).contains($0) }),
                   let digit = UnicodeScalar(rimeKey) {
                    englishDirectMode = true
                    englishRawComposition.unicodeScalars.append(digit)
                    refreshEnglishDirectComposition(client: client)
                    return true
                }
            case 0x20:
                if !currentDisplayCandidates.isEmpty {
                    return selectCurrentDisplayCandidate(client: client)
                }
            case 0xff0d where !translationInputMode.isEnabled && modifiers == 0 && !englishRawComposition.isEmpty && rimeSession.rawInput == englishRawComposition:
                commitEnglishCandidate(englishRawComposition, client: client)
                return true
            case 0xff0d where translationInputMode.isEnabled:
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

        let previousEnglishRawComposition = englishRawComposition
        updateEnglishRawComposition(
            for: rimeKey,
            modifiers: modifiers
        )

        let result: AIIMERimeResult
        if let specializedResult, specializedResult.handled {
            result = specializedResult
        } else {
            result = rimeSession.processKey(rimeKey, modifiers: modifiers)
        }
        if !result.handled {
            passedThrough = true
            englishRawComposition = previousEnglishRawComposition
            if let letter = EnglishInputPolicy.internalCharacter(
                for: rimeKey, shift: modifiers & 1 != 0, capsLock: modifiers & 2 != 0) {
                deliveredLength = 1
                if !processingPersonalBatch { learnDeliveredText(String(letter)) }
            } else if let punctuation = EnglishInputPolicy.punctuationCharacter(
                for: rimeKey, shift: modifiers & 1 != 0) {
                deliveredLength = 1
                if !processingPersonalBatch { learnDeliveredText(String(punctuation)) }
            }
        }
        return applyRimeResult(result, client: client)
    }

    private func syncInputLanguageIfNeeded(client: any IMKTextInput) {
        let requestedLanguage = AIIMEPreferences.inputLanguage
        guard requestedLanguage != activeInputLanguage else { return }
        if hasPendingComposition {
            commitPendingComposition(client: client)
        }
        activeInputLanguage = requestedLanguage
        multilingualRawComposition = ""
        Self.logger.notice(
            "Switched input language to \(requestedLanguage.rawValue, privacy: .public)"
        )
    }

    private func handleMultilingualInputKey(
        _ rimeKey: Int,
        modifiers: UInt,
        client: any IMKTextInput
    ) -> Bool? {
        guard activeInputLanguage != .simplifiedChinese else { return nil }

        if let character = multilingualInputCharacter(
            for: rimeKey,
            modifiers: modifiers
        ) {
            multilingualRawComposition.append(character)
            refreshMultilingualComposition(client: client)
            return true
        }

        switch rimeKey {
        case 0xff08:
            guard !multilingualRawComposition.isEmpty else { return nil }
            multilingualRawComposition.removeLast()
            if multilingualRawComposition.isEmpty {
                clearComposition(client: client)
            } else {
                refreshMultilingualComposition(client: client)
            }
            return true
        case 0x31...0x39:
            guard !multilingualRawComposition.isEmpty else { return nil }
            let index = rimeKey - 0x31
            guard currentDisplayCandidates.indices.contains(index) else {
                return true
            }
            return selectDisplayCandidate(at: index, client: client)
        case 0x20:
            guard let candidate = highlightedMultilingualCandidate else {
                return nil
            }
            commitMultilingualCandidate(
                candidate,
                appendingSpace: activeInputLanguage != .japanese,
                client: client
            )
            return true
        case 0xff0d:
            guard let candidate = highlightedMultilingualCandidate else {
                return nil
            }
            commitMultilingualCandidate(candidate, client: client)
            if translationInputMode.isEnabled,
                !translationInputSource.isEmpty
            {
                commitTranslationInput(useSource: false, client: client)
                return true
            }
            return false
        case 0xff09, 0xff52, 0xff54:
            guard !currentDisplayCandidates.isEmpty else { return true }
            let delta: Int
            if rimeKey == 0xff52 || (rimeKey == 0xff09 && modifiers & 1 != 0) {
                delta = -1
            } else {
                delta = 1
            }
            let count = currentDisplayCandidates.count
            currentDisplayHighlightedIndex = (
                currentDisplayHighlightedIndex + delta + count
            ) % count
            candidateInteractionLocked = true
            showLocalCandidates(client: client)
            return true
        case 0xff1b:
            guard !multilingualRawComposition.isEmpty else { return nil }
            clearComposition(client: client)
            return true
        default:
            guard let candidate = highlightedMultilingualCandidate else {
                return nil
            }
            commitMultilingualCandidate(candidate, client: client)
            // Let the host insert punctuation or perform cursor movement after
            // the marked multilingual candidate has been committed.
            return false
        }
    }

    private func multilingualInputCharacter(
        for rimeKey: Int,
        modifiers: UInt
    ) -> Character? {
        guard modifiers & ~UInt(3) == 0 else { return nil }
        if let letter = EnglishInputPolicy.character(
            for: rimeKey,
            shift: modifiers & 1 != 0,
            capsLock: modifiers & 2 != 0
        ) {
            return letter
        }
        guard
            activeInputLanguage == .japanese,
            modifiers & 1 == 0,
            let scalar = UnicodeScalar(rimeKey),
            scalar == "'" || scalar == "-"
        else {
            return nil
        }
        return Character(String(scalar))
    }

    private var highlightedMultilingualCandidate: String? {
        guard currentDisplayCandidates.indices.contains(
            currentDisplayHighlightedIndex
        ) else {
            return nil
        }
        if case let .multilingual(text) = currentDisplayCandidates[
            currentDisplayHighlightedIndex
        ].source {
            return text
        }
        return nil
    }

    private func refreshMultilingualComposition(
        client: any IMKTextInput
    ) {
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        cancelSmartMarketQuote(clearQuote: true)
        resetAIOverlay(hideWindow: false)
        rimeSession.clear()
        resetEnglishCompositionState()

        let candidates = MultilingualInputComposer.candidates(
            for: multilingualRawComposition,
            language: activeInputLanguage
        )
        currentPreedit = multilingualRawComposition
        currentLocalCandidates = candidates.map(\.text)
        currentLocalHighlightedIndex = 0
        currentDisplayHighlightedIndex = 0
        let limit = AIIMEPreferences.candidateSnapshot.count
        currentDisplayCandidates = candidates.prefix(limit).map { candidate in
            LocalDisplayCandidate(
                item: CandidateDisplayItem(
                    text: candidate.text,
                    comment: candidate.comment,
                    allowsTranslationAction: false
                ),
                source: .multilingual(text: candidate.text)
            )
        }

        let markedText = candidates.first?.text ?? multilingualRawComposition
        updateMarkedText(markedText, client: client)
        showLocalCandidates(client: client)
    }

    private func commitMultilingualCandidate(
        _ text: String,
        appendingSpace: Bool = false,
        client: any IMKTextInput
    ) {
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        cancelSmartMarketQuote(clearQuote: true)
        let committedText = appendingSpace ? text + " " : text
        if translationInputMode.isEnabled {
            appendTranslationInputSource(committedText, client: client)
        } else {
            client.insertText(
                committedText,
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
        }
        hasMarkedText = false
        multilingualRawComposition = ""
        currentPreedit = ""
        currentLocalCandidates = []
        currentLocalHighlightedIndex = 0
        currentDisplayCandidates = []
        currentDisplayHighlightedIndex = 0
        resetAIOverlay(hideWindow: true)
        Self.logger.notice(
            "Committed multilingual candidate language=\(self.activeInputLanguage.rawValue, privacy: .public) length=\(text.utf16.count)"
        )
    }

    private func handleEnglishDirectKey(
        _ rimeKey: Int,
        modifiers: UInt,
        client: any IMKTextInput
    ) -> Bool? {
        guard englishDirectMode else { return nil }
        guard modifiers & ~3 == 0 else { return false }
        if EnglishInputPolicy.punctuationCharacter(for: rimeKey, shift: modifiers & 1 != 0) == "_",
           !englishRawComposition.contains("@") {
            englishRawComposition.append("_")
            refreshEnglishDirectComposition(client: client)
            return true
        }
        if PersonalCompletionToken.isEmailDraft(englishRawComposition),
           let punctuation = EnglishInputPolicy.punctuationCharacter(
               for: rimeKey, shift: modifiers & 1 != 0),
           "._+-".contains(punctuation) {
            let draft = englishRawComposition + String(punctuation)
            if PersonalCompletionToken.isEmailDraft(draft) {
                englishRawComposition = draft
                refreshEnglishDirectComposition(client: client)
                return true
            }
        }

        if let character = EnglishInputPolicy.internalCharacter(
            for: rimeKey,
            shift: modifiers & 1 != 0,
            capsLock: modifiers & 2 != 0
        ) {
            englishRawComposition.append(character)
            refreshEnglishDirectComposition(client: client)
            return true
        }

        switch rimeKey {
        case 0xff08:
            guard !englishRawComposition.isEmpty else { return true }
            englishRawComposition.removeLast()
            if englishRawComposition.isEmpty {
                clearComposition(client: client)
            } else if englishRawComposition.utf8.allSatisfy({ (97...122).contains($0) }),
                      englishRawComposition.utf8.count <= EnglishInputPolicy.maximumCharacterCount {
                // Removing the English marker (e.g. "shi@" → "shi") should recover the pinyin candidates.
                rimeSession.clear()
                var replay: AIIMERimeResult?
                for byte in englishRawComposition.utf8 {
                    replay = rimeSession.processKey(Int(byte), modifiers: 0)
                }
                if let replay, replay.handled, !replay.candidates.isEmpty {
                    englishDirectMode = false
                    return applyRimeResult(replay, client: client)
                }
                refreshEnglishDirectComposition(client: client)
            } else {
                refreshEnglishDirectComposition(client: client)
            }
            return true
        case 0x20:
            guard selectCurrentDisplayCandidate(client: client) else { return true }
            if translationInputMode.isEnabled {
                appendTranslationInputSource(" ", client: client)
            } else {
                client.insertText(" ", replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            return true
        case 0xff0d:
            if translationInputMode.isEnabled || (modifiers == 0 && AIIMEPreferences.quickSendEnabled) {
                let selected = selectCurrentDisplayCandidate(client: client)
                return translationInputMode.isEnabled || !selected
            }
            commitEnglishCandidate(englishRawComposition, client: client)
            return true
        case 0xff51, 0xff52, 0xff53, 0xff54:
            moveDisplayHighlight(by: (rimeKey == 0xff51 || rimeKey == 0xff52) ? -1 : 1, client: client)
            return true
        case 0xff09:
            if !translationInputMode.isEnabled,
               beginAIShortcut(translation: modifiers & 1 != 0, client: client) { return true }
            guard !currentDisplayCandidates.isEmpty else { return true }
            let delta = modifiers & 1 == 0 ? 1 : -1
            let count = currentDisplayCandidates.count
            currentDisplayHighlightedIndex = (
                currentDisplayHighlightedIndex + delta + count
            ) % count
            showLocalCandidates(client: client)
            return true
        case 0xff1b:
            clearComposition(client: client)
            return true
        default:
            guard
                let punctuation = EnglishInputPolicy.punctuationCharacter(
                    for: rimeKey,
                    shift: modifiers & 1 != 0
                )
            else { return nil }
            guard selectCurrentDisplayCandidate(client: client) else { return true }
            if translationInputMode.isEnabled {
                appendTranslationInputSource(String(punctuation), client: client)
            } else {
                learnDeliveredText(String(punctuation))
                client.insertText(String(punctuation), replacementRange: NSRange(location: NSNotFound, length: 0))
            }
            return true
        }
    }

    private func updateEnglishRawComposition(
        for rimeKey: Int,
        modifiers: UInt
    ) {
        guard !englishDirectMode else { return }
        if let letter = EnglishInputPolicy.character(
            for: rimeKey,
            shift: modifiers & 1 != 0,
            capsLock: modifiers & 2 != 0
        ) {
            englishRawComposition.append(letter)
        } else if rimeKey == 0x27 {
            englishRawComposition.append("'")
        } else if rimeKey == 0xff08, !englishRawComposition.isEmpty {
            englishRawComposition.removeLast()
        }
    }

    private func refreshEnglishDirectComposition(
        client: any IMKTextInput
    ) {
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        cancelSmartMarketQuote(clearQuote: true)
        rimeSession.clear()
        candidateInteractionLocked = false
        currentPreedit = englishRawComposition
        currentLocalCandidates = []
        currentLocalHighlightedIndex = 0
        currentDisplayCandidates = []
        currentDisplayHighlightedIndex = 0
        rebuildDisplayCandidates()
        updateMarkedText(currentPreedit, client: client)
        if currentDisplayCandidates.isEmpty {
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
            return
        }
        showLocalCandidates(client: client)
        startSmartMarketQuoteIfNeeded(client: client)
        startAutomaticTranslationEnrichment(client: client)
    }

    private func resetEnglishCompositionState() {
        gridExpanded = false
        englishRawComposition = ""
        englishDirectMode = false
        currentEnglishIntent = .none
    }

    private func syncRimeSchemaIfNeeded() {
        guard currentPreedit.isEmpty, !hasMarkedText else { return }
        let requestedPreferences = AIIMEPreferences.pinyinSnapshot
        let requestedIdentifier = requestedPreferences.schemaIdentifier
        guard requestedIdentifier != activeRimeSchemaIdentifier else { return }
        if rimeSession.selectSchemaIdentifier(requestedIdentifier) {
            activeRimeSchemaIdentifier = requestedIdentifier
            activePinyinPreferences = requestedPreferences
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
        cancelSmartMarketQuote(clearQuote: true)

        if result.preedit.isEmpty || result.commitText != nil { gridExpanded = false }
        currentPreedit = result.preedit
        currentLocalCandidates = result.candidates
        currentLocalHighlightedIndex = result.highlightedCandidateIndex
        rebuildDisplayCandidates()
        if englishDirectMode, !englishRawComposition.isEmpty {
            currentPreedit = englishRawComposition
        }

        if let commitText = result.commitText, !commitText.isEmpty {
            learnDeliveredText(commitText)
            if translationInputMode.isEnabled {
                appendTranslationInputSource(commitText, client: client)
            } else {
                client.insertText(
                    commitText,
                    replacementRange: NSRange(location: NSNotFound, length: 0)
                )
            }
            hasMarkedText = false
            currentPreedit = ""
            currentLocalCandidates = []
            currentLocalHighlightedIndex = 0
            currentDisplayCandidates = []
            currentDisplayHighlightedIndex = 0
            resetEnglishCompositionState()
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
            if translationInputMode.isEnabled {
                Self.logger.notice("Captured source text for translation input")
            } else {
                Self.logger.notice(
                    "Committed text length=\(commitText.utf16.count)"
                )
            }
        }
        if result.preedit.isEmpty, currentPreedit.isEmpty {
            resetEnglishCompositionState()
        }

        if translationInputMode.isEnabled,
            result.preedit.isEmpty,
            !translationInputSource.isEmpty
        {
            updateTranslationInputMarkedText(client: client)
        } else {
            if !result.preedit.isEmpty {
                hasTranslationInputMarkedText = false
            }
            updateMarkedText(currentPreedit, client: client)
        }
        if !currentDisplayCandidates.isEmpty {
            Self.logger.debug(
                "Candidate count=\(result.candidates.count)"
            )
            showLocalCandidates(client: client)
            if gridExpanded { return true }
            startSmartMarketQuoteIfNeeded(client: client)
            startAutomaticAICandidate(client: client)
            startAutomaticTranslationEnrichment(client: client)
        } else if translationInputMode.isEnabled,
            !translationInputSource.isEmpty
        {
            showTranslationInputStatus(client: client)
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
        if gridExpanded {
            currentDisplayCandidates = currentLocalCandidates.enumerated().map { index, text in
                LocalDisplayCandidate(item: .init(text: text, allowsTranslationAction: false), source: .rime(index: index))
            }
            if !preservingDisplayedSelection { currentDisplayHighlightedIndex = max(0, currentLocalHighlightedIndex) }
            return
        }
        if preservingDisplayedSelection, candidateInteractionLocked {
            // After keyboard navigation or hover, never move or evict the
            // item being selected. Only fill its translation in place.
            currentDisplayCandidates = currentDisplayCandidates.map { candidate in
                LocalDisplayCandidate(item: CandidateDisplayItem(
                    text: candidate.item.text,
                    comment: instantCandidateTranslation(for: candidate.item.text) ?? candidate.item.comment,
                    badge: candidate.item.badge,
                    allowsTranslationAction: candidate.item.allowsTranslationAction
                ), source: candidate.source)
            }
            return
        }
        currentEnglishIntent = .none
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
            limit: 3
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
                        comment: rememberedCandidate.contains("@") ? "邮箱" : instantCandidateTranslation(
                            for: rememberedCandidate
                        ),
                        allowsTranslationAction: !rememberedCandidate.contains("@")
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
                rawInput: englishRawComposition,
                hasLocalCandidates: !currentLocalCandidates.isEmpty,
                dictionary: localTranslationDictionary,
                forceEnglishIntent: englishDirectMode,
                usesDoublePinyin: activeRimeSchemaIdentifier.hasPrefix("aiime_double_pinyin_")
            )
        }
        if englishMatch == nil, !englishDirectMode, activePinyinPreferences.typoCorrectionEnabled,
           !values.isEmpty, !currentPreedit.isEmpty,
           currentPreedit.unicodeScalars.allSatisfy({ $0.isASCII }) {
            let word = rimeSession.wordSuggestion
            if !word.isEmpty {
                let slot = min(supplementalInsertionIndex, values.count)
                if let old = values.firstIndex(where: { $0.item.text == word }) {
                    if old > slot { let item = values.remove(at: old); values.insert(item, at: slot) }
                } else {
                    values.insert(.init(item: .init(text: word, comment: "拼写纠错"),
                                        source: .correction(text: word)), at: slot)
                }
            }
        }
        if let englishMatch {
            currentEnglishIntent = englishMatch.strength
            if englishMatch.strength == .strong {
                englishDirectMode = true
            }
            var insertionIndex = englishMatch.strength == .strong
                ? 0
                : min(supplementalInsertionIndex, values.count)
            for suggestion in englishMatch.suggestions.prefix(2) {
                let key = Self.translationKey(suggestion.word)
                if let duplicateIndex = values.firstIndex(where: {
                    Self.translationKey($0.item.text) == key
                }) {
                    values.remove(at: duplicateIndex)
                    if duplicateIndex < insertionIndex {
                        insertionIndex -= 1
                    }
                }
                let comment = instantCandidateTranslation(
                    for: suggestion.word
                ) ?? suggestion.comment
                values.insert(
                    LocalDisplayCandidate(
                        item: CandidateDisplayItem(
                            text: suggestion.word,
                            comment: comment
                        ),
                        source: .english(word: suggestion.word)
                    ),
                    at: min(insertionIndex, values.count)
                )
                insertionIndex += 1
            }
            if let word = englishMatch.suggestions.first?.word {
                Self.logger.notice(
                    "Recognized local English candidate length=\(word.utf16.count) strength=\(englishMatch.strength.rawValue)"
                )
            }
        }

        if englishMatch == nil,
           rememberedCandidates.contains(where: PersonalCompletionToken.isLearnable),
           let token = EnglishInputPolicy.token(rawInput: englishRawComposition,
               rimePreedit: currentPreedit, allowsPartial: true),
           !values.contains(where: { Self.translationKey($0.item.text) == Self.translationKey(token.displayText) }) {
            values.append(LocalDisplayCandidate(
                item: CandidateDisplayItem(text: token.displayText, comment: "原样输入"),
                source: .english(word: token.displayText)))
        }

        let mixed = activeRimeSchemaIdentifier.hasPrefix("aiime_pinyin")
            ? LocalCandidateMemoryStore.mixedSyllables(currentPreedit) : nil
        var preferredSentence: String?
        if englishMatch == nil, !englishDirectMode, rimeSession.firstCandidatePage,
           currentPreedit.unicodeScalars.allSatisfy({ $0.isASCII }), !values.isEmpty {
            let raw = rimeSession.rawInput
            preferredSentence = localCandidateMemory.confirmedSentence(for: raw)
                ?? mixed.flatMap { localCandidateMemory.confirmedMixedSentence(for: $0) }
            if let text = preferredSentence {
                let existing = values.firstIndex(where: { $0.item.text == text })
                let item = existing.map { values.remove(at: $0) }
                    ?? LocalDisplayCandidate(item: .init(text: text, comment: instantCandidateTranslation(for: text)), source: .memory(text: text))
                values.insert(item, at: 0)
            }
            // Keep one full alternative in reach even with a three-slot page
            // and a distinct AI result at position two.
            if let mixed, values.count > 1 {
                // In a mixed spelling, keep complete Rime readings ahead of prefix-only
                // choices. Keep the first candidate stable and retain the original Rime index.
                let rest = Array(values.dropFirst())
                func full(_ c: LocalDisplayCandidate) -> Bool {
                    if case .rime = c.source { return c.item.text.count == mixed.count && c.item.text.unicodeScalars.allSatisfy { (0x3400...0x9fff).contains($0.value) } }
                    return false
                }
                values = [values[0]] + rest.filter(full) + rest.filter { !full($0) }
            }
            let syllables = currentPreedit.split(whereSeparator: { $0 == " " || $0 == "'" }).count
            if syllables >= 3, let alternative = values.indices.dropFirst().first(where: {
                if case .rime = values[$0].source { return values[$0].item.text.count == syllables }
                return false
            }), alternative > 1 {
                let item = values.remove(at: alternative)
                values.insert(item, at: 1)
            }
            if let mixed, mixed.count >= 5, preferredSentence == nil, rememberedCandidates.isEmpty {
                let context = rimeSession.mixedSuggestions(currentPreedit).filter {
                    $0.count == mixed.count && $0.unicodeScalars.allSatisfy { (0x3400...0x9fff).contains($0.value) }
                }
                if let best = context.first {
                    // Require independent native support before replacing a complete first choice.
                    let promote = values.first?.item.text.count != mixed.count ||
                        currentLocalCandidates.prefix(3).contains(best)
                    var slot = promote ? 0 : 1
                    for text in context.prefix(2) {
                        if let index = values.firstIndex(where: { $0.item.text == text }), index < slot { continue }
                        let item = values.firstIndex(where: { $0.item.text == text }).map { values.remove(at: $0) } ??
                            LocalDisplayCandidate(item: .init(text: text, comment: instantCandidateTranslation(for: text)), source: .correction(text: text))
                        values.insert(item, at: min(slot, values.count))
                        slot += 1
                    }
                    if promote { preferredSentence = best }
                }
            }
        }
        let distinctAI = automaticAICandidate.flatMap { text -> String? in
            let key = Self.sentenceDuplicateKey(text)
            // A duplicate already has a selectable native source; keep its local rank.
            if values.contains(where: { Self.sentenceDuplicateKey($0.item.text) == key }) { return nil }
            return text
        }
        currentSmartCandidateAction = resolvedSmartCandidateAction()
        if let currentSmartCandidateAction {
            let smartIndex = SmartCandidatePlacementPolicy.preferredPosition - 1
            let aiBeforeSmart = distinctAI != nil && AIIMEPreferences.aiCandidatePosition <= smartIndex
            let insertionIndex = min(smartIndex - (aiBeforeSmart ? 1 : 0), values.count)
            values.insert(
                LocalDisplayCandidate(
                    item: smartDisplayItem(for: currentSmartCandidateAction),
                    source: .smart(currentSmartCandidateAction)
                ),
                at: insertionIndex
            )
        }

        let limit = AIIMEPreferences.candidateSnapshot.count
        let ordinaryLimit = max(1, limit - (distinctAI == nil ? 0 : 1))
        if englishMatch == nil,
           let rawIndex = values.firstIndex(where: { $0.item.comment == "原样输入" }),
           rawIndex >= ordinaryLimit, ordinaryLimit > 1 {
            let raw = values.remove(at: rawIndex)
            values.insert(raw, at: ordinaryLimit - 1)
        }
        if let automaticAICandidate = distinctAI {
            let insertionIndex = min(
                AIIMEPreferences.aiCandidatePosition - 1,
                values.count
            )
            let candidate = LocalDisplayCandidate(
                item: CandidateDisplayItem(
                    text: automaticAICandidate,
                    comment: instantCandidateTranslation(for: automaticAICandidate),
                    badge: .ni
                ),
                source: .ai(text: automaticAICandidate)
            )
            values.insert(candidate, at: min(insertionIndex, values.count))
        }

        // Supplemental items can fill even a three-slot page. If a learned or
        // inferred winner displaced the original complete reading, keep it selectable.
        if englishMatch == nil, !englishDirectMode, rimeSession.firstCandidatePage,
           let native = currentLocalCandidates.first, values.first?.item.text != native {
            let n = currentPreedit.split(whereSeparator: { $0 == " " || $0 == "'" }).count
            if n >= 2, native.count == n, native.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) }),
               let index = values.firstIndex(where: { $0.item.text == native }), index >= limit,
               let slot = values.indices.prefix(limit).dropFirst().last(where: {
                   if case .ai = values[$0].source { return false }
                   return true
               }) {
                values.swapAt(index, slot)
            }
        }
        if englishMatch == nil, !englishDirectMode, rimeSession.firstCandidatePage,
           let mixed, mixed.count >= 5 {
            // Only a native candidate retains the engine index needed to continue composing.
            func prefix(_ c: LocalDisplayCandidate) -> Bool {
                if case .rime = c.source {
                    return (2..<mixed.count).contains(c.item.text.count) &&
                        c.item.text.unicodeScalars.allSatisfy { (0x3400...0x9fff).contains($0.value) }
                }
                return false
            }
            if !values.prefix(limit).contains(where: prefix),
               let index = values.indices.dropFirst(limit).first(where: { prefix(values[$0]) }),
               let slot = values.indices.prefix(limit).dropFirst(2).last(where: {
                   if case .rime(let i) = values[$0].source {
                       return i != 0 && values[$0].item.text.count == mixed.count
                   }
                   return false
               }) { values.swapAt(index,slot) }
        }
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
        if let preferredSentence, currentDisplayCandidates.first?.item.text == preferredSentence {
            currentDisplayHighlightedIndex = 0
        }
        if currentEnglishIntent == .strong,
            let englishIndex = currentDisplayCandidates.firstIndex(where: {
                if case .english = $0.source { return true }
                return false
            })
        {
            currentDisplayHighlightedIndex = englishIndex
        } else if translationInputMode.isEnabled,
            let englishIndex = currentDisplayCandidates.firstIndex(where: {
                if case .english = $0.source { return true }
                return false
            })
        {
            currentDisplayHighlightedIndex = englishIndex
        }
    }

    private func resolvedSmartCandidateAction() -> SmartCandidateAction? {
        let preferences = AIIMEPreferences.smartSnapshot
        guard
            let action = SmartCandidateRecognizer.action(
                preedit: currentPreedit,
                rawInput: englishRawComposition
            )
        else {
            return nil
        }
        switch action {
        case .currentLocation:
            return preferences.locationCandidateEnabled ? action : nil
        case .market:
            return preferences.marketCandidateEnabled ? action : nil
        }
    }

    private func smartDisplayItem(
        for action: SmartCandidateAction
    ) -> CandidateDisplayItem {
        switch action {
        case .currentLocation:
            return CandidateDisplayItem(
                text: "使用当前位置",
                comment: "定位后直接输入文字地址",
                badge: .smart,
                allowsTranslationAction: false
            )
        case let .market(instrument):
            let preferences = AIIMEPreferences.smartSnapshot
            let detail: String
            if let quote = currentSmartMarketQuote,
                quote.symbol.caseInsensitiveCompare(instrument.symbol)
                    == .orderedSame
            {
                detail = "\(instrument.localizedName) · \(quote.compactDescription)"
            } else if currentSmartMarketQuoteError != nil {
                detail = "\(instrument.localizedName) · 暂无可用行情"
            } else if preferences.liveQuotesEnabled {
                if instrument.kind == .usEquity,
                    preferences.stockQuoteProxyEndpoint.trimmingCharacters(
                        in: .whitespacesAndNewlines
                    ).isEmpty
                {
                    detail = "\(instrument.localizedName) · 行情服务待配置"
                } else {
                    detail = "\(instrument.localizedName) · 行情加载中…"
                }
            } else {
                detail = "\(instrument.localizedName) · \(instrument.kind.title)"
            }
            return CandidateDisplayItem(
                text: instrument.symbol,
                comment: detail,
                badge: .smart,
                allowsTranslationAction: false
            )
        }
    }

    private func instantCandidateTranslation(for source: String) -> String? {
        resolvedCandidateTranslation(for: source)?.text
    }

    private func resolvedCandidateTranslation(
        for source: String
    ) -> ResolvedCandidateTranslation? {
        guard AIIMEPreferences.translationEnabled else {
            return nil
        }
        let sourceKey = Self.translationKey(source)
        func accepted(_ values: [String], provisional: Bool = false) -> ResolvedCandidateTranslation? {
            for value in values {
                let text = value.trimmingCharacters(in: .whitespacesAndNewlines)
                if !text.isEmpty, CandidateTranslationContent.complete(text, source: source) != nil,
                   Self.translationKey(text) != sourceKey {
                    return ResolvedCandidateTranslation(text: text, isProvisional: provisional)
                }
            }
            return nil
        }
        if let hit = accepted(translationMemory.suggestions(for: source, limit: 1)) { return hit }
        let key = LocalCandidateGlossGenerator.normalizedSource(source)
        if let hit = accepted(localTranslationDictionary.curatedSuggestions(for: key, limit: 1)) { return hit }
        let wholePhrase = CandidateTranslationPolicy.requiresWholePhrase(source)
        let preferFallback = !wholePhrase && AIIMEPreferences.translationModelSource == .local
        func fallback(_ provisional: Bool) -> ResolvedCandidateTranslation? {
            accepted(localTranslationDictionary.fallbackSuggestions(for: key, limit: 1), provisional: provisional)
        }
        if preferFallback, let hit = fallback(false) { return hit }
        if let hit = accepted(translationCache.suggestions(for: source, limit: 1,
                scope: AIIMEPreferences.candidateTranslationCacheScope)) { return hit }
        if source == automaticAICandidate, let gloss = automaticAICandidateGloss,
           let hit = accepted([gloss], provisional: wholePhrase) { return hit }
        return preferFallback ? nil : fallback(true)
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
        let showsPendingTranslation = automaticTranslationIdentifier != nil
            && AIIMEPreferences.translationEnabled
        let items = currentDisplayCandidates.map { candidate in
            if gridExpanded { return CandidateDisplayItem(text: candidate.item.text, allowsTranslationAction: false) }
            if case .smart = candidate.source { return candidate.item }
            guard
                showsPendingTranslation,
                candidate.item.comment == nil
            else {
                return candidate.item
            }
            return CandidateDisplayItem(
                text: candidate.item.text,
                comment: "翻译中…",
                badge: candidate.item.badge,
                allowsTranslationAction: false
            )
        }
        let highlightedIndex = currentDisplayHighlightedIndex
        MainActor.assumeIsolated {
            candidateWindow.show(
                preedit: preedit,
                items: items,
                expandCompact: !gridExpanded && !englishDirectMode && AIIMEPreferences.candidateSnapshot.layout == .horizontal ? { [weak self] in
                    guard let self, let client = self.lastInputClient else { return }
                    _ = self.processKey(Self.expandGridKey, modifiers: 0, client: client)
                } : nil,
                gridColumns: gridExpanded ? Self.gridColumns : 0,
                reserveGlossLine: !gridExpanded && AIIMEPreferences.translationEnabled,
                highlightedIndex: highlightedIndex,
                caretRect: caretRect,
                showNumbersOverride: englishDirectMode ? false : nil,
                actionHint: gridExpanded ? "方向键选词 · 数字选当前行 · [ ] 翻页" : englishDirectMode ? (items.count > 1 ? "英文 · 方向键选词" : "英文") : AIIMEPreferences.candidateSnapshot.layout == .horizontal ? nil : automaticAICandidateHint,
                candidateAction: { [weak self] index in
                    self?.commitDisplayedCandidate(at: index)
                },
                translationAction: { [weak self] index, translation in
                    self?.commitDisplayedCandidateTranslation(
                        at: index,
                        translation: translation
                    )
                },
                interactionBegan: { [weak self] in self?.candidateInteractionLocked = true }
            )
        }
    }

    private func handleSymbolPaletteKey(
        _ rimeKey: Int,
        modifiers: UInt,
        client: any IMKTextInput
    ) -> Bool? {
        let trigger = AIIMEPreferences.symbolPaletteShortcut
        let isTrigger = SymbolPalettePolicy.matchesTrigger(
            trigger,
            rimeKey: rimeKey,
            shift: modifiers & 1 != 0
        )

        if !symbolPaletteVisible {
            guard
                isTrigger,
                modifiers & ~UInt(3) == 0,
                !translationInputMode.isEnabled,
                !hasMarkedText,
                !hasTranslationInputMarkedText,
                !hasInlineTranslationMarkedText,
                inlineTranslationTask == nil,
                currentPreedit.isEmpty,
                englishRawComposition.isEmpty,
                rimeSession.rawInput.isEmpty,
                isAIOverlayIdle
            else {
                return nil
            }
            if tripleSpaceGesture.pendingCount > 0 {
                flushPendingSpaces(client: client)
            }
            openSymbolPalette(client: client)
            return true
        }

        if isTrigger, modifiers & ~UInt(3) == 0 {
            commitSymbolPaletteText(trigger, client: client)
            return true
        }

        switch rimeKey {
        case 0x31...0x39 where modifiers & 1 == 0:
            let index = rimeKey - 0x31
            guard currentSymbolPaletteEntries.indices.contains(index) else {
                return true
            }
            commitSymbolPaletteEntry(at: index, client: client)
            return true
        case 0x20, 0xff0d:
            commitSymbolPaletteEntry(
                at: symbolPaletteHighlightedIndex,
                client: client
            )
            return true
        case 0xff51, 0xff52:
            moveSymbolPaletteHighlight(by: -1, client: client)
            return true
        case 0xff53, 0xff54:
            moveSymbolPaletteHighlight(by: 1, client: client)
            return true
        case 0xff55:
            changeSymbolPalettePage(by: -1, client: client)
            return true
        case 0xff56:
            changeSymbolPalettePage(by: 1, client: client)
            return true
        case 0xff09:
            changeSymbolPalettePage(
                by: modifiers & 1 == 0 ? 1 : -1,
                client: client
            )
            return true
        case 0xff08, 0xff1b:
            dismissSymbolPalette(hideWindow: true)
            return true
        default:
            if let pageDelta = symbolPalettePageDelta(for: rimeKey) {
                changeSymbolPalettePage(by: pageDelta, client: client)
                return true
            }
            // The panel is transient. Close it and let an unrelated key flow
            // through the normal pinyin/English pipeline unchanged.
            dismissSymbolPalette(hideWindow: true)
            return nil
        }
    }

    private func openSymbolPalette(client: any IMKTextInput) {
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        cancelSmartMarketQuote(clearQuote: true)
        resetAIOverlay(hideWindow: false)
        symbolPaletteVisible = true
        symbolPalettePageIndex = 0
        symbolPaletteHighlightedIndex = 0
        showSymbolPalette(client: client)
        Self.logger.notice("Opened symbol palette")
    }

    private var currentSymbolPaletteEntries: [SymbolPaletteEntry] {
        SymbolPalettePolicy.entries(
            pageIndex: symbolPalettePageIndex,
            pageSize: AIIMEPreferences.candidateSnapshot.count
        )
    }

    private func showSymbolPalette(client: any IMKTextInput) {
        guard symbolPaletteVisible else { return }
        let preferences = AIIMEPreferences.candidateSnapshot
        let pageCount = SymbolPalettePolicy.pageCount(
            pageSize: preferences.count
        )
        symbolPalettePageIndex = min(
            max(symbolPalettePageIndex, 0),
            pageCount - 1
        )
        let entries = currentSymbolPaletteEntries
        guard !entries.isEmpty else {
            dismissSymbolPalette(hideWindow: true)
            return
        }
        symbolPaletteHighlightedIndex = min(
            max(symbolPaletteHighlightedIndex, 0),
            entries.count - 1
        )
        let items = entries.map {
            CandidateDisplayItem(
                text: $0.symbol,
                comment: $0.name,
                allowsTranslationAction: false
            )
        }
        let caret = caretRect(client: client, preedit: "符号")
        let page = symbolPalettePageIndex + 1
        let trigger = AIIMEPreferences.symbolPaletteShortcut
        let candidateWindow = candidateWindow
        MainActor.assumeIsolated {
            candidateWindow.show(
                preedit: "符号  ·  \(page)/\(pageCount)",
                items: items,
                highlightedIndex: symbolPaletteHighlightedIndex,
                caretRect: caret,
                showNumbersOverride: true,
                actionHint: "[ ] 翻页 · 再按 \(trigger) 输入本身",
                candidateAction: { [weak self] index in
                    guard
                        let self,
                        let client = self.lastInputClient,
                        self.symbolPaletteVisible
                    else {
                        return
                    }
                    self.commitSymbolPaletteEntry(at: index, client: client)
                }
            )
        }
    }

    private func moveSymbolPaletteHighlight(
        by delta: Int,
        client: any IMKTextInput
    ) {
        let entries = currentSymbolPaletteEntries
        guard !entries.isEmpty else { return }
        symbolPaletteHighlightedIndex = (
            symbolPaletteHighlightedIndex + delta + entries.count
        ) % entries.count
        showSymbolPalette(client: client)
    }

    private func changeSymbolPalettePage(
        by delta: Int,
        client: any IMKTextInput
    ) {
        let count = SymbolPalettePolicy.pageCount(
            pageSize: AIIMEPreferences.candidateSnapshot.count
        )
        symbolPalettePageIndex = (
            symbolPalettePageIndex + delta + count
        ) % count
        symbolPaletteHighlightedIndex = 0
        showSymbolPalette(client: client)
    }

    private func symbolPalettePageDelta(for rimeKey: Int) -> Int? {
        guard let scalar = UnicodeScalar(rimeKey), scalar.isASCII else {
            return nil
        }
        let value = String(scalar)
        let shortcuts = AIIMEPreferences.candidateSnapshot
        if value == "[" || value == shortcuts.previousPageKey {
            return -1
        }
        if value == "]" || value == shortcuts.nextPageKey {
            return 1
        }
        return nil
    }

    private func commitSymbolPaletteEntry(
        at index: Int,
        client: any IMKTextInput
    ) {
        let entries = currentSymbolPaletteEntries
        guard entries.indices.contains(index) else { return }
        commitSymbolPaletteText(entries[index].symbol, client: client)
    }

    private func commitSymbolPaletteText(
        _ value: String,
        client: any IMKTextInput
    ) {
        dismissSymbolPalette(hideWindow: true)
        client.insertText(
            value,
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        Self.logger.notice("Committed symbol palette item")
    }

    private func dismissSymbolPalette(hideWindow: Bool) {
        guard symbolPaletteVisible else { return }
        symbolPaletteVisible = false
        symbolPalettePageIndex = 0
        symbolPaletteHighlightedIndex = 0
        if hideWindow {
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
        }
    }

    private func commitDisplayedCandidate(at index: Int) {
        guard
            let client = lastInputClient,
            currentDisplayCandidates.indices.contains(index),
            !currentPreedit.isEmpty
        else {
            return
        }
        if selectDisplayCandidate(at: index, client: client) {
            finishPersonalToken()
        }
    }

    private func commitDisplayedCandidateTranslation(
        at index: Int,
        translation: String
    ) {
        guard
            let client = lastInputClient,
            currentDisplayCandidates.indices.contains(index),
            !currentPreedit.isEmpty
        else {
            return
        }
        let candidate = currentDisplayCandidates[index]
        let value = translation.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !value.isEmpty,
            Self.translationKey(value)
                != Self.translationKey(candidate.item.text)
        else {
            return
        }

        recordAutomaticAICandidateFeedback(
            selectedCandidate: candidate.item.text
        )
        switch candidate.source {
        case .rime:
            localCandidateMemory.noteAlternativeSelection(
                composition: currentPreedit,
                selectedCandidate: candidate.item.text
            )
        case let .correction(text), let .memory(text), let .ai(text):
            rememberCandidateSelection(text)
        case let .english(word):
            rememberCandidateSelection(word)
        case .multilingual, .smart:
            break
        }
        translationMemory.record(
            source: candidate.item.text,
            translation: value
        )
        commitGeneratedCandidate(value, client: client)
        Self.logger.notice(
            "Committed hovered candidate translation length=\(value.utf16.count)"
        )
    }

    private func startAutomaticTranslationEnrichment(
        client: any IMKTextInput
    ) {
        automaticTranslationRetryTask?.cancel()
        automaticTranslationRetryTask = nil
        let preferences = AIIMEPreferences.translationSnapshot
        guard
            !suppressAutomaticServicesForDiagnostics,
            preferences.translationEnabled,
            !currentPreedit.isEmpty
        else {
            return
        }
        var seen = Set<String>()
        let targets = currentDisplayCandidates.compactMap { candidate -> String? in
            if case .smart = candidate.source {
                return nil
            }
            let value = candidate.item.text
            guard !value.contains("@") else { return nil }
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
        let remoteConfiguration = try? remoteTranslationConfiguration(
            preferences: preferences,
            purpose: .automaticEnrichment
        )
        guard useSystemTranslation || remoteConfiguration != nil else {
            return
        }

        let cacheScope = AIIMEPreferences.candidateTranslationCacheScope
        let composition = currentPreedit
        let requestIdentifier = UUID()
        automaticTranslationIdentifier = requestIdentifier
        automaticTranslationClient = client
        if isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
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
                            translation: translation,
                            scope: cacheScope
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
                            limit: 1, scope: cacheScope
                        ).isEmpty
                            && strongSelf.translationFailureCache.shouldRetry(
                                source
                            )
                    }
                    if !missingTargets.isEmpty {
                        let service = OpenAICompatibleClient(
                            configuration: remoteConfiguration,
                            timeout: preferences.provider == .niLocal ? 30 : 12
                        )
                        let isLocal = preferences.provider == .niLocal
                        let batches = isLocal ? missingTargets.map { [$0] } : [missingTargets]
                        for batch in batches {
                            do {
                                try Task.checkCancellation()
                                let response = try await service.complete(
                                    messages: isLocal
                                        ? LocalCandidateGlossGenerator.messages(source: batch[0], model: remoteConfiguration.model)
                                        : AIPageTranslationGenerator.messages(texts: batch),
                                    purpose: .translation
                                )
                                let translations = try isLocal
                                    ? [LocalCandidateGlossGenerator.translation(from: response, source: batch[0])]
                                    : AIPageTranslationGenerator.translations(from: response, requestedTexts: batch)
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
                                        translation: item.translation,
                                        scope: cacheScope
                                    )
                                    await MainActor.run { [weak strongSelf] in
                                        strongSelf?.refreshAutomaticTranslation(
                                            requestIdentifier,
                                            composition: composition,
                                            source: item.source
                                        )
                                    }
                                }
                                for source in batch where !returnedKeys
                                    .contains(Self.translationKey(source))
                                {
                                    strongSelf.translationFailureCache.recordFailure(
                                        source
                                    )
                                }
                            } catch {
                                if Task.isCancelled
                                    || AIClientCancellationPolicy.isCancellation(
                                        error
                                    )
                                {
                                    throw CancellationError()
                                }
                                for source in batch {
                                    strongSelf.translationFailureCache.recordFailure(
                                        source
                                    )
                                }
                                Self.logger.notice(
                                    "Automatic page translation failed errorType=\(String(describing: type(of: error)), privacy: .public) reason=\(error.localizedDescription, privacy: .private)"
                                )
                            }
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
            "Automatic candidate translation enriched sourceLength=\(source.utf16.count)"
        )
    }

    private func cancelAutomaticTranslation() {
        automaticTranslationRetryTask?.cancel()
        automaticTranslationRetryTask = nil
        automaticTranslationRetryAttempt = 0
        automaticTranslationTask?.cancel()
        automaticTranslationTask = nil
        automaticTranslationIdentifier = nil
        automaticTranslationClient = nil
        automaticTranslationNeedsRefresh = false
    }

    private func finishAutomaticTranslation(_ requestIdentifier: UUID) {
        guard automaticTranslationIdentifier == requestIdentifier else {
            return
        }
        let client = automaticTranslationClient
        let needsRefresh = automaticTranslationNeedsRefresh
        automaticTranslationTask = nil
        automaticTranslationIdentifier = nil
        automaticTranslationClient = nil
        automaticTranslationNeedsRefresh = false
        if let client, !currentPreedit.isEmpty, isAIOverlayIdle {
            showLocalCandidates(client: client)
            if needsRefresh {
                startAutomaticTranslationEnrichment(client: client)
            } else {
                scheduleAutomaticTranslationRetry()
            }
        }
    }

    private func scheduleAutomaticTranslationRetry() {
        let missing = currentDisplayCandidates.compactMap { candidate -> String? in
            let resolution = resolvedCandidateTranslation(for: candidate.item.text)
            return (resolution?.isProvisional ?? true) ? candidate.item.text : nil
        }
        guard let delay = translationFailureCache.automaticRetryDelay(
            for: missing, attempt: automaticTranslationRetryAttempt
        ) else { return }
        let composition = currentPreedit
        automaticTranslationRetryTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(delay)) } catch { return }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard !Task.isCancelled, let self,
                      self.currentPreedit == composition,
                      self.automaticTranslationTask == nil,
                      self.isAIOverlayIdle,
                      let client = self.lastInputClient else { return }
                self.automaticTranslationRetryTask = nil
                self.automaticTranslationRetryAttempt += 1
                self.startAutomaticTranslationEnrichment(client: client)
            }
        }
    }

    private func startSmartMarketQuoteIfNeeded(
        client: any IMKTextInput
    ) {
        let preferences = AIIMEPreferences.smartSnapshot
        guard
            !suppressAutomaticServicesForDiagnostics,
            preferences.liveQuotesEnabled,
            case let .market(instrument) = currentSmartCandidateAction,
            currentSmartMarketQuote?.symbol.caseInsensitiveCompare(
                instrument.symbol
            ) != .orderedSame
        else {
            return
        }
        smartMarketQuoteTask?.cancel()
        let requestIdentifier = UUID()
        let composition = currentPreedit
        let service = marketQuoteService
        let endpoint = preferences.stockQuoteProxyEndpoint
        smartMarketQuoteIdentifier = requestIdentifier
        smartMarketQuoteClient = client
        currentSmartMarketQuoteError = nil
        smartMarketQuoteTask = Task { [weak self] in
            do {
                let needsKey = instrument.kind == .usEquity
                    && endpoint.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                let twelveDataAPIKey = needsKey
                    ? try await AIIMEKeychain.inputMarketAPIKeyWhenReady() : ""
                try Task.checkCancellation()
                let quote = try await service.quote(
                    for: instrument,
                    stockProxyEndpoint: endpoint,
                    twelveDataAPIKey: twelveDataAPIKey
                )
                try Task.checkCancellation()
                await MainActor.run { [weak self] in
                    self?.finishSmartMarketQuote(
                        requestIdentifier,
                        composition: composition,
                        quote: quote
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                await MainActor.run { [weak self] in
                    self?.failSmartMarketQuote(
                        requestIdentifier,
                        composition: composition,
                        reason: error.localizedDescription
                    )
                }
            }
        }
    }

    private func finishSmartMarketQuote(
        _ requestIdentifier: UUID,
        composition: String,
        quote: SmartMarketQuote
    ) {
        guard
            smartMarketQuoteIdentifier == requestIdentifier,
            currentPreedit == composition,
            let client = smartMarketQuoteClient
        else {
            return
        }
        smartMarketQuoteTask = nil
        smartMarketQuoteIdentifier = nil
        smartMarketQuoteClient = nil
        currentSmartMarketQuote = quote
        currentSmartMarketQuoteError = nil
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        if isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        Self.logger.notice(
            "Smart market quote enriched symbol=\(quote.symbol, privacy: .public)"
        )
    }

    private func failSmartMarketQuote(
        _ requestIdentifier: UUID,
        composition: String,
        reason: String
    ) {
        guard
            smartMarketQuoteIdentifier == requestIdentifier,
            currentPreedit == composition,
            let client = smartMarketQuoteClient
        else {
            return
        }
        smartMarketQuoteTask = nil
        smartMarketQuoteIdentifier = nil
        smartMarketQuoteClient = nil
        currentSmartMarketQuote = nil
        currentSmartMarketQuoteError = reason
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        if isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        Self.logger.debug(
            "Smart market quote unavailable reason=\(reason, privacy: .private)"
        )
    }

    private func cancelSmartMarketQuote(clearQuote: Bool) {
        smartMarketQuoteTask?.cancel()
        smartMarketQuoteTask = nil
        smartMarketQuoteIdentifier = nil
        smartMarketQuoteClient = nil
        if clearQuote {
            currentSmartCandidateAction = nil
            currentSmartMarketQuote = nil
            currentSmartMarketQuoteError = nil
        }
    }

    private func startAutomaticAICandidate(client: any IMKTextInput) {
        let preferences = AIIMEPreferences.aiSnapshot
        let jevReviewEnabled = AIIMEPreferences.jevCandidateReviewEnabled
        guard
            !suppressAutomaticServicesForDiagnostics,
            preferences.allowed,
            preferences.candidateReferenceEnabled,
            currentEnglishIntent != .strong,
            !currentPreedit.isEmpty
        else {
            return
        }

        let configuration: AIServiceConfiguration
        do {
            configuration = AIServiceConfiguration(
                endpoint: preferences.endpoint,
                model: preferences.model,
                apiKey: try preferences.requestAPIKey(),
                requiresAPIKey: preferences.provider.requiresAPIKey,
                provider: preferences.provider
            )
            try configuration.validate()
        } catch {
            automaticAICandidateHint = (error as? AIIMEKeychain.KeychainError).map { _ in
                "Ni AI 凭据待就绪，可在设置中授权"
            } ?? "Ni AI 未配置"
            if isAIOverlayIdle {
                showLocalCandidates(client: client)
            }
            Self.logger.notice(
                "Automatic AI candidate skipped reason=\(AIRequestFailure(error).rawValue, privacy: .public)"
            )
            return
        }

        let composition = currentPreedit
        let context = aiCandidateRequestContext(
            preferences: preferences,
            client: client,
            localCandidates: currentDisplayCandidates.compactMap { candidate in
                if case .smart = candidate.source {
                    return nil
                }
                return candidate.item.text
            }
        )
        let signature = automaticCandidateSignature(
            context: context,
            configuration: configuration
        )
        let jevLocalCandidates = Array(currentLocalCandidates.prefix(4))
        let jevPreviousText = AIIMEPreferences.jevIncludeContext && !IsSecureEventInputEnabled()
            ? aiCandidatePreviousText(client: client) : nil
        // Contextual answers must never leak into the context-free fast cache.
        // Only preedit-only requests are safe to reuse across applications.
        let fastSignature: String? = !jevReviewEnabled && context.previousText == nil
            ? automaticCandidateFastSignature(
                context: context,
                configuration: configuration
            )
            : nil
        if !jevReviewEnabled,
            let cached = cachedAutomaticCandidate(for: signature),
            isUsableAutomaticCandidate(cached, in: context),
            isNaturalAutomaticCandidate(cached, in: context)
        {
            automaticAICandidate = cached
            automaticAICandidateHint = nil
            rebuildDisplayCandidates(preservingDisplayedSelection: true)
            if isAIOverlayIdle {
                showLocalCandidates(client: client)
            }
            Self.logger.notice("Automatic AI candidate cache hit")
            return
        }

        if !jevReviewEnabled,
            let fastSignature,
            let cached = cachedAutomaticCandidate(for: fastSignature),
            isUsableAutomaticCandidate(cached, in: context),
            isNaturalAutomaticCandidate(cached, in: context)
        {
            // Show the pinyin-level result immediately, then refresh it with
            // the current local candidate evidence in the background.
            automaticAICandidate = cached
            automaticAICandidateHint = nil
            rebuildDisplayCandidates(preservingDisplayedSelection: true)
            if isAIOverlayIdle {
                showLocalCandidates(client: client)
            }
            Self.logger.notice("Automatic AI candidate fast-cache hit")
        }

        let requestIdentifier = UUID()
        automaticAICandidateIdentifier = requestIdentifier
        automaticAICandidateClient = client
        automaticAICandidateHint = jevReviewEnabled
            ? "Ni AI 生成后由 Jev 审核…" : "Ni AI 生成中…"
        if isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        let scheduledAt = Date()
        automaticAICandidateTask = Task { [weak self] in
            do {
                try await Task.sleep(
                    nanoseconds: AICandidateLatencyPolicy.debounceNanoseconds
                )
                let hints: [String: [String]] = configuration.provider == .niLocal && preferences.contextScope != .none
                    ? await MainActor.run { [weak self] in
                        guard let self, self.automaticAICandidateIdentifier == requestIdentifier else { return [:] }
                        return self.rimeSession.phraseHints(for: composition)
                    } : [:]
                let messages = AICandidateGenerator.messages(context: context, suggestionCount: 1, phraseHints: hints)
                let startedAt = Date()
                let response = try await AICandidateRetryPolicy.run(mayRetry: { [weak self] in
                    await MainActor.run { [weak self] in
                        self?.automaticAICandidateIdentifier == requestIdentifier
                            && self?.currentPreedit == composition
                            && self?.automaticAICandidate == nil
                            && AIIMEPreferences.aiSnapshot.allowed
                            && AIIMEPreferences.aiSnapshot.candidateReferenceEnabled
                    }
                }) { [weak self] attempt, remaining in
                    Self.logger.notice("Automatic AI candidate request=\(requestIdentifier.uuidString, privacy: .public) attempt=\(attempt) phase=request")
                    let service = OpenAICompatibleClient(configuration: configuration, timeout: remaining)
                    return try await service.stream(messages: messages, purpose: .candidate,
                                                    requestIdentifier: requestIdentifier) { [weak self] partialResponse in
                        guard !jevReviewEnabled,
                              !AIIMEPreferences.jevCandidateReviewEnabled else { return }
                        guard let generated = AICandidateStreamPreview.suggestion(from: partialResponse),
                              AICandidateRankingPolicy.isPlausible(generated.text, for: context),
                              AICandidateRankingPolicy.isCacheWorthy(generated, for: context) else { return }
                        await MainActor.run { [weak self] in
                            self?.previewAutomaticAICandidate(requestIdentifier, composition: composition,
                                context: context, generated: generated,
                                elapsed: Date().timeIntervalSince(scheduledAt))
                        }
                    }
                }
                try Task.checkCancellation()
                guard let suggestion = try AICandidateGenerator
                    .rankedCandidateSuggestions(
                        from: response,
                        context: context,
                        limit: 1
                    ).first
                else {
                    throw AIClientError.emptySuggestions
                }
                let generated = await MainActor.run { [weak self] in
                    self?.resolvedAutomaticCandidate(
                        suggestion,
                        in: context
                    )
                }
                guard let generated else {
                    throw AIClientError.emptySuggestions
                }
                if !jevReviewEnabled && AIIMEPreferences.jevCandidateReviewEnabled {
                    await MainActor.run { [weak self] in
                        self?.discardAutomaticAICandidate(
                            requestIdentifier,
                            reason: "Jev 审核已开启，保留本地候选"
                        )
                    }
                    return
                }
                var reviewedByJev = false
                if jevReviewEnabled {
                    let reviewInput = JevCandidateReviewInput(
                        pinyin: composition,
                        localCandidates: jevLocalCandidates,
                        generatedCandidate: generated.text,
                        previousText: jevPreviousText
                    )
                    if JevCandidateReviewPolicy.shouldReview(reviewInput) {
                        let mayReview = await MainActor.run { [weak self] in
                            self?.automaticAICandidateIdentifier == requestIdentifier
                                && self?.currentPreedit == composition
                                && AIIMEPreferences.jevCandidateReviewEnabled
                                && !IsSecureEventInputEnabled()
                        }
                        guard mayReview else {
                            await MainActor.run { [weak self] in
                                self?.discardAutomaticAICandidate(
                                    requestIdentifier,
                                    reason: "Jev 审核已取消，保留本地候选"
                                )
                            }
                            return
                        }
                        do {
                            let key = try await AIIMEKeychain.inputJevAPIKeyWhenReady()
                            let result = try await JevCandidateReviewClient().review(
                                input: reviewInput,
                                apiKey: key
                            )
                            try Task.checkCancellation()
                            guard result.approved else {
                                await MainActor.run { [weak self] in
                                    self?.discardAutomaticAICandidate(
                                        requestIdentifier,
                                        reason: "Jev 建议保留本地候选"
                                    )
                                }
                                return
                            }
                            reviewedByJev = true
                        } catch is CancellationError {
                            return
                        } catch {
                            await MainActor.run { [weak self] in
                                self?.discardAutomaticAICandidate(
                                    requestIdentifier,
                                    reason: "Jev 暂不可用，保留本地候选"
                                )
                            }
                            return
                        }
                    }
                }
                await MainActor.run { [weak self] in
                    self?.finishAutomaticAICandidate(
                        requestIdentifier,
                        composition: composition,
                        signature: signature,
                        fastSignature: fastSignature,
                        context: context,
                        generated: generated,
                        reviewedByJev: reviewedByJev,
                        elapsed: Date().timeIntervalSince(startedAt)
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                let failure = AIRequestFailure(error)
                await MainActor.run { [weak self] in
                    self?.failAutomaticAICandidate(
                        requestIdentifier,
                        failure: failure
                    )
                }
            }
        }
    }

    private func previewAutomaticAICandidate(
        _ requestIdentifier: UUID,
        composition: String,
        context: AICandidateRequestContext,
        generated: AICandidateSuggestion,
        elapsed: TimeInterval
    ) {
        guard let resolved = resolvedAutomaticCandidate(generated, in: context),
            automaticAICandidateIdentifier == requestIdentifier,
            currentPreedit == composition,
            automaticAICandidate == nil || automaticAICandidate == resolved.text,
            !candidateInteractionLocked || automaticAICandidate == resolved.text,
            AIIMEPreferences.aiSnapshot.allowed,
            AIIMEPreferences.aiSnapshot.candidateReferenceEnabled,
            let client = automaticAICandidateClient
        else {
            return
        }
        let isFirstPreview = automaticAICandidate == nil
        let gloss = CandidateTranslationContent.englishGloss(resolved.gloss, source: resolved.text,
            limit: automaticCandidateGlossLimit(context: context))
        guard isFirstPreview || gloss != automaticAICandidateGloss else { return }
        // Preview state is session-only; persist only after stream completion
        // and final candidate validation. Never wait for gloss to show text.
        automaticAICandidateGloss = gloss
        automaticAICandidate = resolved.text
        automaticAICandidateHint = nil
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        if isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        if isFirstPreview {
            Self.logger.notice("Automatic AI candidate request=\(requestIdentifier.uuidString, privacy: .public) phase=preview elapsed=\(elapsed, format: .fixed(precision: 2))s")
        }
    }

    private func finishAutomaticAICandidate(
        _ requestIdentifier: UUID,
        composition: String,
        signature: String,
        fastSignature: String?,
        context: AICandidateRequestContext,
        generated: AICandidateSuggestion,
        reviewedByJev: Bool,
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
        let completedGloss = CandidateTranslationContent.englishGloss(generated.gloss, source: generated.text,
            limit: automaticCandidateGlossLimit(context: context))
        // Feedback must describe the candidate actually shown, not a newer
        // answer that was deferred while the user was choosing a word.
        let canDisplay = !candidateInteractionLocked || automaticAICandidate == generated.text
        if canDisplay {
            automaticAICandidateGloss = completedGloss
            automaticAICandidate = generated.text
        }
        automaticAICandidateHint = canDisplay && reviewedByJev
            ? "Jev 已确认 AI 候选" : nil
        if AICandidateRankingPolicy.isCacheWorthy(generated, for: context) {
            storeAutomaticCandidate(generated.text, for: signature)
            if let fastSignature {
                storeAutomaticCandidate(generated.text, for: fastSignature)
            }
        }
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        if isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        if automaticTranslationTask == nil {
            startAutomaticTranslationEnrichment(client: client)
        } else {
            automaticTranslationNeedsRefresh = true
        }
        Self.logger.notice(
            "Automatic AI candidate request=\(requestIdentifier.uuidString, privacy: .public) phase=accepted elapsed=\(elapsed, format: .fixed(precision: 2))s deferredForSelection=\(self.candidateInteractionLocked)"
        )
    }

    private func failAutomaticAICandidate(
        _ requestIdentifier: UUID,
        failure: AIRequestFailure
    ) {
        guard automaticAICandidateIdentifier == requestIdentifier else {
            return
        }
        let client = automaticAICandidateClient
        automaticAICandidateTask = nil
        automaticAICandidateIdentifier = nil
        automaticAICandidateClient = nil
        automaticAICandidateGloss = nil
        // A validated Chinese preview remains usable even if translation
        // fails. Do not label that successful candidate as a failed request.
        automaticAICandidateHint = automaticAICandidate == nil ? failure.candidateHint : nil
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        if let client, isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        Self.logger.notice(
            "Automatic AI candidate request=\(requestIdentifier.uuidString, privacy: .public) phase=failed reason=\(failure.rawValue, privacy: .public) retainedCandidate=\(self.automaticAICandidate != nil)"
        )
    }

    private func discardAutomaticAICandidate(
        _ requestIdentifier: UUID,
        reason: String
    ) {
        guard automaticAICandidateIdentifier == requestIdentifier else { return }
        let client = automaticAICandidateClient
        automaticAICandidateTask = nil
        automaticAICandidateIdentifier = nil
        automaticAICandidateClient = nil
        automaticAICandidate = nil
        automaticAICandidateGloss = nil
        automaticAICandidateHint = reason
        rebuildDisplayCandidates(preservingDisplayedSelection: true)
        if let client, isAIOverlayIdle {
            showLocalCandidates(client: client)
        }
        Self.logger.notice("Automatic AI candidate request=\(requestIdentifier.uuidString, privacy: .public) phase=jev-kept-local")
    }

    private func cancelAutomaticAICandidate(clearCandidate: Bool) {
        automaticAICandidateTask?.cancel()
        automaticAICandidateTask = nil
        automaticAICandidateIdentifier = nil
        automaticAICandidateClient = nil
        if clearCandidate {
            automaticAICandidate = nil
            automaticAICandidateGloss = nil
            automaticAICandidateHint = nil
            candidateInteractionLocked = false
        }
    }

    private func automaticCandidateSignature(
        context: AICandidateRequestContext,
        configuration: AIServiceConfiguration
    ) -> String {
        ([
            "intent-v9-whole-phrase",
            Self.translationKey(configuration.endpoint),
            Self.translationKey(configuration.model),
            Self.translationKey(context.pinyin),
            Self.translationKey(context.previousText ?? ""),
            context.allowsInitialAbbreviation ? "abbr-on" : "abbr-off",
        ] + context.allowedFuzzyPairs.map {
            Self.translationKey($0)
        } + context.feedback.preferredCandidates.prefix(4).map {
            "selected:\(Self.translationKey($0))"
        } + context.feedback.rejectedCandidates.prefix(4).map {
            "rejected:\(Self.translationKey($0))"
        } + context.localCandidates.prefix(9).map {
            Self.translationKey($0)
        }).joined(separator: "\u{1f}")
    }

    private func automaticCandidateFastSignature(
        context: AICandidateRequestContext,
        configuration: AIServiceConfiguration
    ) -> String {
        ([
            "intent-v9-whole-phrase-fast",
            Self.translationKey(configuration.endpoint),
            Self.translationKey(configuration.model),
            Self.translationKey(context.pinyin),
            context.allowsInitialAbbreviation ? "abbr-on" : "abbr-off",
        ] + context.allowedFuzzyPairs.map {
            Self.translationKey($0)
        } + context.feedback.preferredCandidates.prefix(4).map {
            "selected:\(Self.translationKey($0))"
        } + context.feedback.rejectedCandidates.prefix(4).map {
            "rejected:\(Self.translationKey($0))"
        }).joined(separator: "\u{1f}")
    }

    private func isRejectedAutomaticCandidate(
        _ candidate: String,
        in context: AICandidateRequestContext
    ) -> Bool {
        let key = Self.translationKey(candidate)
        return context.feedback.rejectedCandidates.contains {
            Self.translationKey($0) == key
        }
    }

    private func isUsableAutomaticCandidate(
        _ candidate: String,
        in context: AICandidateRequestContext
    ) -> Bool {
        !isRejectedAutomaticCandidate(candidate, in: context)
            && AICandidateRankingPolicy.isPlausible(candidate, for: context)
    }

    private func prepareAICandidateService() {
        guard !suppressAutomaticServicesForDiagnostics else { return }
        let preferences = AIIMEPreferences.aiSnapshot
        guard preferences.allowed,
              preferences.candidateReferenceEnabled else {
            return
        }
        let configuration = AIServiceConfiguration(
            endpoint: preferences.endpoint,
            model: preferences.model,
            apiKey: (try? preferences.requestAPIKey()) ?? "",
            requiresAPIKey: preferences.provider.requiresAPIKey,
            provider: preferences.provider
        )
        guard (try? configuration.validate()) != nil else { return }
        let service = OpenAICompatibleClient(
            configuration: configuration,
            timeout: 3
        )
        Task {
            await service.prewarmConnection()
        }
    }

    private func aiCandidateRequestContext(
        preferences: AIPreferencesSnapshot,
        client: any IMKTextInput,
        localCandidates: [String]
    ) -> AICandidateRequestContext {
        let includedLocalCandidates: [String]
        let previousText: String?
        switch preferences.contextScope {
        case .none:
            includedLocalCandidates = []
            previousText = nil
        case .composition:
            includedLocalCandidates = localCandidates
            previousText = nil
        case .currentSentence:
            includedLocalCandidates = localCandidates
            previousText = aiCandidatePreviousText(client: client)
        }
        // The active schema owns the current composition even if preferences
        // were changed mid-input. Double-pinyin preedit is expanded by Rime.
        return AICandidateRequestContext(
            pinyin: currentPreedit,
            localCandidates: includedLocalCandidates,
            previousText: previousText,
            feedback: aiCandidateFeedback.snapshot(for: currentPreedit),
            allowedFuzzyPairs: activePinyinPreferences.allowedAICandidateFuzzyPairs,
            allowsInitialAbbreviation: activePinyinPreferences.allowsInitialAbbreviation
        )
    }

    private func aiCandidatePreviousText(
        client: any IMKTextInput
    ) -> String? {
        let selection = client.selectedRange()
        guard
            selection.location != NSNotFound,
            selection.location > 0
        else {
            return nil
        }
        let length = min(selection.location, 160)
        let range = NSRange(
            location: selection.location - length,
            length: length
        )
        guard
            let attributed = client.attributedSubstring(from: range),
            attributed.length == range.length
        else {
            return nil
        }
        return AICandidateContextPolicy.previousText(in: attributed.string)
    }

    private func cachedAutomaticCandidate(for signature: String) -> String? {
        automaticAICandidateCacheStore.candidate(for: signature)
    }

    private func resolvedAutomaticCandidate(
        _ suggestion: AICandidateSuggestion,
        in context: AICandidateRequestContext
    ) -> AICandidateSuggestion? {
        isNaturalAutomaticCandidate(suggestion, in: context) ? suggestion : nil
    }

    private func isNaturalAutomaticCandidate(
        _ candidate: String,
        in context: AICandidateRequestContext
    ) -> Bool {
        isNaturalAutomaticCandidate(
            AICandidateSuggestion(
                text: candidate,
                confidence: 1,
                kind: "cache"
            ),
            in: context
        )
    }

    private func isNaturalAutomaticCandidate(
        _ suggestion: AICandidateSuggestion,
        in context: AICandidateRequestContext
    ) -> Bool {
        let firstLocalCandidateIsEstablished = context.localCandidates.first
            .map {
                !localTranslationDictionary.suggestions(for: $0, limit: 1)
                    .isEmpty
            } ?? false
        let suggestionIsEstablished = !localTranslationDictionary.suggestions(
            for: suggestion.text,
            limit: 1
        ).isEmpty
        return AICandidateNaturalnessPolicy.shouldUse(
            suggestion,
            for: context,
            firstLocalCandidateIsEstablished:
                firstLocalCandidateIsEstablished,
            suggestionIsEstablished: suggestionIsEstablished
        )
    }

    private func automaticCandidateGlossLimit(context: AICandidateRequestContext) -> Int {
        guard AIIMEPreferences.aiSnapshot.provider == .niLocal else {
            return CandidateTranslationContent.maximumCharacters
        }
        return AICandidateOutputBudget(messages: AICandidateGenerator.messages(context: context, suggestionCount: 1))
            .maximumGlossCharacters
    }

    private func storeAutomaticCandidate(
        _ candidate: String,
        for signature: String
    ) {
        automaticAICandidateCacheStore.store(
            signature: signature,
            candidate: candidate
        )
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
        candidateInteractionLocked = true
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
        recordAutomaticAICandidateFeedback(
            selectedCandidate: currentDisplayCandidates[index].item.text
        )
        switch currentDisplayCandidates[index].source {
        case let .rime(rimeIndex):
            let composition = currentPreedit
            let raw = rimeSession.rawInput
            let selected = currentDisplayCandidates[index].item.text
            let completeChinese = selected.count >= 3 && selected.unicodeScalars.allSatisfy {
                (0x3400...0x9fff).contains($0.value) || (0x20000...0x2fa1f).contains($0.value)
            }
            let revisesChoice = index > 0 && completeChinese && !raw.isEmpty
                && currentPreedit.unicodeScalars.allSatisfy { $0.isASCII }
                && !IsSecureEventInputEnabled()
            let result = rimeSession.selectVisibleCandidate(at: rimeIndex)
            if result.commitText == selected {
                localCandidateMemory.noteAlternativeSelection(composition: composition, selectedCandidate: selected)
            }
            if revisesChoice, result.commitText == selected {
                localCandidateMemory.record(composition: raw, candidate: selected, confirmedSentence: true)
            }
            return applyRimeResult(result, client: client)
        case let .correction(text), let .memory(text):
            if index > 0, !IsSecureEventInputEnabled(),
               let mixed = LocalCandidateMemoryStore.mixedSyllables(currentPreedit),
               text.count == mixed.count, text.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) }) {
                localCandidateMemory.record(composition: rimeSession.rawInput, candidate: text, confirmedSentence: true)
            } else {
                rememberCandidateSelection(text)
            }
            commitGeneratedCandidate(text, client: client)
            return true
        case let .english(word):
            commitEnglishCandidate(word, client: client)
            return true
        case let .multilingual(text):
            commitMultilingualCandidate(text, client: client)
            return true
        case let .ai(text):
            rememberCandidateSelection(text)
            commitGeneratedCandidate(text, client: client)
            return true
        case let .smart(action):
            return performSmartCandidateAction(action, client: client)
        }
    }

    private func performSmartCandidateAction(
        _ action: SmartCandidateAction,
        client: any IMKTextInput
    ) -> Bool {
        switch action {
        case let .market(instrument):
            commitGeneratedCandidate(instrument.symbol, client: client)
            Self.logger.notice(
                "Committed smart market symbol kind=\(instrument.kind.rawValue, privacy: .public)"
            )
            return true
        case .currentLocation:
            let caret = caretRect(client: client, preedit: currentPreedit)
            let format = AIIMEPreferences.smartSnapshot.addressFormat
            smartLocationClient = client
            clearComposition(client: client)
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.show(
                    preedit: "智能识别",
                    items: [CandidateDisplayItem(
                        text: "正在获取当前位置…",
                        badge: .smart,
                        allowsTranslationAction: false
                    )],
                    highlightedIndex: -1,
                    caretRect: caret,
                    showNumbersOverride: false
                )
                currentLocationAddressService.requestAddress(
                    format: format
                ) { [weak self] result in
                    guard
                        let self,
                        let client = self.smartLocationClient
                    else {
                        return
                    }
                    self.smartLocationClient = nil
                    switch result {
                    case let .success(address):
                        candidateWindow.hide()
                        client.insertText(
                            address,
                            replacementRange: NSRange(
                                location: NSNotFound,
                                length: 0
                            )
                        )
                        Self.logger.notice(
                            "Committed current address length=\(address.utf16.count)"
                        )
                    case let .failure(error):
                        candidateWindow.show(
                            preedit: "当前位置",
                            items: [CandidateDisplayItem(
                                text: error.localizedDescription,
                                badge: .smart,
                                allowsTranslationAction: false
                            )],
                            highlightedIndex: -1,
                            caretRect: caret,
                            showNumbersOverride: false
                        )
                        Self.logger.error(
                            "Current address failed reason=\(error.localizedDescription, privacy: .private)"
                        )
                    }
                }
            }
            return true
        }
    }

    private func recordAutomaticAICandidateFeedback(
        selectedCandidate: String
    ) {
        guard
            let offered = automaticAICandidate,
            !currentPreedit.isEmpty
        else {
            return
        }
        if
            Self.translationKey(offered)
                == Self.translationKey(selectedCandidate)
        {
            aiCandidateFeedback.recordSelection(
                composition: currentPreedit,
                candidate: offered
            )
        } else {
            aiCandidateFeedback.recordRejections(
                composition: currentPreedit,
                candidates: [offered]
            )
        }
    }

    private func commitEnglishCandidate(
        _ word: String,
        client: any IMKTextInput
    ) {
        rememberCandidateSelection(word)
        learnDeliveredText(word)
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        cancelSmartMarketQuote(clearQuote: true)
        if translationInputMode.isEnabled {
            appendTranslationInputSource(word, client: client)
        } else {
            client.insertText(
                word,
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
        }
        rimeSession.clear()
        hasMarkedText = false
        currentPreedit = ""
        currentLocalCandidates = []
        currentLocalHighlightedIndex = 0
        currentDisplayCandidates = []
        currentDisplayHighlightedIndex = 0
        resetEnglishCompositionState()
        resetAIOverlay(hideWindow: true)
        Self.logger.notice(
            "Committed local English candidate length=\(word.utf16.count)"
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
        case let .correction(text), let .memory(text):
            return text
        case let .english(word):
            return word
        case let .multilingual(text):
            return text
        case let .ai(text):
            return text
        case .smart:
            return currentDisplayCandidates[currentDisplayHighlightedIndex]
                .item.text
        }
    }

    private func beginAIShortcut(
        translation: Bool,
        client: any IMKTextInput
    ) -> Bool {
        let preferences = translation ? AIIMEPreferences.translationSnapshot : AIIMEPreferences.aiSnapshot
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
                "Translation shortcut triggered sourceLength=\(source.utf16.count)"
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
                includeRemote: AIIMEPreferences.translationSnapshot.allowed,
                client: client
            )
            return
        }

        aiRequestTask?.cancel()
        aiRequestTask = nil
        aiRequestIdentifier = nil

        let preferences = AIIMEPreferences.aiSnapshot
        let context = aiCandidateRequestContext(
            preferences: preferences,
            client: client,
            localCandidates: currentLocalCandidates
        )
        let jevReviewEnabled = AIIMEPreferences.jevCandidateReviewEnabled
        let jevLocalCandidates = Array(currentLocalCandidates.prefix(4))
        let jevPreviousText = AIIMEPreferences.jevIncludeContext && !IsSecureEventInputEnabled()
            ? aiCandidatePreviousText(client: client) : nil
        let messages = AICandidateGenerator.messages(
            context: context,
            suggestionCount: 3,
            phraseHints: preferences.provider == .niLocal && preferences.contextScope != .none
                ? rimeSession.phraseHints(for: currentPreedit) : [:]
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

        aiRequestTask = Task { [weak self] in
            do {
                let configuration = AIServiceConfiguration(
                    endpoint: preferences.endpoint,
                    model: preferences.model,
                    apiKey: try await preferences.requestAPIKeyWhenReady(),
                    requiresAPIKey: preferences.provider.requiresAPIKey,
                    provider: preferences.provider
                )
                try Task.checkCancellation()
                try configuration.validate()
                let service = OpenAICompatibleClient(configuration: configuration, timeout: 25)
                let response = try await service.complete(
                    messages: messages,
                    purpose: .candidate
                )
                try Task.checkCancellation()
                let suggestions = try AICandidateGenerator.rankedSuggestions(
                    from: response,
                    context: context,
                    limit: 1
                )
                guard let generated = suggestions.first else {
                    throw AIClientError.emptySuggestions
                }
                if case .candidateReference = requestKind,
                    !jevReviewEnabled,
                    AIIMEPreferences.jevCandidateReviewEnabled
                {
                    await MainActor.run { [weak self] in
                        self?.failAIRequest(
                            requestIdentifier,
                            composition: composition,
                            requestKind: requestKind,
                            message: "Jev 审核已开启，请重新请求候选"
                        )
                    }
                    return
                }
                if case .candidateReference = requestKind, jevReviewEnabled {
                    let reviewInput = JevCandidateReviewInput(
                        pinyin: composition,
                        localCandidates: jevLocalCandidates,
                        generatedCandidate: generated,
                        previousText: jevPreviousText
                    )
                    if JevCandidateReviewPolicy.shouldReview(reviewInput) {
                        let mayReview = await MainActor.run { [weak self] in
                            self?.aiRequestIdentifier == requestIdentifier
                                && self?.currentPreedit == composition
                                && AIIMEPreferences.jevCandidateReviewEnabled
                                && !IsSecureEventInputEnabled()
                        }
                        guard mayReview else {
                            await MainActor.run { [weak self] in
                                self?.failAIRequest(
                                    requestIdentifier,
                                    composition: composition,
                                    requestKind: requestKind,
                                    message: "Jev 审核已取消，保留本地候选"
                                )
                            }
                            return
                        }
                        do {
                            let key = try await AIIMEKeychain.inputJevAPIKeyWhenReady()
                            let review = try await JevCandidateReviewClient().review(
                                input: reviewInput,
                                apiKey: key
                            )
                            try Task.checkCancellation()
                            guard review.approved else {
                                await MainActor.run { [weak self] in
                                    self?.failAIRequest(
                                        requestIdentifier,
                                        composition: composition,
                                        requestKind: requestKind,
                                        message: "Jev 建议保留本地候选"
                                    )
                                }
                                return
                            }
                        } catch is CancellationError {
                            return
                        } catch {
                            await MainActor.run { [weak self] in
                                self?.failAIRequest(
                                    requestIdentifier,
                                    composition: composition,
                                    requestKind: requestKind,
                                    message: "Jev 暂不可用，保留本地候选"
                                )
                            }
                            return
                        }
                    }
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

        let preferences = AIIMEPreferences.translationSnapshot
        let useSystemTranslation = preferences.systemTranslationEnabled
            && SystemTranslationService.isAvailable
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
            // Schedule credentials without delaying an available local result.
            if includeRemote { _ = try? preferences.requestAPIKey() }
            guard !Task.isCancelled else { return }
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

            var remoteConfiguration: AIServiceConfiguration?
            var pipelineError: String?
            if includeRemote, seen.count < 2 {
                do {
                    remoteConfiguration = try await Self.remoteTranslationConfigurationWhenReady(
                        preferences: preferences
                    )
                } catch {
                    pipelineError = String(error.localizedDescription.prefix(160))
                }
            }
            guard !Task.isCancelled else { return }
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
                        ),
                        purpose: .translation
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
                AIIMEPreferences.aiCandidatePosition,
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
                    AIIMEPreferences.aiCandidatePosition,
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
        let composition = currentPreedit
        switch candidate.source {
        case let .generated(text):
            rememberTranslationIfNeeded(requestKind, selectedText: text)
            if case .candidateReference = requestKind {
                rememberCandidateSelection(text)
                aiCandidateFeedback.recordSelection(
                    composition: composition,
                    candidate: text
                )
            }
            commitGeneratedCandidate(text, client: client)
        case let .local(index):
            if currentLocalCandidates.indices.contains(index) {
                rememberTranslationIfNeeded(
                    requestKind,
                    selectedText: currentLocalCandidates[index]
                )
            }
            if case .candidateReference = requestKind {
                let selectedText = currentLocalCandidates.indices.contains(index)
                    ? currentLocalCandidates[index]
                    : ""
                let selectedKey = Self.translationKey(selectedText)
                aiCandidateFeedback.recordRejections(
                    composition: composition,
                    candidates: generatedCandidates.map(\.text).filter {
                        Self.translationKey($0) != selectedKey
                    }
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

    private var englishLearningEnabled: Bool {
        let enabled = UserDefaults.standard.object(forKey: AIIMEPreferences.Key.personalEnglishLearningEnabled) as? Bool ?? true
        return enabled && !IsSecureEventInputEnabled()
    }

    private func rememberCandidateSelection(_ text: String) {
        if !englishLearningEnabled, text.unicodeScalars.allSatisfy(\.isASCII) { return }
        if text.contains("@"), !PersonalCompletionToken.isEmail(text) { return }
        if PersonalCompletionToken.isLearnable(text) {
            let code = currentPreedit.filter { $0.isLetter || $0.isNumber }.lowercased()
            let value = text.filter { $0.isLetter || $0.isNumber }.lowercased()
            if code == value { return } // The delivered token is learned once at its boundary.
        }
        localCandidateMemory.record(
            composition: currentPreedit,
            candidate: text
        )
    }

    private func learnDeliveredText(_ text: String) {
        guard englishLearningEnabled else { personalTokenBuffer.reset(); return }
        for token in personalTokenBuffer.append(text) {
            localCandidateMemory.record(composition: token, candidate: token)
        }
    }

    private func finishPersonalToken() {
        guard englishLearningEnabled else { personalTokenBuffer.reset(); return }
        if let token = personalTokenBuffer.finish() {
            localCandidateMemory.record(composition: token, candidate: token)
        }
    }

    private func commitGeneratedCandidate(
        _ candidate: String,
        client: any IMKTextInput
    ) {
        learnDeliveredText(candidate)
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        cancelSmartMarketQuote(clearQuote: true)
        if translationInputMode.isEnabled {
            appendTranslationInputSource(candidate, client: client)
        } else {
            client.insertText(
                candidate,
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
        }
        rimeSession.clear()
        hasMarkedText = false
        currentPreedit = ""
        currentLocalCandidates = []
        currentLocalHighlightedIndex = 0
        currentDisplayCandidates = []
        currentDisplayHighlightedIndex = 0
        resetEnglishCompositionState()
        resetAIOverlay(hideWindow: true)
        Self.logger.notice("Committed a generated candidate")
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

    private func handleTranslationInputKey(
        _ rimeKey: Int,
        modifiers: UInt,
        isRepeat: Bool,
        client: any IMKTextInput
    ) -> Bool? {
        if hasInlineTranslationMarkedText || inlineTranslationTask != nil {
            if rimeKey == 0xff1b {
                cancelInlineTranslation(
                    client: client,
                    restoreSource: true,
                    hideWindow: true
                )
                return true
            }

            // A new keystroke means the user wants to continue editing. Never
            // leave a partial network response in the document: restore the
            // original sentence, then let the key continue through Rime/the
            // host application's normal input path.
            cancelInlineTranslation(
                client: client,
                restoreSource: true,
                hideWindow: true
            )
            return nil
        }

        let inlineShortcut = AIIMEPreferences.inlineTranslationShortcut
        let repeatedSpaceCount = inlineShortcut.repeatedSpaceCount
        let canUseRepeatedSpace = repeatedSpaceCount != nil
            && rimeKey == 0x20
            && modifiers == 0
            && !hasMarkedText
            && isAIOverlayIdle

        if canUseRepeatedSpace, let repeatedSpaceCount {
            if isRepeat {
                flushPendingSpaces(client: client)
                return nil
            }
            return handleTripleSpace(
                client: client,
                requiredCount: repeatedSpaceCount
            )
        }

        if tripleSpaceGesture.pendingCount > 0 {
            flushPendingSpaces(client: client)
        }

        guard translationInputMode.isEnabled else {
            if !translationInputSource.isEmpty || hasTranslationInputMarkedText {
                resetTranslationInputComposition(
                    client: client,
                    hideWindow: true
                )
            }
            return nil
        }
        guard !hasMarkedText else { return nil }

        switch rimeKey {
        case 0x20 where modifiers == 0:
            appendTranslationInputSource(" ", client: client)
            return true
        case 0xff08:
            guard !translationInputSource.isEmpty else { return nil }
            translationInputSource.removeLast()
            refreshTranslationInput(client: client)
            return true
        case 0xff0d:
            guard !translationInputSource.isEmpty else { return nil }
            commitTranslationInput(
                useSource: modifiers & 1 != 0,
                client: client
            )
            return true
        case 0xff1b:
            guard !translationInputSource.isEmpty
                || hasTranslationInputMarkedText
            else {
                return nil
            }
            resetTranslationInputComposition(
                client: client,
                hideWindow: false
            )
            showTranslationInputStatus(client: client)
            return true
        default:
            return nil
        }
    }

    private func matchesDirectInlineTranslationShortcut(
        characters: String?,
        keyCode: UInt16?,
        modifiers: NSEvent.ModifierFlags
    ) -> Bool {
        guard AIIMEPreferences.inlineTranslationShortcut == .controlOptionT
        else {
            return false
        }
        let shortcutModifiers = modifiers.intersection([
            .command,
            .control,
            .option,
            .shift,
        ])
        guard shortcutModifiers == [.control, .option] else { return false }
        return keyCode == 17
            || characters?.lowercased() == "t"
            || characters == "†"
    }

    private func handleDirectInlineTranslationShortcut(
        client: any IMKTextInput,
        isRepeat: Bool
    ) -> Bool {
        guard !isRepeat else { return true }
        guard !hasMarkedText, isAIOverlayIdle else { return true }

        if hasInlineTranslationMarkedText || inlineTranslationTask != nil {
            cancelInlineTranslation(
                client: client,
                restoreSource: true,
                hideWindow: true
            )
            return true
        }
        if tripleSpaceGesture.pendingCount > 0 {
            flushPendingSpaces(client: client)
        }
        let captured = AIIMEPreferences.translationInteractionMode
            == .inlineReplacement
            ? inlineTranslationContext(client: client)
            : nil
        performInlineTranslationShortcut(
            context: captured?.context,
            client: client
        )
        return true
    }

    private func handleTripleSpace(
        client: any IMKTextInput,
        requiredCount: Int
    ) -> Bool {
        tripleSpaceClient = client
        let result = tripleSpaceGesture.registerSpace(
            at: ProcessInfo.processInfo.systemUptime,
            requiredCount: requiredCount
        )
        switch result {
        case let .pending(count):
            if count == 1, !translationInputMode.isEnabled {
                let captured = inlineTranslationContext(client: client)
                pendingInlineTranslationContext = captured?.context
                pendingTripleSpaceReplacedSelection =
                    captured?.usesSelectedText == true
                // Use the remainder of the three-key gesture to warm the
                // local language session and the provider's HTTP/TLS path.
                prepareTranslationInputServices()
            }
            schedulePendingSpaceFlush(client: client)
            if !translationInputMode.isEnabled
                || translationInputSource.isEmpty
            {
                if !pendingTripleSpaceReplacedSelection {
                    setTripleSpaceMarkedText(count: count, client: client)
                }
            }
        case .triggered:
            let capturedContext = pendingInlineTranslationContext
            cancelPendingSpaceFlush()
            clearTripleSpaceMarkedText(client: client)
            resetPendingInlineTranslationContext()
            performInlineTranslationShortcut(
                context: capturedContext,
                client: client
            )
        }
        return true
    }

    private func performInlineTranslationShortcut(
        context: InlineTranslationContext?,
        client: any IMKTextInput
    ) {
        let interaction = AIIMEPreferences.translationInteractionMode
        if interaction == .continuousInput || translationInputMode.isEnabled {
            _ = toggleContinuousTranslationInput(client: client)
            return
        }
        if let context {
            beginInlineTranslation(
                context,
                client: client
            )
            return
        }

        _ = toggleContinuousTranslationInput(client: client)
    }

    @discardableResult
    private func toggleContinuousTranslationInput(
        client: any IMKTextInput
    ) -> Bool {
        let enabled = translationInputMode.toggle()
        if enabled {
            resetTranslationInputComposition(client: client, hideWindow: true)
            prepareTranslationInputServices()
            showTranslationInputStatus(client: client)
            Self.logger.notice("Translation input mode enabled")
        } else {
            finishTranslationInputMode(
                client: client,
                commitPending: true
            )
            Self.logger.notice("Translation input mode disabled")
        }
        return enabled
    }

    private func schedulePendingSpaceFlush(client: any IMKTextInput) {
        tripleSpaceFlushTask?.cancel()
        let identifier = UUID()
        tripleSpaceFlushIdentifier = identifier
        tripleSpaceClient = client
        let delay = UInt64(
            (tripleSpaceGesture.maximumInterval * 1_000_000_000).rounded()
        )
        tripleSpaceFlushTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: delay)
            } catch {
                return
            }
            guard !Task.isCancelled else { return }
            await MainActor.run { [weak self] in
                guard
                    let self,
                    self.tripleSpaceFlushIdentifier == identifier,
                    let client = self.tripleSpaceClient
                else {
                    return
                }
                self.flushPendingSpaces(client: client)
            }
        }
    }

    private func flushPendingSpaces(client: any IMKTextInput) {
        let count = tripleSpaceGesture.takePendingSpaces()
        cancelPendingSpaceFlush()
        guard count > 0 else { return }
        clearTripleSpaceMarkedText(client: client)
        let spaces = String(repeating: " ", count: count)
        if translationInputMode.isEnabled,
            !translationInputSource.isEmpty
        {
            appendTranslationInputSource(spaces, client: client)
        } else {
            client.insertText(
                spaces,
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
        }
        resetPendingInlineTranslationContext()
    }

    private func cancelPendingSpaceFlush() {
        tripleSpaceFlushTask?.cancel()
        tripleSpaceFlushTask = nil
        tripleSpaceFlushIdentifier = nil
        tripleSpaceClient = nil
    }

    private func resetPendingInlineTranslationContext() {
        pendingInlineTranslationContext = nil
        pendingTripleSpaceReplacedSelection = false
    }

    private func setTripleSpaceMarkedText(
        count: Int,
        client: any IMKTextInput
    ) {
        let spaces = String(repeating: " ", count: count)
        client.setMarkedText(
            spaces,
            selectionRange: NSRange(location: spaces.utf16.count, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        hasTripleSpaceMarkedText = true
    }

    private func clearTripleSpaceMarkedText(client: any IMKTextInput) {
        guard hasTripleSpaceMarkedText else { return }
        client.setMarkedText(
            "",
            selectionRange: NSRange(location: 0, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        hasTripleSpaceMarkedText = false
    }

    private func inlineTranslationContext(
        client: any IMKTextInput
    ) -> (context: InlineTranslationContext, usesSelectedText: Bool)? {
        let selection = client.selectedRange()
        guard
            selection.location != NSNotFound,
            selection.length != NSNotFound
        else {
            return nil
        }

        if selection.length > 0 {
            guard
                let attributed = client.attributedSubstring(from: selection),
                attributed.length == selection.length,
                let context = InlineTranslationContextResolver.selectedText(
                    attributed.string,
                    documentRange: selection
                )
            else {
                return nil
            }
            return (context, true)
        }

        guard selection.location > 0 else { return nil }
        let lookbackLength = min(selection.location, 480)
        let lookbackRange = NSRange(
            location: selection.location - lookbackLength,
            length: lookbackLength
        )
        guard
            let attributed = client.attributedSubstring(from: lookbackRange),
            attributed.length == lookbackRange.length,
            let context = InlineTranslationContextResolver.recentSentence(
                in: attributed.string,
                documentOffset: lookbackRange.location
            )
        else {
            return nil
        }
        return (context, false)
    }

    private func beginInlineTranslation(
        _ context: InlineTranslationContext,
        client: any IMKTextInput
    ) {
        inlineTranslationTask?.cancel()
        let identifier = UUID()
        inlineTranslationSource = context.source
        inlineTranslationCurrentText = nil
        inlineTranslationRequestIdentifier = identifier
        inlineTranslationClient = client
        inlineTranslationReplacementRange = context.replacementRange
        inlineTranslationInitialSelectionRange = client.selectedRange()
        captureInlineTranslationSelectionWrapper(
            context: context,
            client: client
        )
        hasInlineTranslationMarkedText = true
        hasTripleSpaceMarkedText = false
        showInlineTranslationPreview(
            "正在翻译…",
            source: context.source,
            client: client
        )

        if let localResult = bestLocalTranslation(for: context.source) {
            inlineTranslationTask = Task { [weak self] in
                do {
                    try await self?.progressivelyRevealInlineTranslation(
                        localResult,
                        identifier: identifier,
                        source: context.source
                    )
                    try Task.checkCancellation()
                    await MainActor.run { [weak self] in
                        self?.finishInlineTranslation(
                            identifier,
                            source: context.source,
                            result: localResult
                        )
                    }
                } catch {
                    return
                }
            }
            Self.logger.notice("Started cached inline translation")
            return
        }

        let preferences = AIIMEPreferences.translationSnapshot
        let useSystemTranslation = preferences.systemTranslationEnabled
            && SystemTranslationService.isAvailable
        let useRemote = AITranslationNetworkPolicy.allowsRemoteRequest(
            aiAllowed: preferences.allowed,
            automaticEnrichmentEnabled: preferences.automaticTranslationNetworkEnabled,
            purpose: .userInitiated
        )

        guard useSystemTranslation || useRemote else {
            let message: String
            if !preferences.allowed {
                message = preferences.provider == .niLocal
                    ? "本地模型尚未就绪，请在设置中查看状态；已保留原文"
                    : "未开启联网 AI，且本机离线翻译不可用；已保留原文"
            } else {
                message = "没有可用的翻译服务，已保留原文"
            }
            failInlineTranslation(
                identifier,
                source: context.source,
                message: message
            )
            return
        }

        inlineTranslationTask = Task { [weak self] in
            do {
                let outcome: TranslationInputOutcome? = await withTaskGroup(
                    of: TranslationInputOutcome?.self
                ) { group -> TranslationInputOutcome? in
                    if useSystemTranslation {
                        group.addTask {
                            guard let value = await SystemTranslationService
                                .translateInstalledLanguage(context.source)
                            else {
                                return nil
                            }
                            return TranslationInputOutcome(
                                text: value,
                                backend: .system
                            )
                        }
                    }
                    if useRemote {
                        group.addTask { [weak self] in
                            let messages = AIStreamingTranslationGenerator
                                .messages(text: context.source)
                            do {
                                let configuration = try await Self.remoteTranslationConfigurationWhenReady(
                                    preferences: preferences
                                )
                                let service = OpenAICompatibleClient(configuration: configuration, timeout: 12)
                                let response: String
                                do {
                                    response = try await service.stream(
                                        messages: messages,
                                        purpose: .translation
                                    ) { [weak self] partialResponse in
                                        guard
                                            !Task.isCancelled,
                                            let partial =
                                                AIStreamingTranslationGenerator
                                                .displayText(
                                                    from: partialResponse
                                                )
                                        else {
                                            return
                                        }
                                        await MainActor.run { [weak self] in
                                            self?.applyInlineTranslationPartial(
                                                partial,
                                                identifier: identifier,
                                                source: context.source
                                            )
                                        }
                                    }
                                } catch is CancellationError {
                                    return nil
                                } catch {
                                    guard !Task.isCancelled else { return nil }
                                    response = try await service.complete(
                                        messages: messages,
                                        purpose: .translation
                                    )
                                }
                                let value = try AIStreamingTranslationGenerator
                                    .translation(
                                        from: response,
                                        source: context.source
                                    )
                                return TranslationInputOutcome(
                                    text: value,
                                    backend: .remote
                                )
                            } catch {
                                guard !Task.isCancelled else { return nil }
                                Self.logger.debug(
                                    "Inline remote translation failed errorType=\(String(describing: type(of: error)), privacy: .public) reason=\(error.localizedDescription, privacy: .private)"
                                )
                                return nil
                            }
                        }
                    }

                    while let candidate = await group.next() {
                        guard let candidate else { continue }
                        group.cancelAll()
                        return candidate
                    }
                    return nil
                }
                try Task.checkCancellation()
                guard let outcome else {
                    throw AIClientError.emptyTranslations
                }

                if outcome.backend == .system, let self {
                    try await self.progressivelyRevealInlineTranslation(
                        outcome.text,
                        identifier: identifier,
                        source: context.source
                    )
                }
                try Task.checkCancellation()
                await MainActor.run { [weak self] in
                    self?.finishInlineTranslation(
                        identifier,
                        source: context.source,
                        result: outcome.text
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled, !AIClientCancellationPolicy.isCancellation(error) else { return }
                Self.logger.notice("Inline translation request=\(identifier.uuidString, privacy: .public) phase=failed reason=\(AIRequestFailure(error).rawValue, privacy: .public)")
                await MainActor.run { [weak self] in
                    self?.failInlineTranslation(
                        identifier,
                        source: context.source,
                        message: "翻译未完成，已保留原文；可再按快捷键重试"
                    )
                }
            }
        }
        Self.logger.notice("Started one-shot inline translation")
    }

    private func progressivelyRevealInlineTranslation(
        _ result: String,
        identifier: UUID,
        source: String
    ) async throws {
        let characters = Array(result)
        guard !characters.isEmpty else { return }
        let chunkSize = max(1, (characters.count + 5) / 6)
        var visibleCount = min(chunkSize, characters.count)
        while true {
            try Task.checkCancellation()
            let partial = String(characters.prefix(visibleCount))
            await MainActor.run { [weak self] in
                self?.applyInlineTranslationPartial(
                    partial,
                    identifier: identifier,
                    source: source
                )
            }
            guard visibleCount < characters.count else { break }
            try await Task.sleep(nanoseconds: 16_000_000)
            visibleCount = min(visibleCount + chunkSize, characters.count)
        }
    }

    private func applyInlineTranslationPartial(
        _ partial: String,
        identifier: UUID,
        source: String
    ) {
        guard
            let value = AIStreamingTranslationGenerator.displayText(
                from: partial
            ),
            inlineTranslationRequestIdentifier == identifier,
            inlineTranslationSource == source,
            hasInlineTranslationMarkedText,
            let client = inlineTranslationClient
        else {
            return
        }
        inlineTranslationCurrentText = value
        showInlineTranslationPreview(
            value,
            source: source,
            client: client
        )
    }

    private func finishInlineTranslation(
        _ identifier: UUID,
        source: String,
        result: String
    ) {
        let value = result.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !value.isEmpty,
            inlineTranslationRequestIdentifier == identifier,
            inlineTranslationSource == source,
            hasInlineTranslationMarkedText,
            let client = inlineTranslationClient
        else {
            return
        }

        switch prepareInlineTranslationReplacement(client: client) {
        case .animationReady:
            beginInlineTranslationAnimation(
                identifier,
                source: source,
                result: value,
                client: client
            )
            return
        case let .keyboardSelectionRequired(request):
            beginInlineTranslationKeyboardSelection(
                identifier,
                source: source,
                result: value,
                request: request
            )
            return
        case .permissionRequired:
            failInlineTranslation(
                identifier,
                source: source,
                message: "需要开启微信/网页兼容权限；请前往 Ni输入法设置 → 快捷键"
            )
            return
        case .unsupported:
            failInlineTranslation(
                identifier,
                source: source,
                message: "当前编辑器无法安全替换原文，已保留原文；可先选中文字再试"
            )
            return
        }
    }

    private func prepareInlineTranslationReplacement(
        client: any IMKTextInput
    ) -> InlineTranslationPreparationResult {
        guard
            let replacementRange = inlineTranslationReplacementRange,
            replacementRange.location != NSNotFound,
            let initialSelection = inlineTranslationInitialSelectionRange,
            initialSelection.location != NSNotFound,
            client.selectedRange() == initialSelection
        else {
            return .unsupported
        }

        if initialSelection.length > 0 {
            guard inlineTranslationSelectionWrapperIsValid else {
                return .unsupported
            }
            return .animationReady
        }

        guard
            initialSelection.location == NSMaxRange(replacementRange),
            let sourceText = client.attributedSubstring(
                from: replacementRange
            )?.string,
            sourceText == inlineTranslationSource
        else {
            return .unsupported
        }

        if selectInlineTranslationSourceUsingTextClient(
            replacementRange,
            client: client
        ) {
            Self.logger.debug("Inline replacement selected through text client")
            return .animationReady
        }

        // Electron/WebKit editors can expose readable IMK ranges while
        // refusing both explicit replacement and responder commands. With
        // user-granted Accessibility access, select the exact verified source
        // in the focused editor; IMK still performs the sole text insertion.
        let accessibilityRangeResult = InlineTranslationAccessibilityBridge
            .selectSourceImmediatelyBeforeCaret(inlineTranslationSource)
        switch accessibilityRangeResult {
        case .selected:
            Self.logger.debug("Inline replacement selected through AX range")
            return .animationReady
        case .selectedNeedsClientVerification:
            if waitForInlineTranslationClientSelection(
                replacementRange,
                client: client
            ) {
                Self.logger.debug("AX selection verified through IMK")
                return .animationReady
            }
            InlineTranslationAccessibilityBridge.restoreCaretAfterSelection()
            Self.logger.notice("AX selection was not reflected by IMK; restored caret")
        case .keyboardSelectionRequired:
            break
        case .permissionRequired:
            return .permissionRequired
        case .unsupported:
            break
        }

        // WeChat and some Chromium editors support ordinary keyboard
        // selection even when their Accessibility text-range attributes are
        // unavailable. This path is permission-gated and source-verified.
        switch InlineTranslationAccessibilityBridge
            .prepareSourceSelectionUsingKeyboard(inlineTranslationSource)
        {
        case .selected:
            Self.logger.debug("Keyboard selection verified through AX")
            return .animationReady
        case .selectedNeedsClientVerification:
            if waitForInlineTranslationClientSelection(
                replacementRange,
                client: client
            ) {
                Self.logger.debug("Keyboard selection verified through IMK")
                return .animationReady
            }
            InlineTranslationAccessibilityBridge.restoreCaretAfterSelection()
            Self.logger.notice(
                "Unverified keyboard selection rejected; restored visible selection"
            )
            return .unsupported
        case let .keyboardSelectionRequired(request):
            guard InlineTranslationDeterministicSelectionPolicy.isEligible(
                source: inlineTranslationSource,
                sourceWasVerifiedBeforeSelection: true,
                postedBackwardStepCount: request.stepCount,
                targetRemainedFrontmost: true
            ) else {
                return .unsupported
            }
            return .keyboardSelectionRequired(request)
        case .permissionRequired:
            return .permissionRequired
        case .unsupported:
            return .unsupported
        }
    }

    private func beginInlineTranslationKeyboardSelection(
        _ identifier: UUID,
        source: String,
        result: String,
        request: InlineTranslationKeyboardSelectionRequest
    ) {
        let coordinator = InlineTranslationSyntheticKeyCoordinator.shared
        let token = coordinator.begin(expectedCount: request.stepCount)
        inlineTranslationKeyboardSelectionToken = token
        inlineTranslationKeyboardSelectionRequest = request
        inlineTranslationTask = Task { [self] in
            do {
                // Return from the current InputMethodKit callback before the
                // first synthetic event is posted. Otherwise those events
                // re-enter this session while it is still preparing them.
                try await Task.sleep(nanoseconds: 12_000_000)
                guard coordinator.isActive(token) else { return }
                guard await InlineTranslationAccessibilityBridge
                    .postSourceSelectionUsingKeyboard(request)
                else {
                    await MainActor.run {
                        self.failInlineTranslationKeyboardSelection(
                            identifier,
                            source: source,
                            request: request,
                            token: token,
                            message: "当前编辑器无法完成原文选择，已保留原文"
                        )
                    }
                    return
                }

                let timeout = min(
                    2.5,
                    max(0.7, 0.35 + Double(request.stepCount) * 0.015)
                )
                let deadline = ProcessInfo.processInfo.systemUptime + timeout
                while coordinator.isActive(token),
                    !coordinator.allEventsConsumed(for: token),
                    ProcessInfo.processInfo.systemUptime < deadline
                {
                    try await Task.sleep(nanoseconds: 10_000_000)
                }
                guard coordinator.allEventsConsumed(for: token) else {
                    await MainActor.run {
                        self.failInlineTranslationKeyboardSelection(
                            identifier,
                            source: source,
                            request: request,
                            token: token,
                            message: "当前编辑器未完成原文选择，已保留原文"
                        )
                    }
                    return
                }

                // The input method observes a synthetic key before the host
                // editor applies it. Leave one display turn after the final
                // callback so setMarkedText replaces the real visible range.
                try await Task.sleep(nanoseconds: 55_000_000)
                await MainActor.run {
                    self.completeInlineTranslationKeyboardSelection(
                        identifier,
                        source: source,
                        result: result,
                        request: request,
                        token: token
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run {
                    self.failInlineTranslationKeyboardSelection(
                        identifier,
                        source: source,
                        request: request,
                        token: token,
                        message: "原位翻译被中断，已保留原文"
                    )
                }
            }
        }
        Self.logger.notice(
            "Scheduled asynchronous keyboard selection steps=\(request.stepCount, privacy: .public)"
        )
    }

    private func completeInlineTranslationKeyboardSelection(
        _ identifier: UUID,
        source: String,
        result: String,
        request: InlineTranslationKeyboardSelectionRequest,
        token: InlineTranslationSyntheticKeyCoordinator.Token
    ) {
        let coordinator = InlineTranslationSyntheticKeyCoordinator.shared
        guard
            inlineTranslationRequestIdentifier == identifier,
            inlineTranslationSource == source,
            inlineTranslationKeyboardSelectionToken == token,
            coordinator.isActive(token),
            coordinator.allEventsConsumed(for: token),
            InlineTranslationAccessibilityBridge
                .keyboardSelectionTargetIsStillFrontmost(request),
            let client = (coordinator.latestClient(for: token)
                as? IMKTextInput) ?? inlineTranslationClient
        else {
            failInlineTranslationKeyboardSelection(
                identifier,
                source: source,
                request: request,
                token: token,
                message: "目标窗口已变化，已取消原位翻译"
            )
            return
        }

        inlineTranslationClient = client
        beginInlineTranslationAnimation(
            identifier,
            source: source,
            result: result,
            client: client
        )
        coordinator.end(token)
        inlineTranslationKeyboardSelectionToken = nil
        inlineTranslationKeyboardSelectionRequest = nil
        Self.logger.notice(
            "Completed asynchronous keyboard selection and started replacement animation"
        )
    }

    private func failInlineTranslationKeyboardSelection(
        _ identifier: UUID,
        source: String,
        request: InlineTranslationKeyboardSelectionRequest,
        token: InlineTranslationSyntheticKeyCoordinator.Token,
        message: String
    ) {
        let coordinator = InlineTranslationSyntheticKeyCoordinator.shared
        let selectedSomething = coordinator.consumedCount(for: token) > 0
        coordinator.end(token)
        inlineTranslationKeyboardSelectionToken = nil
        inlineTranslationKeyboardSelectionRequest = nil
        if selectedSomething,
            InlineTranslationAccessibilityBridge
                .keyboardSelectionTargetIsStillFrontmost(request)
        {
            InlineTranslationAccessibilityBridge
                .restoreCaretAfterKeyboardSelection(request)
        }
        failInlineTranslation(
            identifier,
            source: source,
            message: message
        )
    }

    private func beginInlineTranslationAnimation(
        _ identifier: UUID,
        source: String,
        result: String,
        client: any IMKTextInput
    ) {
        let prefix = inlineTranslationSelectionPrefix
        let suffix = inlineTranslationSelectionSuffix
        setInlineTranslationAnimationMarkedText(
            prefix + source + suffix,
            client: client
        )
        inlineTranslationAnimationHasMarkedText = true
        let candidateWindow = candidateWindow
        MainActor.assumeIsolated {
            candidateWindow.hide()
        }

        let plan = InlineTranslationAnimationPolicy.plan(
            sourceCharacterCount: source.count,
            translationCharacterCount: result.count
        )
        inlineTranslationTask = Task { [self] in
            do {
                try await self.animateInlineTranslation(
                    identifier,
                    source: source,
                    result: result,
                    prefix: prefix,
                    suffix: suffix,
                    plan: plan
                )
                try Task.checkCancellation()
                await MainActor.run {
                    self.completeInlineTranslationAnimation(
                        identifier,
                        source: source,
                        result: result,
                        prefix: prefix,
                        suffix: suffix
                    )
                }
            } catch {
                return
            }
        }
        Self.logger.notice(
            "Started inline replacement animation sourceLength=\(source.utf16.count) resultLength=\(result.utf16.count)"
        )
    }

    private func animateInlineTranslation(
        _ identifier: UUID,
        source: String,
        result: String,
        prefix: String,
        suffix: String,
        plan: InlineTranslationAnimationPlan
    ) async throws {
        let sourceCharacters = Array(source)
        var remainingSourceCount = sourceCharacters.count
        while remainingSourceCount > 0 {
            try Task.checkCancellation()
            remainingSourceCount = max(
                0,
                remainingSourceCount - plan.deletionCharactersPerFrame
            )
            let visibleSource = String(
                sourceCharacters.prefix(remainingSourceCount)
            )
            await MainActor.run { [weak self] in
                self?.updateInlineTranslationAnimationMarkedText(
                    prefix + visibleSource + suffix,
                    identifier: identifier,
                    source: source
                )
            }
            try await Task.sleep(
                nanoseconds: plan.frameIntervalNanoseconds
            )
        }

        if !source.isEmpty, !result.isEmpty {
            try await Task.sleep(
                nanoseconds: plan.transitionPauseNanoseconds
            )
        }

        let resultCharacters = Array(result)
        var visibleResultCount = 0
        while visibleResultCount < resultCharacters.count {
            try Task.checkCancellation()
            visibleResultCount = min(
                resultCharacters.count,
                visibleResultCount + plan.insertionCharactersPerFrame
            )
            let visibleResult = String(
                resultCharacters.prefix(visibleResultCount)
            )
            await MainActor.run { [weak self] in
                self?.updateInlineTranslationAnimationMarkedText(
                    prefix + visibleResult + suffix,
                    identifier: identifier,
                    source: source
                )
            }
            if visibleResultCount < resultCharacters.count {
                try await Task.sleep(
                    nanoseconds: plan.frameIntervalNanoseconds
                )
            }
        }
    }

    private func updateInlineTranslationAnimationMarkedText(
        _ text: String,
        identifier: UUID,
        source: String
    ) {
        guard
            inlineTranslationRequestIdentifier == identifier,
            inlineTranslationSource == source,
            inlineTranslationAnimationHasMarkedText,
            let client = inlineTranslationClient
        else {
            return
        }
        setInlineTranslationAnimationMarkedText(text, client: client)
    }

    private func setInlineTranslationAnimationMarkedText(
        _ text: String,
        client: any IMKTextInput
    ) {
        client.setMarkedText(
            text,
            selectionRange: NSRange(
                location: text.utf16.count,
                length: 0
            ),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
    }

    private func completeInlineTranslationAnimation(
        _ identifier: UUID,
        source: String,
        result: String,
        prefix: String,
        suffix: String
    ) {
        guard
            inlineTranslationRequestIdentifier == identifier,
            inlineTranslationSource == source,
            inlineTranslationAnimationHasMarkedText,
            let client = inlineTranslationClient
        else {
            return
        }
        client.insertText(
            prefix + result + suffix,
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        inlineTranslationAnimationHasMarkedText = false
        translationCache.store(source: source, translation: result)
        translationMemory.record(source: source, translation: result)
        inlineTranslationCurrentText = result
        clearInlineTranslationState()
        let candidateWindow = candidateWindow
        MainActor.assumeIsolated {
            candidateWindow.hide()
        }
        Self.logger.notice("Committed animated one-shot inline translation")
    }

    private func inlineTranslationClientSelectionIsVerified(
        _ replacementRange: NSRange,
        client: any IMKTextInput
    ) -> Bool {
        let selection = client.selectedRange()
        return selection == replacementRange
            && client.attributedSubstring(from: selection)?.string
                == inlineTranslationSource
    }

    private func waitForInlineTranslationClientSelection(
        _ replacementRange: NSRange,
        client: any IMKTextInput
    ) -> Bool {
        // Accessibility and synthetic key events are delivered to another
        // process. Electron/Chromium and WeChat can publish their updated IMK
        // selection one or two run-loop turns later, so do not reject a valid
        // selection based on the very first synchronous read.
        for attempt in 0..<6 {
            if inlineTranslationClientSelectionIsVerified(
                replacementRange,
                client: client
            ) {
                return true
            }
            if attempt < 5 {
                Thread.sleep(forTimeInterval: 0.02)
            }
        }
        return false
    }

    private func selectInlineTranslationSourceUsingTextClient(
        _ replacementRange: NSRange,
        client: any IMKTextInput
    ) -> Bool {
        // Native editors accept standard responder selection commands. This
        // remains the permission-free first choice.
        var selectedSource = ""
        for character in inlineTranslationSource.reversed() {
            guard AIIMEPerformTextInputCommand(
                client,
                #selector(NSResponder.moveBackwardAndModifySelection(_:))
            ) else {
                restoreInlineTranslationCaret(client: client)
                return false
            }
            selectedSource.insert(character, at: selectedSource.startIndex)
            let selectedLength = selectedSource.utf16.count
            let expectedRange = NSRange(
                location: NSMaxRange(replacementRange) - selectedLength,
                length: selectedLength
            )
            guard
                client.selectedRange() == expectedRange,
                client.attributedSubstring(from: expectedRange)?.string
                    == selectedSource
            else {
                // A remote editor can accept the command while publishing its
                // old selection range. Stop after the first stale step and
                // ask it to collapse any asynchronous selection before the
                // permission-gated fallback runs.
                _ = AIIMEPerformTextInputCommand(
                    client,
                    #selector(NSResponder.moveForward(_:))
                )
                return false
            }
        }

        guard
            client.selectedRange() == replacementRange,
            client.attributedSubstring(from: replacementRange)?.string
                == inlineTranslationSource
        else {
            restoreInlineTranslationCaret(client: client)
            return false
        }
        return true
    }

    private func restoreInlineTranslationCaret(client: any IMKTextInput) {
        let selection = client.selectedRange()
        guard selection.location != NSNotFound, selection.length > 0 else {
            return
        }
        _ = AIIMEPerformTextInputCommand(
            client,
            #selector(NSResponder.moveForward(_:))
        )
    }

    private func captureInlineTranslationSelectionWrapper(
        context: InlineTranslationContext,
        client: any IMKTextInput
    ) {
        inlineTranslationSelectionPrefix = ""
        inlineTranslationSelectionSuffix = ""
        inlineTranslationSelectionWrapperIsValid = false

        guard
            let selection = inlineTranslationInitialSelectionRange,
            selection.location != NSNotFound
        else {
            return
        }
        guard selection.length > 0 else {
            inlineTranslationSelectionWrapperIsValid = true
            return
        }

        if selection == context.replacementRange {
            inlineTranslationSelectionWrapperIsValid = true
            return
        }

        let selectionEnd = NSMaxRange(selection)
        let contextEnd = NSMaxRange(context.replacementRange)
        guard
            context.replacementRange.location >= selection.location,
            contextEnd <= selectionEnd
        else {
            return
        }

        let prefixRange = NSRange(
            location: selection.location,
            length: context.replacementRange.location - selection.location
        )
        let suffixRange = NSRange(
            location: contextEnd,
            length: selectionEnd - contextEnd
        )
        let prefix = prefixRange.length == 0
            ? ""
            : client.attributedSubstring(from: prefixRange)?.string
        let suffix = suffixRange.length == 0
            ? ""
            : client.attributedSubstring(from: suffixRange)?.string
        guard let prefix, let suffix else {
            return
        }
        inlineTranslationSelectionPrefix = prefix
        inlineTranslationSelectionSuffix = suffix
        inlineTranslationSelectionWrapperIsValid = true
    }

    private func showInlineTranslationPreview(
        _ value: String,
        source: String,
        client: any IMKTextInput
    ) {
        guard !value.isEmpty else { return }
        let direction = TranslationInputDirection.detect(in: source)
        let rect = caretRect(client: client, preedit: source)
        let candidateWindow = candidateWindow
        MainActor.assumeIsolated {
            candidateWindow.show(
                preedit: "原位翻译 · \(direction.label)",
                items: [CandidateDisplayItem(text: value)],
                highlightedIndex: -1,
                caretRect: rect,
                showNumbersOverride: false,
                actionHint: "Esc 取消"
            )
        }
    }

    private func failInlineTranslation(
        _ identifier: UUID,
        source: String,
        message: String
    ) {
        guard
            inlineTranslationRequestIdentifier == identifier,
            inlineTranslationSource == source
        else {
            return
        }
        let client = inlineTranslationClient
        cancelInlineTranslation(
            client: client,
            restoreSource: true,
            hideWindow: false
        )
        guard let client else { return }
        let rect = caretRect(client: client, preedit: source)
        let candidateWindow = candidateWindow
        MainActor.assumeIsolated {
            candidateWindow.show(
                preedit: "原位翻译",
                items: [CandidateDisplayItem(text: message)],
                highlightedIndex: -1,
                caretRect: rect,
                showNumbersOverride: false
            )
        }
        Self.logger.error("One-shot inline translation failed")
    }

    private func cancelInlineTranslation(
        client: (any IMKTextInput)?,
        restoreSource: Bool,
        hideWindow: Bool
    ) {
        inlineTranslationTask?.cancel()
        if let token = inlineTranslationKeyboardSelectionToken,
            let request = inlineTranslationKeyboardSelectionRequest
        {
            let coordinator = InlineTranslationSyntheticKeyCoordinator.shared
            let selectedSomething = coordinator.consumedCount(for: token) > 0
            coordinator.end(token)
            if selectedSomething,
                InlineTranslationAccessibilityBridge
                    .keyboardSelectionTargetIsStillFrontmost(request)
            {
                InlineTranslationAccessibilityBridge
                    .restoreCaretAfterKeyboardSelection(request)
            }
            inlineTranslationKeyboardSelectionToken = nil
            inlineTranslationKeyboardSelectionRequest = nil
        }
        if restoreSource,
            inlineTranslationAnimationHasMarkedText,
            let client
        {
            client.insertText(
                inlineTranslationSelectionPrefix
                    + inlineTranslationSource
                    + inlineTranslationSelectionSuffix,
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            inlineTranslationAnimationHasMarkedText = false
        }
        clearInlineTranslationState()
        if hideWindow {
            let candidateWindow = candidateWindow
            MainActor.assumeIsolated {
                candidateWindow.hide()
            }
        }
    }

    private func clearInlineTranslationState() {
        inlineTranslationTask?.cancel()
        inlineTranslationTask = nil
        if let token = inlineTranslationKeyboardSelectionToken {
            InlineTranslationSyntheticKeyCoordinator.shared.end(token)
        }
        inlineTranslationKeyboardSelectionToken = nil
        inlineTranslationKeyboardSelectionRequest = nil
        inlineTranslationRequestIdentifier = nil
        inlineTranslationClient = nil
        inlineTranslationReplacementRange = nil
        inlineTranslationInitialSelectionRange = nil
        inlineTranslationSelectionPrefix = ""
        inlineTranslationSelectionSuffix = ""
        inlineTranslationSelectionWrapperIsValid = false
        inlineTranslationAnimationHasMarkedText = false
        inlineTranslationSource = ""
        inlineTranslationCurrentText = nil
        hasInlineTranslationMarkedText = false
    }

    private func appendTranslationInputSource(
        _ text: String,
        client: any IMKTextInput
    ) {
        guard !text.isEmpty else { return }
        translationInputSource.append(text)
        refreshTranslationInput(
            client: client,
            debounceNanoseconds: TranslationInputLatencyPolicy
                .debounceNanoseconds(appendedText: text)
        )
    }

    private func refreshTranslationInput(
        client: any IMKTextInput,
        debounceNanoseconds: UInt64 = TranslationInputLatencyPolicy
            .debounceNanoseconds(appendedText: nil)
    ) {
        translationInputTask?.cancel()
        translationInputTask = nil
        translationInputRequestIdentifier = nil
        translationInputClient = client
        translationInputIsLoading = false

        let source = translationInputSource.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !source.isEmpty else {
            translationInputResult = nil
            updateTranslationInputMarkedText(client: client)
            showTranslationInputStatus(client: client)
            return
        }

        translationInputResult = bestLocalTranslation(for: source)
        updateTranslationInputMarkedText(client: client)
        showTranslationInputStatus(client: client)
        startTranslationInputRequest(
            source: source,
            client: client,
            debounceNanoseconds: debounceNanoseconds
        )
    }

    private func bestLocalTranslation(for source: String) -> String? {
        localTranslationCandidates(for: source).first?.text
    }

    private func remoteTranslationConfiguration(
        preferences: AIPreferencesSnapshot,
        purpose: AITranslationNetworkPurpose
    ) throws -> AIServiceConfiguration? {
        guard AITranslationNetworkPolicy.allowsRemoteRequest(
            aiAllowed: preferences.allowed,
            automaticEnrichmentEnabled:
                preferences.automaticTranslationNetworkEnabled,
            purpose: purpose
        ) else {
            return nil
        }
        let configuration = AIServiceConfiguration(
            endpoint: preferences.endpoint,
            model: preferences.resolvedTranslationModel,
            apiKey: try preferences.requestAPIKey(),
            requiresAPIKey: preferences.provider.requiresAPIKey,
            provider: preferences.provider
        )
        try configuration.validate()
        return configuration
    }

    private func prepareTranslationInputServices() {
        let preferences = AIIMEPreferences.translationSnapshot
        let remoteClient = try? remoteTranslationConfiguration(
            preferences: preferences,
            purpose: .userInitiated
        ).map {
            OpenAICompatibleClient(configuration: $0, timeout: 3)
        }

        Task {
            async let systemPreparation: Void = SystemTranslationService
                .prepareInstalledLanguages()
            if let remoteClient {
                await remoteClient.prewarmConnection()
            }
            _ = await systemPreparation
        }
    }

    private static func remoteTranslationConfigurationWhenReady(
        preferences: AIPreferencesSnapshot
    ) async throws -> AIServiceConfiguration {
        let configuration = AIServiceConfiguration(
            endpoint: preferences.endpoint,
            model: preferences.resolvedTranslationModel,
            apiKey: try await preferences.requestAPIKeyWhenReady(),
            requiresAPIKey: preferences.provider.requiresAPIKey,
            provider: preferences.provider
        )
        try Task.checkCancellation()
        try configuration.validate()
        return configuration
    }

    private func startTranslationInputRequest(
        source: String,
        client: any IMKTextInput,
        debounceNanoseconds: UInt64
    ) {
        let preferences = AIIMEPreferences.translationSnapshot
        let useSystemTranslation = preferences.systemTranslationEnabled
            && SystemTranslationService.isAvailable

        let useRemote = AITranslationNetworkPolicy.allowsRemoteRequest(
            aiAllowed: preferences.allowed,
            automaticEnrichmentEnabled: preferences.automaticTranslationNetworkEnabled,
            purpose: .userInitiated
        )

        guard useSystemTranslation || useRemote else {
            return
        }

        let identifier = UUID()
        let immediateResult = translationInputResult
        translationInputIsLoading = true
        translationInputRequestIdentifier = identifier
        translationInputClient = client
        showTranslationInputStatus(client: client)
        translationInputTask = Task { [weak self] in
            do {
                try await Task.sleep(nanoseconds: debounceNanoseconds)
                let outcome: TranslationInputOutcome? = await withTaskGroup(
                    of: TranslationInputOutcome?.self
                ) { group -> TranslationInputOutcome? in
                    if useSystemTranslation {
                        group.addTask {
                            guard let value = await SystemTranslationService
                                .translateInstalledLanguage(source)
                            else {
                                return nil
                            }
                            return TranslationInputOutcome(
                                text: value,
                                backend: .system
                            )
                        }
                    }
                    if useRemote {
                        group.addTask { [weak self] in
                            let messages = AIStreamingTranslationGenerator
                                .messages(text: source)
                            do {
                                let configuration = try await Self.remoteTranslationConfigurationWhenReady(
                                    preferences: preferences
                                )
                                let service = OpenAICompatibleClient(configuration: configuration, timeout: 12)
                                let response: String
                                do {
                                    response = try await service.stream(
                                        messages: messages,
                                        purpose: .translation
                                    ) { [weak self] partialResponse in
                                        guard
                                            !Task.isCancelled,
                                            let partial =
                                                AIStreamingTranslationGenerator
                                                .displayText(
                                                    from: partialResponse
                                                )
                                        else {
                                            return
                                        }
                                        await MainActor.run { [weak self] in
                                            self?.applyTranslationInputPartial(
                                                partial,
                                                identifier: identifier,
                                                source: source
                                            )
                                        }
                                    }
                                } catch is CancellationError {
                                    return nil
                                } catch {
                                    guard !Task.isCancelled else { return nil }
                                    Self.logger.debug(
                                        "Streaming translation unavailable; using complete response"
                                    )
                                    response = try await service.complete(
                                        messages: messages,
                                        purpose: .translation
                                    )
                                }
                                let value = try AIStreamingTranslationGenerator
                                    .translation(
                                        from: response,
                                        source: source
                                    )
                                return TranslationInputOutcome(
                                    text: value,
                                    backend: .remote
                                )
                            } catch {
                                return nil
                            }
                        }
                    }

                    while let candidate = await group.next() {
                        guard let candidate else { continue }
                        group.cancelAll()
                        return candidate
                    }
                    return nil
                }
                try Task.checkCancellation()
                guard let outcome else {
                    throw AIClientError.emptyTranslations
                }
                let translated = outcome.text

                if
                    outcome.backend == .system,
                    immediateResult == nil,
                    let self
                {
                    try await self.progressivelyRevealTranslationInput(
                        translated,
                        identifier: identifier,
                        source: source
                    )
                }

                self?.translationCache.store(
                    source: source,
                    translation: translated
                )
                await MainActor.run { [weak self] in
                    self?.finishTranslationInputRequest(
                        identifier,
                        source: source,
                        result: translated
                    )
                }
            } catch is CancellationError {
                return
            } catch {
                await MainActor.run { [weak self] in
                    self?.finishTranslationInputRequest(
                        identifier,
                        source: source,
                        result: immediateResult,
                        replacingCurrentResult: true
                    )
                }
            }
        }
    }

    private func progressivelyRevealTranslationInput(
        _ result: String,
        identifier: UUID,
        source: String
    ) async throws {
        let characters = Array(result)
        guard !characters.isEmpty else { return }
        let chunkSize = max(1, (characters.count + 3) / 4)
        var visibleCount = min(chunkSize, characters.count)
        while true {
            try Task.checkCancellation()
            let partial = String(characters.prefix(visibleCount))
            await MainActor.run { [weak self] in
                self?.applyTranslationInputPartial(
                    partial,
                    identifier: identifier,
                    source: source
                )
            }
            guard visibleCount < characters.count else { break }
            try await Task.sleep(nanoseconds: 12_000_000)
            visibleCount = min(visibleCount + chunkSize, characters.count)
        }
    }

    private func applyTranslationInputPartial(
        _ partial: String,
        identifier: UUID,
        source: String
    ) {
        let value = partial.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !value.isEmpty,
            translationInputMode.isEnabled,
            translationInputRequestIdentifier == identifier,
            translationInputSource.trimmingCharacters(
                in: .whitespacesAndNewlines
            ) == source,
            let client = translationInputClient
        else {
            return
        }
        translationInputResult = value
        guard !hasMarkedText, currentPreedit.isEmpty else { return }
        updateTranslationInputMarkedText(client: client)
    }

    private func finishTranslationInputRequest(
        _ identifier: UUID,
        source: String,
        result: String?,
        replacingCurrentResult: Bool = false
    ) {
        guard
            translationInputMode.isEnabled,
            translationInputRequestIdentifier == identifier,
            translationInputSource.trimmingCharacters(
                in: .whitespacesAndNewlines
            ) == source,
            let client = translationInputClient
        else {
            return
        }
        translationInputTask = nil
        translationInputRequestIdentifier = nil
        translationInputIsLoading = false
        if replacingCurrentResult {
            translationInputResult = result
        } else if let result, !result.isEmpty {
            translationInputResult = result
        }
        guard !hasMarkedText, currentPreedit.isEmpty else { return }
        updateTranslationInputMarkedText(client: client)
        showTranslationInputStatus(client: client)
    }

    private func updateTranslationInputMarkedText(
        client: any IMKTextInput
    ) {
        let source = translationInputSource.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let value = source.isEmpty ? "" : (translationInputResult ?? source)
        guard !value.isEmpty || hasTranslationInputMarkedText else { return }
        client.setMarkedText(
            value,
            selectionRange: NSRange(location: value.utf16.count, length: 0),
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        hasTranslationInputMarkedText = !value.isEmpty
        hasTripleSpaceMarkedText = false
    }

    private func showTranslationInputStatus(client: any IMKTextInput) {
        guard translationInputMode.isEnabled else { return }
        let source = translationInputSource.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        let preedit: String
        let item: CandidateDisplayItem
        if source.isEmpty {
            preedit = "翻译输入 · 自动识别中 / 英"
            item = CandidateDisplayItem(
                text: "输入后 Return 提交译文",
                comment: "⇧ Return 原文 · 空格三击退出"
            )
        } else {
            let direction = TranslationInputDirection.detect(in: source)
            preedit = "\(String(source.prefix(48)))  ·  \(direction.label)"
            item = CandidateDisplayItem(
                text: translationInputResult
                    ?? (translationInputIsLoading ? "正在翻译…" : "暂无可用译文"),
                comment: translationInputResult == nil
                    ? (translationInputIsLoading
                        ? "本地词库 → 系统翻译 → AI 依次补全"
                        : "⇧ Return 提交原文 · 可检查系统语言包或 AI 设置")
                    : "Return 提交译文 · ⇧ Return 提交原文"
            )
        }
        let rect = caretRect(
            client: client,
            preedit: translationInputResult ?? source
        )
        let candidateWindow = candidateWindow
        MainActor.assumeIsolated {
            candidateWindow.show(
                preedit: preedit,
                items: [item],
                highlightedIndex: -1,
                caretRect: rect,
                showNumbersOverride: false
            )
        }
    }

    private func commitTranslationInput(
        useSource: Bool,
        client: any IMKTextInput
    ) {
        let source = translationInputSource.trimmingCharacters(
            in: .whitespacesAndNewlines
        )
        guard !source.isEmpty else { return }
        let value = useSource ? source : (translationInputResult ?? source)
        if !useSource, let translationInputResult {
            translationMemory.record(
                source: source,
                translation: translationInputResult
            )
        }
        client.insertText(
            value,
            replacementRange: NSRange(location: NSNotFound, length: 0)
        )
        hasTranslationInputMarkedText = false
        resetTranslationInputComposition(client: client, hideWindow: true)
        Self.logger.notice("Committed translation input text")
    }

    private func finishTranslationInputMode(
        client: any IMKTextInput,
        commitPending: Bool
    ) {
        cancelPendingSpaceFlush()
        tripleSpaceGesture.reset()
        clearTripleSpaceMarkedText(client: client)
        if commitPending, !translationInputSource.isEmpty {
            commitTranslationInput(useSource: false, client: client)
        } else {
            resetTranslationInputComposition(client: client, hideWindow: true)
        }
    }

    private func resetTranslationInputComposition(
        client: (any IMKTextInput)?,
        hideWindow: Bool
    ) {
        translationInputTask?.cancel()
        translationInputTask = nil
        translationInputRequestIdentifier = nil
        translationInputClient = nil
        translationInputSource = ""
        translationInputResult = nil
        translationInputIsLoading = false
        if hasTranslationInputMarkedText, let client {
            client.setMarkedText(
                "",
                selectionRange: NSRange(location: 0, length: 0),
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
        }
        hasTranslationInputMarkedText = false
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

    /// InputMethodKit can commit a composition when focus changes without
    /// selecting a candidate. Preserve the user's raw keystrokes in that case
    /// instead of silently discarding the marked text.
    private func commitPendingComposition(client: any IMKTextInput) {
        if tripleSpaceGesture.pendingCount > 0 {
            flushPendingSpaces(client: client)
        }
        if
            !multilingualRawComposition.isEmpty,
            let candidate = MultilingualInputComposer.candidates(
                for: multilingualRawComposition,
                language: activeInputLanguage
            ).first?.text
        {
            commitMultilingualCandidate(candidate, client: client)
        }
        if translationInputMode.isEnabled, !translationInputSource.isEmpty {
            commitTranslationInput(useSource: false, client: client)
        }

        let rawInput = englishDirectMode && !englishRawComposition.isEmpty
            ? englishRawComposition
            : rimeSession.rawInput
        if hasMarkedText, !rawInput.isEmpty {
            client.insertText(
                rawInput,
                replacementRange: NSRange(location: NSNotFound, length: 0)
            )
            hasMarkedText = false
            Self.logger.notice(
                "Committed unfinished composition length=\(rawInput.utf16.count)"
            )
        }
        clearComposition(client: client)
    }

    private func clearComposition(client sender: Any?) {
        let client = sender as? IMKTextInput
        dismissSymbolPalette(hideWindow: false)
        if hasInlineTranslationMarkedText || inlineTranslationTask != nil {
            cancelInlineTranslation(
                client: inlineTranslationClient ?? client,
                restoreSource: true,
                hideWindow: false
            )
        }
        if tripleSpaceGesture.pendingCount > 0, let client {
            flushPendingSpaces(client: client)
        } else {
            cancelPendingSpaceFlush()
            tripleSpaceGesture.reset()
            resetPendingInlineTranslationContext()
            if let client {
                clearTripleSpaceMarkedText(client: client)
            }
        }
        cancelAutomaticTranslation()
        cancelAutomaticAICandidate(clearCandidate: true)
        cancelSmartMarketQuote(clearQuote: true)
        resetAIOverlay(hideWindow: false)
        rimeSession.clear()
        currentPreedit = ""
        currentLocalCandidates = []
        currentLocalHighlightedIndex = 0
        currentDisplayCandidates = []
        currentDisplayHighlightedIndex = 0
        multilingualRawComposition = ""
        resetEnglishCompositionState()
        let candidateWindow = candidateWindow
        MainActor.assumeIsolated {
            candidateWindow.hide()
        }
        resetTranslationInputComposition(client: client, hideWindow: false)
        guard hasMarkedText, let client else {
            hasMarkedText = false
            return
        }
        updateMarkedText("", client: client)
    }

    private func caretRect(
        client: IMKTextInput,
        preedit _: String
    ) -> NSRect {
        var lineRect = NSRect.zero
        _ = client.attributes(
            forCharacterIndex: 0,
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
        flags.contains(.command)
    }

    private static func sentenceDuplicateKey(_ value: String) -> String {
        let key = translationKey(value)
        let compact = key.filter { !$0.isWhitespace }
        if compact.unicodeScalars.allSatisfy({ (0x3400...0x9fff).contains($0.value) }) { return compact }
        return key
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
        if hasMarkedText, !englishDirectMode, let characters {
            if isAIOverlayIdle, !symbolPaletteVisible, (characters == "]" || characters == "】") { return Self.expandGridKey }
            let shortcuts = AIIMEPreferences.candidateSnapshot
            if characters == shortcuts.previousPageKey || characters == "[" {
                return 0xff55 // Page Up
            }
            if characters == shortcuts.nextPageKey || characters == "]" {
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
