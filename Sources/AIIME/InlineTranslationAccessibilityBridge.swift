@preconcurrency import AppKit
@preconcurrency import ApplicationServices
import AIIMEDiagnostics
import OSLog

enum InlineTranslationAccessibilitySelectionResult: Equatable {
    case selected
    case selectedNeedsClientVerification
    case keyboardSelectionRequired(InlineTranslationKeyboardSelectionRequest)
    case permissionRequired
    case unsupported
}

struct InlineTranslationKeyboardSelectionRequest: Equatable, Sendable {
    let targetPID: pid_t
    let stepCount: Int
}

/// InputMethodKit routes synthetic editing keys back through the active input
/// method before the host editor receives them. Keep a short process-wide
/// ticket so every controller session can recognize those exact Shift+Left
/// events and pass them through without cancelling the translation which
/// created them.
final class InlineTranslationSyntheticKeyCoordinator: @unchecked Sendable {
    struct Token: Equatable, Hashable, Sendable {
        fileprivate let identifier = UUID()
    }

    static let shared = InlineTranslationSyntheticKeyCoordinator()

    private struct PendingSelection {
        let token: Token
        let expectedCount: Int
        var consumedCount: Int
        var latestClient: AnyObject?
    }

    private let lock = NSLock()
    private var pending: PendingSelection?

    private init() {}

    func begin(expectedCount: Int) -> Token {
        let token = Token()
        lock.lock()
        pending = PendingSelection(
            token: token,
            expectedCount: expectedCount,
            consumedCount: 0,
            latestClient: nil
        )
        lock.unlock()
        return token
    }

    func consumeIfExpected(
        keyCode: UInt16,
        modifiers: NSEvent.ModifierFlags,
        client: AnyObject?
    ) -> Bool {
        let disallowedModifiers: NSEvent.ModifierFlags = [
            .command,
            .control,
            .option,
        ]
        guard
            keyCode == 123,
            modifiers.contains(.shift),
            modifiers.intersection(disallowedModifiers).isEmpty
        else {
            return false
        }

        lock.lock()
        defer { lock.unlock() }
        guard var current = pending,
            current.consumedCount < current.expectedCount
        else {
            return false
        }
        current.consumedCount += 1
        if let client {
            current.latestClient = client
        }
        pending = current
        return true
    }

    func consumeSelectionCommandIfExpected(
        _ selectorName: String,
        client: AnyObject?
    ) -> Bool {
        guard
            selectorName == "moveBackwardAndModifySelection:"
                || selectorName == "moveLeftAndModifySelection:"
        else {
            return false
        }
        lock.lock()
        defer { lock.unlock() }
        guard var current = pending,
            current.consumedCount < current.expectedCount
        else {
            return false
        }
        current.consumedCount += 1
        if let client {
            current.latestClient = client
        }
        pending = current
        return true
    }

    func isActive(_ token: Token) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return pending?.token == token
    }

    func consumedCount(for token: Token) -> Int {
        lock.lock()
        defer { lock.unlock() }
        guard pending?.token == token else { return 0 }
        return pending?.consumedCount ?? 0
    }

    func allEventsConsumed(for token: Token) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        guard let pending, pending.token == token else { return false }
        return pending.consumedCount == pending.expectedCount
    }

    func latestClient(for token: Token) -> AnyObject? {
        lock.lock()
        defer { lock.unlock() }
        guard pending?.token == token else { return nil }
        return pending?.latestClient
    }

    func end(_ token: Token) {
        lock.lock()
        if pending?.token == token {
            pending = nil
        }
        lock.unlock()
    }
}

/// A deliberately narrow Accessibility bridge for editors that expose text
/// through IMKTextInput but ignore its explicit replacement range. It changes
/// only the focused element's selection; InputMethodKit still owns the single
/// final text insertion.
enum InlineTranslationAccessibilityBridge {
    private struct FocusedTarget {
        let element: AXUIElement?
        let pid: pid_t
    }

    private static let logger = Logger(
        subsystem: "com.bluuemp.inputmethod.aiime",
        category: "InlineTranslationAccessibility"
    )

    static var isTrusted: Bool {
        AXIsProcessTrusted()
    }

    static func requestAccess() {
        let options = [
            kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true,
        ] as CFDictionary
        _ = AXIsProcessTrustedWithOptions(options)
    }

    static func selectSourceImmediatelyBeforeCaret(
        _ source: String
    ) -> InlineTranslationAccessibilitySelectionResult {
        guard isTrusted else {
            logger.notice("Accessibility selection requires permission")
            return .permissionRequired
        }
        guard !source.isEmpty else {
            logger.error("Accessibility selection rejected empty source")
            return .unsupported
        }

        guard
            let target = focusedTarget(),
            let focusedElement = target.element
        else {
            logger.error("Focused Accessibility element is unavailable")
            return .unsupported
        }
        guard let originalSelectionValue = copyAttribute(
            kAXSelectedTextRangeAttribute as CFString,
            from: focusedElement
        ), let originalSelection = range(from: originalSelectionValue),
            let targetRange = InlineTranslationAccessibilityRangeResolver
                .targetRange(
                    caretRange: NSRange(
                        location: originalSelection.location,
                        length: originalSelection.length
                    ),
                    sourceUTF16Length: source.utf16.count
                )
        else {
            logger.debug("Focused element does not expose a usable AX text range")
            return .unsupported
        }

        var settable = DarwinBoolean(false)
        guard
            AXUIElementIsAttributeSettable(
                focusedElement,
                kAXSelectedTextRangeAttribute as CFString,
                &settable
            ) == .success,
            settable.boolValue
        else {
            logger.debug("Focused element AX text range is not settable")
            return .unsupported
        }

        var targetCFRange = CFRange(
            location: targetRange.location,
            length: targetRange.length
        )
        guard let targetValue = AXValueCreate(.cfRange, &targetCFRange),
            AXUIElementSetAttributeValue(
                focusedElement,
                kAXSelectedTextRangeAttribute as CFString,
                targetValue
            ) == .success
        else {
            logger.error("Failed to set focused element AX text range")
            return .unsupported
        }

        guard let selectedText = copyAttribute(
            kAXSelectedTextAttribute as CFString,
            from: focusedElement
        ) as? String else {
            // Chromium/Electron and WeChat can make the range writable without
            // exposing AXSelectedText. The caller must verify the resulting
            // selection through IMKTextInput before it inserts anything.
            logger.debug("AX range selected; selected text requires IMK verification")
            return .selectedNeedsClientVerification
        }
        guard selectedText == source else {
            _ = AXUIElementSetAttributeValue(
                focusedElement,
                kAXSelectedTextRangeAttribute as CFString,
                originalSelectionValue
            )
            logger.error("AX range selected unexpected text; original caret restored")
            return .unsupported
        }
        logger.debug("AX range selection verified")
        return .selected
    }

    /// Last-resort selection for custom editors which implement ordinary
    /// keyboard editing but do not expose a writable Accessibility text range.
    /// Prepare the last-resort keyboard selection without posting any event
    /// from inside the current InputMethodKit callback. The caller schedules
    /// the request asynchronously so the host editor can process every event.
    static func prepareSourceSelectionUsingKeyboard(
        _ source: String
    ) -> InlineTranslationAccessibilitySelectionResult {
        guard isTrusted else {
            logger.notice("Accessibility keyboard selection requires permission")
            return .permissionRequired
        }
        let stepCount = InlineTranslationKeyboardSelectionPlan
            .backwardStepCount(source: source)
        guard stepCount > 0 else { return .unsupported }

        guard let target = keyboardTarget() else {
            logger.error("Keyboard fallback could not resolve the focused app")
            return .unsupported
        }
        let targetPID = target.pid
        guard
            targetPID > 0,
            targetPID != pid_t(ProcessInfo.processInfo.processIdentifier)
        else {
            logger.error("Keyboard fallback could not resolve target process")
            return .unsupported
        }

        return .keyboardSelectionRequired(
            InlineTranslationKeyboardSelectionRequest(
                targetPID: targetPID,
                stepCount: stepCount
            )
        )
    }

    static func postSourceSelectionUsingKeyboard(
        _ request: InlineTranslationKeyboardSelectionRequest
    ) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInteractive).async {
                continuation.resume(
                    returning: postSourceSelectionUsingKeyboardSynchronously(
                        request
                    )
                )
            }
        }
    }

    private static func postSourceSelectionUsingKeyboardSynchronously(
        _ request: InlineTranslationKeyboardSelectionRequest
    ) -> Bool {
        guard
            request.targetPID > 0,
            request.stepCount > 0,
            let eventSource = CGEventSource(stateID: .combinedSessionState)
        else {
            return false
        }

        let leftArrowKeyCode: CGKeyCode = 123
        for _ in 0..<request.stepCount {
            guard
                let keyDown = CGEvent(
                    keyboardEventSource: eventSource,
                    virtualKey: leftArrowKeyCode,
                    keyDown: true
                ),
                let keyUp = CGEvent(
                    keyboardEventSource: eventSource,
                    virtualKey: leftArrowKeyCode,
                    keyDown: false
                )
            else {
                logger.error("Keyboard fallback could not create key events")
                return false
            }
            keyDown.flags = .maskShift
            keyUp.flags = .maskShift
            keyDown.postToPid(request.targetPID)
            keyUp.postToPid(request.targetPID)
        }
        logger.debug(
            "Keyboard fallback posted selection steps=\(request.stepCount, privacy: .public) pid=\(request.targetPID, privacy: .public)"
        )
        return true
    }

    static func keyboardSelectionTargetIsStillFrontmost(
        _ request: InlineTranslationKeyboardSelectionRequest
    ) -> Bool {
        NSWorkspace.shared.frontmostApplication?.processIdentifier
            == request.targetPID
    }

    static func restoreCaretAfterKeyboardSelection(
        _ request: InlineTranslationKeyboardSelectionRequest
    ) {
        restoreCaretAfterKeyboardSelection(targetPID: request.targetPID)
    }

    static func restoreCaretAfterSelection() {
        guard let target = focusedTarget() else { return }

        if let focusedElement = target.element,
            let selectionValue = copyAttribute(
                kAXSelectedTextRangeAttribute as CFString,
                from: focusedElement
            ), let selection = range(from: selectionValue), selection.length > 0
        {
            var caretRange = CFRange(
                location: selection.location + selection.length,
                length: 0
            )
            if let caretValue = AXValueCreate(.cfRange, &caretRange),
                AXUIElementSetAttributeValue(
                    focusedElement,
                    kAXSelectedTextRangeAttribute as CFString,
                    caretValue
                ) == .success
            {
                return
            }
        }

        restoreCaretAfterKeyboardSelection(targetPID: target.pid)
    }

    /// Input-method processes do not always receive
    /// `kAXFocusedUIElementAttribute` from the system-wide element. Chromium,
    /// Electron and WeChat are common examples. Resolve the focused app as a
    /// second route and retain its PID even when it does not expose a focused
    /// child. The PID is sufficient for the permission-gated keyboard
    /// selection fallback, whose result is verified by IMK before insertion.
    private static func focusedTarget() -> FocusedTarget? {
        let ownPID = pid_t(ProcessInfo.processInfo.processIdentifier)
        let systemWideElement = AXUIElementCreateSystemWide()

        if let focusedElement = copyElementAttribute(
            kAXFocusedUIElementAttribute as CFString,
            from: systemWideElement
        ), let target = target(for: focusedElement), target.pid != ownPID {
            return target
        }

        if let focusedApplication = copyElementAttribute(
            kAXFocusedApplicationAttribute as CFString,
            from: systemWideElement
        ), let applicationTarget = target(for: focusedApplication),
            applicationTarget.pid != ownPID
        {
            let focusedElement = copyElementAttribute(
                kAXFocusedUIElementAttribute as CFString,
                from: focusedApplication
            )
            logger.debug(
                "Resolved focused app through AX application pid=\(applicationTarget.pid, privacy: .public) child=\(focusedElement != nil, privacy: .public)"
            )
            return FocusedTarget(
                element: focusedElement,
                pid: applicationTarget.pid
            )
        }

        guard
            let frontmostApplication = NSWorkspace.shared.frontmostApplication,
            frontmostApplication.processIdentifier > 0,
            frontmostApplication.processIdentifier != ownPID
        else {
            return nil
        }
        let pid = frontmostApplication.processIdentifier
        let applicationElement = AXUIElementCreateApplication(pid)
        let focusedElement = copyElementAttribute(
            kAXFocusedUIElementAttribute as CFString,
            from: applicationElement
        )
        logger.debug(
            "Resolved focused app through NSWorkspace pid=\(pid, privacy: .public) child=\(focusedElement != nil, privacy: .public)"
        )
        return FocusedTarget(element: focusedElement, pid: pid)
    }

    /// Keyboard delivery needs only the frontmost application's PID. Avoid
    /// asking an unresponsive Chromium/Electron accessibility tree for its
    /// focused child a second time: that query can block long enough for a
    /// later shortcut invocation to cancel the translation which already
    /// selected the source.
    private static func keyboardTarget() -> FocusedTarget? {
        let ownPID = pid_t(ProcessInfo.processInfo.processIdentifier)
        guard
            let frontmostApplication = NSWorkspace.shared.frontmostApplication,
            frontmostApplication.processIdentifier > 0,
            frontmostApplication.processIdentifier != ownPID
        else {
            return nil
        }
        return FocusedTarget(
            element: nil,
            pid: frontmostApplication.processIdentifier
        )
    }

    private static func target(for element: AXUIElement) -> FocusedTarget? {
        var pid: pid_t = 0
        guard AXUIElementGetPid(element, &pid) == .success, pid > 0 else {
            return nil
        }
        return FocusedTarget(element: element, pid: pid)
    }

    private static func restoreCaretAfterKeyboardSelection(targetPID: pid_t) {
        guard let eventSource = CGEventSource(stateID: .combinedSessionState),
            let keyDown = CGEvent(
                keyboardEventSource: eventSource,
                virtualKey: 124,
                keyDown: true
            ),
            let keyUp = CGEvent(
                keyboardEventSource: eventSource,
                virtualKey: 124,
                keyDown: false
            )
        else {
            return
        }
        keyDown.postToPid(targetPID)
        keyUp.postToPid(targetPID)
    }

    private static func copyAttribute(
        _ attribute: CFString,
        from element: AXUIElement
    ) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(
            element,
            attribute,
            &value
        ) == .success else {
            return nil
        }
        return value
    }

    private static func copyElementAttribute(
        _ attribute: CFString,
        from element: AXUIElement
    ) -> AXUIElement? {
        guard let value = copyAttribute(attribute, from: element),
            CFGetTypeID(value) == AXUIElementGetTypeID()
        else {
            return nil
        }
        return unsafeDowncast(value, to: AXUIElement.self)
    }

    private static func range(from value: CFTypeRef) -> CFRange? {
        guard CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        let axValue = unsafeDowncast(value, to: AXValue.self)
        guard AXValueGetType(axValue) == .cfRange else { return nil }
        var range = CFRange()
        guard AXValueGetValue(axValue, .cfRange, &range) else { return nil }
        return range
    }
}
