@preconcurrency import AppKit
import AIIMEAI
import OSLog

enum CandidateDisplayBadge: Equatable {
    case ni
    case smart
}

struct CandidateDisplayItem: Equatable {
    let text: String
    let comment: String?
    let fullTranslation: String?
    let badge: CandidateDisplayBadge?
    let allowsTranslationAction: Bool

    init(
        text: String,
        comment: String? = nil,
        badge: CandidateDisplayBadge? = nil,
        allowsTranslationAction: Bool = true,
        fullTranslation: String? = nil
    ) {
        self.text = text
        self.comment = comment
        self.fullTranslation = fullTranslation ?? comment
        self.badge = badge
        self.allowsTranslationAction = allowsTranslationAction
    }
}

@MainActor
final class CandidateWindowController {
    private static let logger = Logger(
        subsystem: "com.bluuemp.inputmethod.aiime",
        category: "CandidateWindow"
    )

    /// InputMethodKit can keep several input-controller sessions alive, but the
    /// candidate surface belongs to the input-method process. Keep one
    /// process-owned surface, like mature macOS input methods do, while
    /// retaining a lightweight owner proxy per session. The surface is created
    /// non-deferred: a deferred NSPanel can remain at windowNumber == -1 in the
    /// real IMK process even after orderFrontRegardless(), despite working in a
    /// standalone AppKit diagnostic process.
    private struct PanelSurface {
        let panel: NSPanel
        let candidateView: CandidateContentView
        let glassSurfaceView: NSView?
    }

    private static var sharedSurface = makePanelSurface()
    private static var sharedSurfaceGeneration = 1
    private static var activeOwnerIdentifier: UUID?
    private static var lastPresentationWasSuccessful: Bool?
    private static var lastRecoveryUptime = -Double.infinity
    private static let recoveryCooldown: TimeInterval = 2

    private let ownerIdentifier = UUID()

    private var panel: NSPanel { Self.sharedSurface.panel }
    private var candidateView: CandidateContentView {
        Self.sharedSurface.candidateView
    }
    private var glassSurfaceView: NSView? {
        Self.sharedSurface.glassSurfaceView
    }

    init() {}

    /// Called from applicationWillFinishLaunching so the real input-method
    /// process registers its panel while AppKit is establishing window state.
    static func prepareSharedPanel() {
        _ = sharedSurface
        let buildIdentifier = Bundle.main.object(
            forInfoDictionaryKey: "AIIMEBuildIdentifier"
        ) as? String ?? "unknown"
        logger.notice(
            "Candidate surface prepared build=\(buildIdentifier, privacy: .public) mainThread=\(Thread.isMainThread) deferredWindow=\(sharedSurface.panel.windowNumber)"
        )
    }

    private static func makePanelSurface() -> PanelSurface {
        let panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 72),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: false
        )
        let candidateView = CandidateContentView()
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        // popUpMenu is the highest public AppKit level intended for ordinary
        // transient UI. CGShieldingWindowLevel materializes a window number in
        // a real IMK process but WindowServer can still refuse to order it
        // visible because that private shielding tier is reserved for system
        // surfaces.
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.acceptsMouseMovedEvents = false
        panel.becomesKeyOnlyIfNeeded = true
        panel.ignoresMouseEvents = false
        var glassSurfaceView: NSView?
        if #available(macOS 26.0, *) {
            let glassView = NSGlassEffectView(frame: panel.contentView?.bounds ?? .zero)
            glassView.autoresizingMask = [.width, .height]
            glassView.cornerRadius = 12
            glassView.style = .regular
            glassView.contentView = candidateView
            panel.contentView = glassView
            glassSurfaceView = glassView
            candidateView.usesLiquidGlass = true
        } else {
            panel.contentView = candidateView
        }
        return PanelSurface(
            panel: panel,
            candidateView: candidateView,
            glassSurfaceView: glassSurfaceView
        )
    }

    func show(
        preedit: String,
        candidates: [String],
        highlightedIndex: Int,
        caretRect: NSRect,
        showNumbersOverride: Bool? = nil,
        actionHint: String? = nil,
        candidateAction: ((Int) -> Void)? = nil,
        translationAction: ((Int, String) -> Void)? = nil,
        interactionBegan: (() -> Void)? = nil
    ) {
        show(
            preedit: preedit,
            items: candidates.map { CandidateDisplayItem(text: $0) },
            highlightedIndex: highlightedIndex,
            caretRect: caretRect,
            showNumbersOverride: showNumbersOverride,
            actionHint: actionHint,
            candidateAction: candidateAction,
            translationAction: translationAction,
            interactionBegan: interactionBegan
        )
    }

    func show(
        preedit: String,
        items: [CandidateDisplayItem],
        highlightedIndex: Int,
        caretRect: NSRect,
        showNumbersOverride: Bool? = nil,
        actionHint: String? = nil,
        candidateAction: ((Int) -> Void)? = nil,
        translationAction: ((Int, String) -> Void)? = nil,
        interactionBegan: (() -> Void)? = nil
    ) {
        guard !preedit.isEmpty, !items.isEmpty else {
            hide()
            return
        }

        Self.activeOwnerIdentifier = ownerIdentifier
        candidateView.onBeginInteraction = interactionBegan

        let settings = AIIMEPreferences.candidateSnapshot
        let firstPresentation = renderAndPresent(
            preedit: preedit,
            items: items,
            highlightedIndex: highlightedIndex,
            caretRect: caretRect,
            settings: settings,
            showNumbersOverride: showNumbersOverride,
            actionHint: actionHint,
            candidateAction: candidateAction,
            translationAction: translationAction
        )

        var origin = firstPresentation.origin
        var succeeded = firstPresentation.succeeded
        // Application-level hiding is not a damaged panel. If unhide is still
        // pending, keep the existing surface. Also bound retries when the
        // WindowServer is temporarily unavailable instead of rebuilding on
        // every candidate refresh.
        let now = ProcessInfo.processInfo.systemUptime
        if !succeeded, !NSApp.isHidden,
            now - Self.lastRecoveryUptime >= Self.recoveryCooldown
        {
            Self.lastRecoveryUptime = now
            let failedWindowNumber = panel.windowNumber
            let failedVisibleState = panel.isVisible
            Self.logger.notice(
                "Candidate panel did not surface; rebuilding shared surface generation=\(Self.sharedSurfaceGeneration) visible=\(failedVisibleState) window=\(failedWindowNumber)"
            )
            Self.rebuildSharedSurface(reason: "presentation-failed")
            candidateView.onBeginInteraction = interactionBegan
            let retry = renderAndPresent(
                preedit: preedit,
                items: items,
                highlightedIndex: highlightedIndex,
                caretRect: caretRect,
                settings: settings,
                showNumbersOverride: showNumbersOverride,
                actionHint: actionHint,
                candidateAction: candidateAction,
                translationAction: translationAction
            )
            origin = retry.origin
            succeeded = retry.succeeded
        }

        if succeeded {
            inputSourceTrace.recordOnce(.firstCandidateVisible)
            Self.lastRecoveryUptime = -Double.infinity
            if Self.lastPresentationWasSuccessful != true {
                Self.logger.notice(
                    "Candidate panel presentation ready visible=true window=\(self.panel.windowNumber) generation=\(Self.sharedSurfaceGeneration) mainThread=\(Thread.isMainThread)"
                )
            }
        } else if Self.lastPresentationWasSuccessful != false {
            inputSourceTrace.recordOnce(.firstCandidateFailure)
            Self.logger.error(
                "Candidate panel presentation failed after recovery visible=\(self.panel.isVisible) window=\(self.panel.windowNumber) generation=\(Self.sharedSurfaceGeneration) mainThread=\(Thread.isMainThread) appRunning=\(NSApp.isRunning) activationPolicy=\(NSApp.activationPolicy().rawValue) hidden=\(NSApp.isHidden)"
            )
        }
        Self.lastPresentationWasSuccessful = succeeded

        let visible = panel.isVisible
        let windowNumber = panel.windowNumber
        let alpha = panel.alphaValue
        Self.logger.debug(
            "Showing candidates preeditLength=\(preedit.utf16.count) count=\(items.count) x=\(origin.x) y=\(origin.y) visible=\(visible) window=\(windowNumber) alpha=\(alpha)"
        )
    }

    /// Prefer the same nonactivating order-front path used by mature macOS
    /// input methods. Some host processes leave AppKit reporting isVisible even
    /// though WindowServer dropped the transient surface, so always reassert
    /// the nonactivating panel with orderFrontRegardless as well.
    private func orderFrontWithCompatibilityFallback() -> Bool {
        // An older installer or LaunchServices can launch the entire IME
        // hidden. Ordering a panel alone cannot override that state. Unhide
        // only when real candidate content needs presenting; never activate
        // the IME or steal the host editor's key window to recover it.
        if NSApp.isHidden {
            NSApp.unhideWithoutActivation()
            Self.logger.notice(
                "Candidate presentation requested application unhide hidden=\(NSApp.isHidden) active=\(NSApp.isActive)"
            )
        }
        panel.orderFront(nil)
        panel.orderFrontRegardless()
        return panel.isVisible && panel.windowNumber > 0
    }

    private func renderAndPresent(
        preedit: String,
        items: [CandidateDisplayItem],
        highlightedIndex: Int,
        caretRect: NSRect,
        settings: CandidatePreferencesSnapshot,
        showNumbersOverride: Bool?,
        actionHint: String?,
        candidateAction: ((Int) -> Void)?,
        translationAction: ((Int, String) -> Void)?
    ) -> (origin: NSPoint, succeeded: Bool) {
        switch settings.appearance {
        case .system:
            panel.appearance = nil
        case .light:
            panel.appearance = NSAppearance(named: .aqua)
        case .dark:
            panel.appearance = NSAppearance(named: .darkAqua)
        }
        configureSurface(settings)
        candidateView.onCommitCandidate = candidateAction
        candidateView.onCommitTranslation = translationAction
        let contentSize = candidateView.update(
            preedit: preedit,
            items: items,
            highlightedIndex: highlightedIndex,
            settings: settings,
            showNumbersOverride: showNumbersOverride,
            actionHint: actionHint
        )
        let origin = windowOrigin(
            contentSize: contentSize,
            caretRect: caretRect
        )
        panel.setFrame(
            NSRect(origin: origin, size: contentSize),
            display: true
        )
        return (origin, orderFrontWithCompatibilityFallback())
    }

    private static func rebuildSharedSurface(reason: String) {
        let staleSurface = sharedSurface
        staleSurface.candidateView.onCommitCandidate = nil
        staleSurface.candidateView.onCommitTranslation = nil
        staleSurface.candidateView.onBeginInteraction = nil
        staleSurface.candidateView.clearHover()
        staleSurface.panel.orderOut(nil)
        sharedSurface = makePanelSurface()
        sharedSurfaceGeneration += 1
        lastPresentationWasSuccessful = nil
        logger.notice(
            "Candidate shared surface rebuilt reason=\(reason, privacy: .public) generation=\(sharedSurfaceGeneration) window=\(sharedSurface.panel.windowNumber)"
        )
    }

    func hide() {
        // A stale IMK session can be deactivated after a newer editor already
        // owns the shared panel. It must not hide the active editor's window.
        guard Self.activeOwnerIdentifier == ownerIdentifier else { return }
        let wasVisible = panel.isVisible
        let windowNumber = panel.windowNumber
        candidateView.onCommitCandidate = nil
        candidateView.onCommitTranslation = nil
        candidateView.onBeginInteraction = nil
        candidateView.clearHover()
        panel.orderOut(nil)
        Self.activeOwnerIdentifier = nil
        Self.logger.debug(
            "Hid candidates wasVisible=\(wasVisible) window=\(windowNumber)"
        )
    }

    static var layoutsPassDiagnostics: Bool {
        let view = CandidateContentView()
        let candidates = ["你好", "你号", "拟好", "泥号", "妳好"]
        let horizontal = view.update(
            preedit: "nihao",
            candidates: candidates,
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 5,
                fontSize: 16,
                layout: .horizontal,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        let vertical = view.update(
            preedit: "nihao",
            candidates: candidates,
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 5,
                fontSize: 16,
                layout: .vertical,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        let compactFont = view.update(
            preedit: "nihao",
            candidates: candidates,
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 5,
                fontSize: 13,
                layout: .horizontal,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        let largeFont = view.update(
            preedit: "nihao",
            candidates: candidates,
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 5,
                fontSize: 24,
                layout: .horizontal,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        let annotatedEnglish = view.update(
            preedit: "ni'ce",
            items: [
                CandidateDisplayItem(text: "拟测"),
                CandidateDisplayItem(
                    text: "nice",
                    comment: "美好的；友善的",
                    badge: .ni
                ),
            ],
            highlightedIndex: 1,
            settings: CandidatePreferencesSnapshot(
                count: 5,
                fontSize: 16,
                layout: .horizontal,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        let translatedPage = view.update(
            preedit: "fan yi",
            items: [
                CandidateDisplayItem(text: "翻译", comment: "translate"),
                CandidateDisplayItem(text: "饭", comment: "cooked rice · meal"),
                CandidateDisplayItem(text: "反", comment: "contrary · in reverse"),
                CandidateDisplayItem(text: "烦", comment: "to feel vexed · to bother"),
                CandidateDisplayItem(text: "翻", comment: "to turn over · to flip over"),
                CandidateDisplayItem(text: "凡", comment: "ordinary · commonplace"),
                CandidateDisplayItem(text: "范", comment: "pattern · model"),
                CandidateDisplayItem(text: "返", comment: "to return (to)"),
                CandidateDisplayItem(text: "犯", comment: "to violate · to offend"),
            ],
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 9,
                fontSize: 16,
                layout: .vertical,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        let longVerticalWithoutTranslation = view.update(
            preedit: "kao lv yong shang wo de shu ru fa ma",
            items: [
                CandidateDisplayItem(text: "考虑用上我的输入法吗"),
                CandidateDisplayItem(text: "考虑用上我的输入法吗", badge: .ni),
            ],
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 9,
                fontSize: 16,
                layout: .vertical,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        let longVerticalWithTranslation = view.update(
            preedit: "kao lv yong shang wo de shu ru fa ma",
            items: [
                CandidateDisplayItem(
                    text: "考虑用上我的输入法吗",
                    comment: "Would you consider using my input method?"
                ),
                CandidateDisplayItem(
                    text: "考虑使用我的输入法吗",
                    comment: "Would you consider using my input method?",
                    badge: .ni
                ),
            ],
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 9,
                fontSize: 16,
                layout: .vertical,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        return horizontal.width > vertical.width
            && vertical.height > horizontal.height
            && horizontal.width >= 220
            && vertical.width >= 220
            && largeFont.width > compactFont.width
            && largeFont.height > compactFont.height
            && annotatedEnglish.width >= 220
            && annotatedEnglish.height > horizontal.height
            && translatedPage.width >= 220
            && translatedPage.width <= 960
            && translatedPage.height > vertical.height
            && longVerticalWithTranslation.height
                > longVerticalWithoutTranslation.height
            && longVerticalWithTranslation.width <= 520
    }

    static var surfacePassesDiagnostics: Bool {
        guard CandidateColorCodec.diagnosticsPass else { return false }
        let controller = CandidateWindowController()
        if #available(macOS 26.0, *) {
            guard let glassView = controller.glassSurfaceView as? NSGlassEffectView else {
                return false
            }
            return glassView.contentView === controller.candidateView
                && glassView.cornerRadius == 12
        }
        return controller.glassSurfaceView == nil
            && controller.panel.contentView === controller.candidateView
    }

    static var borderTogglePassesDiagnostics: Bool {
        guard
            let bordered = renderedBorderDiagnosticData(enabled: true),
            let borderless = renderedBorderDiagnosticData(enabled: false)
        else {
            return false
        }
        return bordered != borderless
    }

    static var hoverTranslationPassesDiagnostics: Bool {
        let controller = CandidateWindowController()
        var selectedIndex: Int?
        var committed: (Int, String)?
        controller.candidateView.onCommitCandidate = { index in
            selectedIndex = index
        }
        controller.candidateView.onCommitTranslation = { index, value in
            committed = (index, value)
        }
        _ = controller.candidateView.update(
            preedit: "jia ge",
            items: [
                CandidateDisplayItem(text: "价格", comment: "price"),
                CandidateDisplayItem(text: "加个"),
            ],
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 5,
                fontSize: 16,
                layout: .vertical,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        let actionable = controller.candidateView
            .diagnosticCommitTranslation(at: 0)
        let selectable = controller.candidateView
            .diagnosticCommitCandidate(at: 1)
        let loadingIgnored = controller.candidateView
            .diagnosticCanCommitTranslation("  翻译中… ") == false
        return actionable
            && selectable
            && loadingIgnored
            && selectedIndex == 1
            && committed?.0 == 0
            && committed?.1 == "price"
    }

    static var nativeInteractivePanelPassesDiagnostics: Bool {
        let controller = CandidateWindowController()
        return !controller.panel.ignoresMouseEvents
            && type(of: controller.panel) == NSPanel.self
            && controller.panel.styleMask.contains(.nonactivatingPanel)
            && controller.panel.level == .popUpMenu
            && controller.panel.hidesOnDeactivate == false
            && controller.panel.becomesKeyOnlyIfNeeded
    }

    static var materializedPanelPassesDiagnostics: Bool {
        let controller = CandidateWindowController()
        return controller.panel.windowNumber > 0
    }

    static var sharedSurfaceLifecyclePassesDiagnostics: Bool {
        let first = CandidateWindowController()
        let second = CandidateWindowController()
        return first.panel === second.panel
            && first.candidateView === second.candidateView
            && first.ownerIdentifier != second.ownerIdentifier
    }

    static var contextMenuPassesDiagnostics: Bool {
        let controller = CandidateWindowController()
        var committed: (Int, String)?
        controller.candidateView.onCommitTranslation = { index, value in
            committed = (index, value)
        }
        _ = controller.candidateView.update(
            preedit: "huan xin",
            items: [
                CandidateDisplayItem(
                    text: "换新",
                    comment: "replace with a new one"
                ),
            ],
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 5,
                fontSize: 16,
                layout: .vertical,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.92,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        let titles = controller.candidateView
            .diagnosticContextMenuTitles(at: 0)
        let inserted = controller.candidateView
            .diagnosticInsertTranslationFromContextMenu(at: 0)
        let basic = titles == ["插入译文", "播放译文发音"]
            && inserted
            && committed?.0 == 0
            && committed?.1 == "replace with a new one"
        let full = "Please send the revised document to my colleague tomorrow morning, and include all the attachments we discussed yesterday."
        for layout in [CandidateLayout.horizontal, .vertical] {
            _ = controller.candidateView.update(preedit: "ce shi", items: [
                CandidateDisplayItem(text: "测试整句", comment: full, badge: .ni),
                CandidateDisplayItem(text: "BTC", comment: "$100,000", badge: .smart, allowsTranslationAction: false)
            ], highlightedIndex: 0, settings: CandidatePreferencesSnapshot(
                count: 5, fontSize: 16, layout: layout, appearance: .system,
                showPreedit: true, showNumbers: true, panelOpacity: 0.92,
                previousPageKey: "-", nextPageKey: "="))
            guard controller.candidateView.diagnosticCommitTranslation(at: 0), committed?.1 == full,
                  controller.candidateView.diagnosticInsertTranslationFromContextMenu(at: 0), committed?.1 == full,
                  !controller.candidateView.diagnosticCanCommitTranslation(at: 1) else { return false }
        }
        return basic
    }

    static var visibilityFallbackPassesDiagnostics: Bool {
        let controller = CandidateWindowController()
        return controller.panel.isReleasedWhenClosed == false
            && !controller.panel.ignoresMouseEvents
            && controller.panel.becomesKeyOnlyIfNeeded
            && controller.panel.styleMask.contains(.nonactivatingPanel)
    }

    static var sharedSurfaceRecoveryPassesDiagnostics: Bool {
        let oldPanel = sharedSurface.panel
        let oldGeneration = sharedSurfaceGeneration
        rebuildSharedSurface(reason: "diagnostic")
        return sharedSurface.panel !== oldPanel
            && sharedSurfaceGeneration == oldGeneration + 1
            && sharedSurface.panel.windowNumber > 0
            && sharedSurface.panel.isReleasedWhenClosed == false
            && sharedSurface.panel.styleMask.contains(.nonactivatingPanel)
    }

    /// For the opt-in LaunchServices cold-start regression only. This reads
    /// the same process-owned surface used by real input sessions.
    static var startupDiagnosticState: (visible: Bool, window: Int, generation: Int, key: Bool) {
        (sharedSurface.panel.isVisible, sharedSurface.panel.windowNumber,
         sharedSurfaceGeneration, sharedSurface.panel.isKeyWindow)
    }

    private static func renderedBorderDiagnosticData(
        enabled: Bool
    ) -> Data? {
        let view = CandidateContentView()
        let size = view.update(
            preedit: "ce shi",
            candidates: ["测试", "测"],
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 5,
                fontSize: 16,
                layout: .horizontal,
                appearance: .light,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 1,
                fillUsesSystem: false,
                fillColorHex: "#FFFFFF",
                borderEnabled: enabled,
                borderUsesSystem: false,
                borderColorHex: "#FF0000",
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        view.frame = NSRect(origin: .zero, size: size)
        view.displayIfNeeded()
        guard let representation = view.bitmapImageRepForCachingDisplay(
            in: view.bounds
        ) else {
            return nil
        }
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let bitmapData = representation.bitmapData else { return nil }
        return Data(
            bytes: bitmapData,
            count: representation.bytesPerRow * representation.pixelsHigh
        )
    }

    static func renderDiagnosticPreview(to url: URL, longTranslation: Bool = false) throws {
        let view = CandidateContentView()
        let size = view.update(
            preedit: "ce shi",
            items: [
                CandidateDisplayItem(
                    text: "测试",
                    comment: "test · examination · trial"
                ),
                CandidateDisplayItem(
                    text: longTranslation ? "明天请把文件发给同事" : "测试一下",
                    comment: longTranslation ? "Please send the document to my colleague tomorrow morning, and include all the revised attachments." : "give it a try",
                    badge: .ni
                ),
                CandidateDisplayItem(
                    text: "车",
                    comment: "surname Che · car"
                ),
                CandidateDisplayItem(
                    text: "测",
                    comment: "to survey · to measure"
                ),
                CandidateDisplayItem(
                    text: "拟测",
                    comment: "simulated measurement"
                ),
            ],
            highlightedIndex: 0,
            settings: CandidatePreferencesSnapshot(
                count: 5,
                fontSize: 24,
                layout: longTranslation ? .vertical : .horizontal,
                appearance: .system,
                showPreedit: true,
                showNumbers: true,
                panelOpacity: 0.94,
                previousPageKey: "-",
                nextPageKey: "="
            )
        )
        view.frame = NSRect(origin: .zero, size: size)
        view.displayIfNeeded()
        guard
            let representation = view.bitmapImageRepForCachingDisplay(
                in: view.bounds
            )
        else {
            throw CocoaError(.fileWriteUnknown)
        }
        view.cacheDisplay(in: view.bounds, to: representation)
        guard let data = representation.representation(
            using: .png,
            properties: [:]
        ) else {
            throw CocoaError(.fileWriteUnknown)
        }
        try data.write(to: url, options: .atomic)
    }

    private func configureSurface(_ settings: CandidatePreferencesSnapshot) {
        guard #available(macOS 26.0, *),
            let glassView = glassSurfaceView as? NSGlassEffectView
        else {
            return
        }
        let fillColor = settings.fillUsesSystem
            ? NSColor.windowBackgroundColor
            : CandidateColorCodec.nsColor(
                hex: settings.fillColorHex,
                fallback: .windowBackgroundColor
            )
        glassView.tintColor = fillColor.withAlphaComponent(
            CandidateColorCodec.glassTintAlpha(for: settings.panelOpacity)
        )
    }

    private func windowOrigin(contentSize: NSSize, caretRect: NSRect) -> NSPoint {
        let anchorRect: NSRect
        if caretRect.isEmpty || caretRect.origin.x.isNaN || caretRect.origin.y.isNaN {
            anchorRect = NSRect(origin: NSEvent.mouseLocation, size: .zero)
        } else {
            anchorRect = caretRect
        }

        let screen = NSScreen.screens.first { $0.frame.intersects(anchorRect) }
            ?? NSScreen.main
        let visibleFrame = screen?.visibleFrame
            ?? NSRect(x: 0, y: 0, width: 1440, height: 900)

        var x = anchorRect.minX
        var y = anchorRect.minY - contentSize.height - 7
        if y < visibleFrame.minY {
            y = anchorRect.maxY + 7
        }
        x = min(max(x, visibleFrame.minX + 6), visibleFrame.maxX - contentSize.width - 6)
        y = min(max(y, visibleFrame.minY + 6), visibleFrame.maxY - contentSize.height - 6)
        return NSPoint(x: x, y: y)
    }
}

private enum CandidateCommentPlacement: Equatable {
    case none
    case inline
    case below
}

private final class CandidateContentView: NSView {
    private var preedit = ""
    private var items: [CandidateDisplayItem] = []
    private var actionHint: String?
    private var highlightedIndex = 0
    private var hoveredCandidateIndex: Int?
    private var candidateFrames: [NSRect] = []
    private var commentPlacements: [CandidateCommentPlacement] = []
    private var candidateTrackingArea: NSTrackingArea?
    private var contextMenuCandidateIndex: Int?
    private var contextMenuTranslation: String?
    private var showNumbers = true
    var onCommitCandidate: ((Int) -> Void)?
    var onCommitTranslation: ((Int, String) -> Void)?
    var onBeginInteraction: (() -> Void)?
    var usesLiquidGlass = false
    private var settings = CandidatePreferencesSnapshot(
        count: 5,
        fontSize: 16,
        layout: .vertical,
        appearance: .system,
        showPreedit: true,
        showNumbers: true,
        panelOpacity: 0.92,
        previousPageKey: "-",
        nextPageKey: "="
    )

    private let horizontalPadding: CGFloat = 12
    private let verticalPadding: CGFloat = 9
    private let candidateGap: CGFloat = 5
    private lazy var niBadgeImage: NSImage? = {
        guard let url = Bundle.main.url(
            forResource: "AIIMEInputLogo",
            withExtension: "pdf"
        ) else {
            return nil
        }
        return NSImage(contentsOf: url)
    }()

    override var isFlipped: Bool { true }

    override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
        true
    }

    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let candidateTrackingArea {
            removeTrackingArea(candidateTrackingArea)
        }
        let trackingArea = NSTrackingArea(
            rect: .zero,
            options: [
                .mouseMoved,
                .mouseEnteredAndExited,
                .activeAlways,
                .inVisibleRect,
            ],
            owner: self,
            userInfo: nil
        )
        addTrackingArea(trackingArea)
        candidateTrackingArea = trackingArea
    }

    override func resetCursorRects() {
        super.resetCursorRects()
        for index in candidateFrames.indices {
            addCursorRect(candidateFrames[index], cursor: .arrow)
            if actionableTranslation(for: items[index]) != nil {
                addCursorRect(
                    translationButtonFrame(for: index),
                    cursor: .pointingHand
                )
            }
        }
    }

    override func mouseMoved(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        let candidateIndex = candidateFrames.indices.first { index in
            candidateFrames[index].contains(point)
                && (onCommitCandidate != nil
                    || actionableTranslation(for: items[index]) != nil)
        }
        guard candidateIndex != hoveredCandidateIndex else { return }
        hoveredCandidateIndex = candidateIndex
        if candidateIndex != nil { onBeginInteraction?() }
        needsDisplay = true
    }

    override func mouseEntered(with event: NSEvent) {
        window?.acceptsMouseMovedEvents = true
        mouseMoved(with: event)
    }

    override func mouseExited(with event: NSEvent) {
        window?.acceptsMouseMovedEvents = false
        clearHover()
    }

    override func mouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        _ = handleClick(at: point)
    }

    override func rightMouseDown(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        guard
            let index = candidateFrames.indices.first(where: {
                candidateFrames[$0].contains(point)
            })
        else {
            super.rightMouseDown(with: event)
            return
        }
        hoveredCandidateIndex = index
        onBeginInteraction?()
        needsDisplay = true
        let menu = contextMenu(for: index)
        NSMenu.popUpContextMenu(menu, with: event, for: self)
    }

    @discardableResult
    private func handleClick(at point: NSPoint) -> Bool {
        guard
            let index = candidateFrames.indices.first(where: {
                candidateFrames[$0].contains(point)
            })
        else {
            return false
        }
        if
            translationButtonFrame(for: index).contains(point),
            let translation = actionableTranslation(for: items[index])
        {
            onCommitTranslation?(index, translation)
            return true
        }
        guard onCommitCandidate != nil else { return false }
        onCommitCandidate?(index)
        return true
    }

    func clearHover() {
        guard hoveredCandidateIndex != nil else { return }
        hoveredCandidateIndex = nil
        needsDisplay = true
    }

    func diagnosticCanCommitTranslation(_ value: String?) -> Bool {
        actionableTranslation(
            for: CandidateDisplayItem(text: "diagnostic", comment: value)
        ) != nil
    }

    func diagnosticCanCommitTranslation(at index: Int) -> Bool {
        items.indices.contains(index) && actionableTranslation(for: items[index]) != nil
    }

    func diagnosticContextMenuTitles(at index: Int) -> [String] {
        guard candidateFrames.indices.contains(index) else { return [] }
        return contextMenu(for: index).items.map(\.title)
    }

    @discardableResult
    func diagnosticInsertTranslationFromContextMenu(at index: Int) -> Bool {
        guard candidateFrames.indices.contains(index) else { return false }
        let menu = contextMenu(for: index)
        guard let item = menu.items.first(where: {
            $0.action == #selector(insertContextMenuTranslation(_:))
        }) else {
            return false
        }
        insertContextMenuTranslation(item)
        return true
    }

    @discardableResult
    func diagnosticCommitCandidate(at index: Int) -> Bool {
        guard candidateFrames.indices.contains(index) else {
            return false
        }
        return handleClick(at: NSPoint(
            x: candidateFrames[index].midX,
            y: candidateFrames[index].midY
        ))
    }

    @discardableResult
    func diagnosticCommitTranslation(at index: Int) -> Bool {
        guard candidateFrames.indices.contains(index) else {
            return false
        }
        let buttonFrame = translationButtonFrame(for: index)
        return handleClick(at: NSPoint(
            x: buttonFrame.midX,
            y: buttonFrame.midY
        ))
    }

    func update(
        preedit: String,
        candidates: [String],
        highlightedIndex: Int,
        settings: CandidatePreferencesSnapshot,
        showNumbersOverride: Bool? = nil,
        actionHint: String? = nil
    ) -> NSSize {
        update(
            preedit: preedit,
            items: candidates.map { CandidateDisplayItem(text: $0) },
            highlightedIndex: highlightedIndex,
            settings: settings,
            showNumbersOverride: showNumbersOverride,
            actionHint: actionHint
        )
    }

    func update(
        preedit: String,
        items: [CandidateDisplayItem],
        highlightedIndex: Int,
        settings: CandidatePreferencesSnapshot,
        showNumbersOverride: Bool? = nil,
        actionHint: String? = nil
    ) -> NSSize {
        if self.preedit != preedit {
            hoveredCandidateIndex = nil
            contextMenuCandidateIndex = nil
            contextMenuTranslation = nil
        }
        self.preedit = preedit
        self.settings = settings
        if let index = contextMenuCandidateIndex,
           !items.indices.contains(index) || !self.items.indices.contains(index)
                || items[index].text != self.items[index].text {
            contextMenuCandidateIndex = nil
            contextMenuTranslation = nil
        }
        let translationCharacterLimit: Int
        if settings.layout == .horizontal {
            switch items.count {
            case 0...5:
                translationCharacterLimit = 24
            case 6...7:
                translationCharacterLimit = 18
            default:
                translationCharacterLimit = 14
            }
        } else {
            translationCharacterLimit = 40
        }
        self.items = items.map { item in
            let compactComment = TranslationDisplayFormatter.summary(
                item.comment,
                maximumMeanings: settings.translationMeaningCount,
                maximumCharacters: translationCharacterLimit
            )
            return CandidateDisplayItem(
                text: item.text,
                comment: settings.layout == .horizontal
                    ? compactComment?.replacingOccurrences(
                        of: " · ",
                        with: "\n"
                    )
                    : compactComment,
                badge: item.badge,
                allowsTranslationAction: item.allowsTranslationAction,
                fullTranslation: item.fullTranslation
            )
        }
        if let hoveredCandidateIndex,
            (!self.items.indices.contains(hoveredCandidateIndex)
                || actionableTranslation(
                    for: self.items[hoveredCandidateIndex]
                ) == nil)
        {
            self.hoveredCandidateIndex = nil
        }
        self.actionHint = actionHint
        self.highlightedIndex = self.items.indices.contains(highlightedIndex)
            ? highlightedIndex
            : -1
        showNumbers = showNumbersOverride ?? settings.showNumbers

        let attributes = candidateAttributes(highlighted: false)
        let preeditHeight = settings.showPreedit
            ? max(20, settings.fontSize)
            : 0
        let candidateTop = verticalPadding
            + preeditHeight
            + (settings.showPreedit ? 5 : 0)
        let primaryLineHeight = max(
            ("Ag" as NSString).size(withAttributes: attributes).height,
            badgeSide
        )
        let baseCandidateHeight = max(30, settings.fontSize + 14)
        let primaryWidths = self.items.enumerated().map { index, item in
            let numberWidth = candidateNumber(index: index).map {
                ($0 as NSString).size(withAttributes: attributes).width + 8
            } ?? 0
            let badgeWidth = item.badge == nil ? 0 : badgeSide + 6
            let titleWidth = (item.text as NSString)
                .size(withAttributes: attributes).width
            return numberWidth + badgeWidth + titleWidth
        }
        let inlineCommentSizes = self.items.map { item in
            measuredInlineCommentSize(item.comment)
        }
        commentPlacements = self.items.enumerated().map { index, item in
            guard inlineCommentSizes[index].height > 0 else { return .none }
            if settings.layout == .horizontal {
                return .below
            }
            let projectedInlineWidth = primaryWidths[index]
                + inlineCommentSizes[index].width
                + 28
            return item.text.count >= 7
                || projectedInlineWidth > verticalInlineCommentThreshold
                ? .below
                : .inline
        }
        let commentSizes = self.items.enumerated().map { index, item in
            measuredCommentSize(
                item.comment,
                placement: commentPlacements[index]
            )
        }
        let candidateHeights = commentPlacements.enumerated().map {
            index, placement in
            placement == .below
                ? max(
                    44,
                    ceil(primaryLineHeight + commentSizes[index].height + 10)
                )
                : baseCandidateHeight
        }
        let measuredWidths = self.items.enumerated().map { index, item in
            let commentWidth = commentSizes[index].width
            let contentWidth: CGFloat
            switch commentPlacements[index] {
            case .none:
                contentWidth = primaryWidths[index]
            case .below:
                contentWidth = max(primaryWidths[index], commentWidth)
            case .inline:
                contentWidth = primaryWidths[index] + commentWidth + 10
            }
            return max(
                58,
                ceil(contentWidth) + 18 + translationActionReserve(for: item)
            )
        }

        let candidateWidth: CGFloat
        let candidateBottom: CGFloat
        switch settings.layout {
        case .horizontal:
            var x = horizontalPadding
            candidateFrames = measuredWidths.enumerated().map { index, width in
                defer { x += width + candidateGap }
                return NSRect(
                    x: x,
                    y: candidateTop,
                    width: width,
                    height: candidateHeights[index]
                )
            }
            candidateWidth = max(220, x - candidateGap + horizontalPadding)
            candidateBottom = candidateTop
                + (candidateHeights.max() ?? baseCandidateHeight)
        case .vertical:
            let width = max(196, measuredWidths.max() ?? 196)
            var y = candidateTop
            candidateFrames = self.items.indices.map { index in
                let height = candidateHeights[index]
                defer { y += height + candidateGap }
                return NSRect(
                    x: horizontalPadding,
                    y: y,
                    width: width,
                    height: height
                )
            }
            candidateWidth = width + horizontalPadding * 2
            candidateBottom = y - candidateGap
        }

        let headerTextWidth = (preedit as NSString).size(
            withAttributes: preeditAttributes()
        ).width
        let hintWidth = settings.showPreedit ? actionHint.map {
            ($0 as NSString).size(withAttributes: hintAttributes()).width + 14
        } ?? 0 : 0
        let preeditWidth = ceil(headerTextWidth + hintWidth)
            + horizontalPadding * 2
        let size = NSSize(
            width: min(max(candidateWidth, preeditWidth), 960),
            height: candidateBottom + verticalPadding
        )
        frame = NSRect(origin: .zero, size: size)
        removeAllToolTips()
        for index in candidateFrames.indices {
            if let translation = actionableTranslation(for: self.items[index]) {
                addToolTip(candidateFrames[index], owner: translation as NSString, userData: nil)
            }
        }
        window?.invalidateCursorRects(for: self)
        needsDisplay = true
        return size
    }

    override func draw(_ dirtyRect: NSRect) {
        super.draw(dirtyRect)

        if !usesLiquidGlass {
            resolvedFillColor
                .withAlphaComponent(settings.panelOpacity)
                .setFill()
            NSBezierPath(roundedRect: bounds, xRadius: 12, yRadius: 12).fill()
        }
        if settings.borderEnabled {
            resolvedBorderColor.withAlphaComponent(0.78).setStroke()
            let border = NSBezierPath(
                roundedRect: bounds.insetBy(dx: 0.5, dy: 0.5),
                xRadius: 11.5,
                yRadius: 11.5
            )
            border.lineWidth = 1
            border.stroke()
        }

        if settings.showPreedit {
            (preedit as NSString).draw(
                at: NSPoint(x: horizontalPadding + 2, y: verticalPadding),
                withAttributes: preeditAttributes()
            )
            if let actionHint {
                let hint = actionHint as NSString
                let attributes = hintAttributes()
                let size = hint.size(withAttributes: attributes)
                hint.draw(
                    at: NSPoint(
                        x: bounds.maxX - horizontalPadding - size.width,
                        y: verticalPadding
                    ),
                    withAttributes: attributes
                )
            }
        }

        for (index, item) in items.enumerated() where index < candidateFrames.count {
            let candidateFrame = candidateFrames[index]
            let highlighted = index == highlightedIndex
            let hovered = index == hoveredCandidateIndex
            let textFrame = candidateTextFrame(
                candidateFrame,
                item: item
            )
            if highlighted {
                resolvedAccentColor.setFill()
                NSBezierPath(roundedRect: candidateFrame, xRadius: 7, yRadius: 7).fill()
            } else if hovered {
                resolvedAccentColor.withAlphaComponent(0.10).setFill()
                NSBezierPath(roundedRect: candidateFrame, xRadius: 7, yRadius: 7).fill()
            }
            let attributes = candidateAttributes(highlighted: highlighted)
            let primaryLineHeight = max(
                ("Ag" as NSString).size(withAttributes: attributes).height,
                badgeSide
            )
            let commentPlacement = commentPlacements.indices.contains(index)
                ? commentPlacements[index]
                : .none
            let hasHorizontalCommentRow = settings.layout == .horizontal
                && items.contains { !($0.comment?.isEmpty ?? true) }
            let primaryCenterY = hasHorizontalCommentRow
                || commentPlacement == .below
                ? textFrame.minY + 5 + primaryLineHeight / 2
                : textFrame.midY
            let number = candidateNumber(index: index)
            let numberSize = number.map {
                ($0 as NSString).size(withAttributes: attributes)
            } ?? .zero
            let title = item.text as NSString
            let titleSize = title.size(withAttributes: attributes)
            let primaryWidth = numberSize.width
                + (number == nil ? 0 : 8)
                + (item.badge == nil ? 0 : badgeSide + 6)
                + titleSize.width
            var cursorX = settings.layout == .horizontal
                ? textFrame.midX - primaryWidth / 2
                : textFrame.minX + 9
            if let number {
                let value = number as NSString
                value.draw(
                    at: NSPoint(
                        x: cursorX,
                        y: primaryCenterY - numberSize.height / 2
                    ),
                    withAttributes: attributes
                )
                cursorX += numberSize.width + 8
            }
            if let badge = item.badge {
                let badgeRect = NSRect(
                    x: cursorX,
                    y: primaryCenterY - badgeSide / 2,
                    width: badgeSide,
                    height: badgeSide
                )
                switch badge {
                case .ni:
                    drawNiBadge(
                        in: badgeRect,
                        highlighted: highlighted
                    )
                case .smart:
                    drawSmartBadge(
                        in: badgeRect,
                        highlighted: highlighted
                    )
                }
                cursorX += badgeSide + 6
            }
            let titleOrigin = NSPoint(
                x: cursorX,
                y: primaryCenterY - titleSize.height / 2
            )
            title.draw(at: titleOrigin, withAttributes: attributes)
            if let comment = item.comment, !comment.isEmpty {
                let commentString = comment as NSString
                let commentAttributes = commentAttributes(
                    highlighted: highlighted
                )
                if commentPlacement == .below {
                    let commentY = candidateFrame.minY
                        + 5
                        + primaryLineHeight
                    let maximumWidth = settings.layout == .horizontal
                        ? horizontalCommentMaximumWidth
                        : verticalStackedCommentMaximumWidth
                    let commentWidth = min(
                        maximumWidth,
                        settings.layout == .horizontal
                            ? textFrame.width - 10
                            : textFrame.maxX - titleOrigin.x - 9
                    )
                    let commentX = settings.layout == .horizontal
                        ? textFrame.midX - commentWidth / 2
                        : titleOrigin.x
                    commentString.draw(
                        with: NSRect(
                            x: commentX,
                            y: commentY,
                            width: commentWidth,
                            height: candidateFrame.maxY - commentY - 5
                        ),
                        options: [
                            .usesLineFragmentOrigin,
                            .usesFontLeading,
                            .truncatesLastVisibleLine,
                        ],
                        attributes: commentAttributes
                    )
                } else if commentPlacement == .inline {
                    let commentSize = commentString.size(
                        withAttributes: commentAttributes
                    )
                    commentString.draw(
                        at: NSPoint(
                            x: titleOrigin.x + titleSize.width + 10,
                            y: candidateFrame.midY - commentSize.height / 2
                        ),
                        withAttributes: commentAttributes
                    )
                }
            }
            if hovered, actionableTranslation(for: item) != nil {
                drawTranslationButton(
                    in: translationButtonFrame(for: index),
                    highlighted: highlighted
                )
            }
        }
    }

    private func actionableTranslation(
        for item: CandidateDisplayItem
    ) -> String? {
        guard
            item.allowsTranslationAction,
            onCommitTranslation != nil,
            let comment = CandidateTranslationContent.complete(item.fullTranslation, source: item.text)
        else {
            return nil
        }
        let value = comment.trimmingCharacters(in: .whitespacesAndNewlines)
        guard
            !value.isEmpty,
            value != "翻译中…",
            value != "翻译中..."
        else {
            return nil
        }
        return value.replacingOccurrences(of: "\n", with: " ")
    }

    private func contextMenu(for index: Int) -> NSMenu {
        let menu = NSMenu(title: "候选词操作")
        menu.autoenablesItems = false
        contextMenuCandidateIndex = index
        contextMenuTranslation = items.indices.contains(index)
            ? actionableTranslation(for: items[index])
            : nil

        guard let translation = contextMenuTranslation else {
            let pending = items.indices.contains(index)
                && items[index].comment?.contains("翻译中") == true
            let unavailableItem = NSMenuItem(
                title: pending ? "译文加载中…" : "暂无可用译文",
                action: nil,
                keyEquivalent: ""
            )
            unavailableItem.isEnabled = false
            menu.addItem(unavailableItem)
            return menu
        }

        let insertItem = NSMenuItem(
            title: "插入译文",
            action: #selector(insertContextMenuTranslation(_:)),
            keyEquivalent: ""
        )
        insertItem.target = self
        insertItem.isEnabled = onCommitTranslation != nil
        menu.addItem(insertItem)

        let speakItem = NSMenuItem(
            title: "播放译文发音",
            action: #selector(speakContextMenuTranslation(_:)),
            keyEquivalent: ""
        )
        speakItem.target = self
        speakItem.isEnabled = CandidateSpeechService.shared.canSpeak(
            translation
        )
        if !speakItem.isEnabled {
            speakItem.title = "未安装对应的系统语音"
        }
        menu.addItem(speakItem)
        return menu
    }

    @objc private func insertContextMenuTranslation(_ sender: NSMenuItem) {
        guard
            let index = contextMenuCandidateIndex,
            let translation = contextMenuTranslation
        else {
            return
        }
        onCommitTranslation?(index, translation)
    }

    @objc private func speakContextMenuTranslation(_ sender: NSMenuItem) {
        guard let translation = contextMenuTranslation else { return }
        CandidateSpeechService.shared.speak(translation)
    }

    private func translationActionReserve(
        for item: CandidateDisplayItem
    ) -> CGFloat {
        guard actionableTranslation(for: item) != nil else { return 0 }
        // A reserve on every horizontal item would make a nine-candidate row
        // hundreds of points wider. The compact button overlays that row's
        // trailing padding; the vertical layout reserves one shared column.
        return settings.layout == .vertical ? 34 : 0
    }

    private func candidateTextFrame(
        _ frame: NSRect,
        item: CandidateDisplayItem
    ) -> NSRect {
        let reserve = translationActionReserve(for: item)
        return NSRect(
            x: frame.minX,
            y: frame.minY,
            width: max(1, frame.width - reserve),
            height: frame.height
        )
    }

    private func translationButtonFrame(for index: Int) -> NSRect {
        guard candidateFrames.indices.contains(index) else { return .zero }
        let frame = candidateFrames[index]
        let side: CGFloat = settings.layout == .horizontal
            ? 18
            : min(24, max(20, frame.height - 10))
        return NSRect(
            x: frame.maxX - side - (settings.layout == .horizontal ? 2 : 5),
            y: settings.layout == .horizontal
                ? frame.minY + 2
                : frame.midY - side / 2,
            width: side,
            height: side
        )
    }

    private func drawTranslationButton(
        in frame: NSRect,
        highlighted: Bool
    ) {
        let foreground = highlighted
            ? highlightedTextColor
            : resolvedAccentColor
        foreground.withAlphaComponent(highlighted ? 0.20 : 0.14).setFill()
        NSBezierPath(
            roundedRect: frame,
            xRadius: frame.height / 2,
            yRadius: frame.height / 2
        ).fill()
        let label = "译" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(
                ofSize: min(12, max(10, settings.fontSize - 4)),
                weight: .semibold
            ),
            .foregroundColor: foreground,
        ]
        let size = label.size(withAttributes: attributes)
        label.draw(
            at: NSPoint(
                x: frame.midX - size.width / 2,
                y: frame.midY - size.height / 2
            ),
            withAttributes: attributes
        )
    }

    private func preeditAttributes() -> [NSAttributedString.Key: Any] {
        let foregroundColor = settings.fillUsesSystem || usesLiquidGlass
            ? NSColor.secondaryLabelColor
            : normalTextColor.withAlphaComponent(0.68)
        return [
            .font: NSFont.systemFont(
                ofSize: max(11, settings.fontSize - 4),
                weight: .medium
            ),
            .foregroundColor: foregroundColor,
        ]
    }

    private func candidateAttributes(
        highlighted: Bool
    ) -> [NSAttributedString.Key: Any] {
        [
            .font: NSFont.systemFont(
                ofSize: settings.fontSize,
                weight: .regular
            ),
            .foregroundColor: highlighted
                ? highlightedTextColor
                : normalTextColor,
        ]
    }

    private func commentAttributes(
        highlighted: Bool
    ) -> [NSAttributedString.Key: Any] {
        let highlightedText = highlightedTextColor.withAlphaComponent(0.72)
        let normalComment = settings.fillUsesSystem || usesLiquidGlass
            ? NSColor.secondaryLabelColor
            : normalTextColor.withAlphaComponent(0.64)
        let paragraphStyle = NSMutableParagraphStyle()
        paragraphStyle.alignment = settings.layout == .horizontal
            ? .center
            : .natural
        paragraphStyle.lineBreakMode = .byWordWrapping
        return [
            .font: NSFont.systemFont(
                ofSize: commentFontSize,
                weight: .regular
            ),
            .foregroundColor: highlighted ? highlightedText : normalComment,
            .paragraphStyle: paragraphStyle,
        ]
    }

    private var commentFontSize: CGFloat {
        min(max(10.5, settings.fontSize * 0.68), 15)
    }

    private var horizontalCommentMaximumWidth: CGFloat {
        min(max(72, settings.fontSize * 4.2), 104)
    }

    private var verticalStackedCommentMaximumWidth: CGFloat {
        min(max(220, settings.fontSize * 18), 380)
    }

    private var verticalInlineCommentThreshold: CGFloat {
        min(max(330, settings.fontSize * 20), 460)
    }

    private func measuredInlineCommentSize(_ value: String?) -> NSSize {
        guard let value, !value.isEmpty else { return .zero }
        return (value as NSString).size(
            withAttributes: commentAttributes(highlighted: false)
        )
    }

    private func measuredCommentSize(
        _ value: String?,
        placement: CandidateCommentPlacement
    ) -> NSSize {
        guard let value, !value.isEmpty, placement != .none else {
            return .zero
        }
        let attributes = commentAttributes(highlighted: false)
        guard placement == .below else {
            return (value as NSString).size(withAttributes: attributes)
        }
        let maximumWidth = settings.layout == .horizontal
            ? horizontalCommentMaximumWidth
            : verticalStackedCommentMaximumWidth
        let bounds = (value as NSString).boundingRect(
            with: NSSize(
                width: maximumWidth,
                height: .greatestFiniteMagnitude
            ),
            options: [
                .usesLineFragmentOrigin,
                .usesFontLeading,
            ],
            attributes: attributes
        )
        return NSSize(
            width: min(ceil(bounds.width), maximumWidth),
            height: ceil(bounds.height)
        )
    }

    private func hintAttributes() -> [NSAttributedString.Key: Any] {
        let foregroundColor = settings.fillUsesSystem || usesLiquidGlass
            ? NSColor.tertiaryLabelColor
            : normalTextColor.withAlphaComponent(0.52)
        return [
            .font: NSFont.systemFont(
                ofSize: max(10, settings.fontSize - 5),
                weight: .medium
            ),
            .foregroundColor: foregroundColor,
        ]
    }

    private var resolvedAccentColor: NSColor {
        settings.accentUsesSystem
            ? .controlAccentColor
            : CandidateColorCodec.nsColor(
                hex: settings.accentColorHex,
                fallback: .controlAccentColor
            )
    }

    private var resolvedFillColor: NSColor {
        settings.fillUsesSystem
            ? .windowBackgroundColor
            : CandidateColorCodec.nsColor(
                hex: settings.fillColorHex,
                fallback: .windowBackgroundColor
            )
    }

    private var resolvedBorderColor: NSColor {
        settings.borderUsesSystem
            ? .separatorColor
            : CandidateColorCodec.nsColor(
                hex: settings.borderColorHex,
                fallback: .separatorColor
            )
    }

    private var normalTextColor: NSColor {
        guard !settings.fillUsesSystem, !usesLiquidGlass else {
            return .labelColor
        }
        return CandidateColorCodec.contrastingTextColor(for: resolvedFillColor)
    }

    private var highlightedTextColor: NSColor {
        settings.accentUsesSystem
            ? .white
            : CandidateColorCodec.contrastingTextColor(
                for: resolvedAccentColor
            )
    }

    private var badgeSide: CGFloat {
        min(max(settings.fontSize - 1, 13), 20)
    }

    private func candidateNumber(index: Int) -> String? {
        showNumbers ? "\(index + 1)" : nil
    }

    private func drawNiBadge(in rect: NSRect, highlighted: Bool) {
        if highlighted {
            NSColor.white.withAlphaComponent(0.94).setFill()
            NSBezierPath(
                roundedRect: rect.insetBy(dx: -1.5, dy: -1.5),
                xRadius: 4,
                yRadius: 4
            ).fill()
        }
        if let niBadgeImage {
            niBadgeImage.draw(
                in: rect,
                from: .zero,
                operation: .sourceOver,
                fraction: 1,
                respectFlipped: true,
                hints: [.interpolation: NSImageInterpolation.high]
            )
            return
        }

        let fallback = "Ni" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(
                ofSize: max(8, rect.height * 0.58),
                weight: .bold
            ),
            .foregroundColor: highlighted
                ? NSColor.systemBlue
                : resolvedAccentColor,
        ]
        let size = fallback.size(withAttributes: attributes)
        fallback.draw(
            at: NSPoint(
                x: rect.midX - size.width / 2,
                y: rect.midY - size.height / 2
            ),
            withAttributes: attributes
        )
    }

    private func drawSmartBadge(in rect: NSRect, highlighted: Bool) {
        let value = "✦" as NSString
        let attributes: [NSAttributedString.Key: Any] = [
            .font: NSFont.systemFont(
                ofSize: max(11, rect.height * 0.82),
                weight: .semibold
            ),
            .foregroundColor: highlighted
                ? NSColor.white
                : resolvedAccentColor,
        ]
        let size = value.size(withAttributes: attributes)
        value.draw(
            at: NSPoint(
                x: rect.midX - size.width / 2,
                y: rect.midY - size.height / 2
            ),
            withAttributes: attributes
        )
    }
}
