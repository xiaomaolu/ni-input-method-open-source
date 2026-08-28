@preconcurrency import AppKit
import AIIMEAI
import OSLog

enum CandidateDisplayBadge: Equatable {
    case ni
}

struct CandidateDisplayItem: Equatable {
    let text: String
    let comment: String?
    let badge: CandidateDisplayBadge?

    init(
        text: String,
        comment: String? = nil,
        badge: CandidateDisplayBadge? = nil
    ) {
        self.text = text
        self.comment = comment
        self.badge = badge
    }
}

@MainActor
final class CandidateWindowController {
    private static let logger = Logger(
        subsystem: "com.bluuemp.inputmethod.aiime",
        category: "CandidateWindow"
    )

    private let panel: NSPanel
    private let candidateView = CandidateContentView()
    private var glassSurfaceView: NSView?

    init() {
        panel = NSPanel(
            contentRect: NSRect(x: 0, y: 0, width: 360, height: 72),
            styleMask: [.borderless, .nonactivatingPanel],
            backing: .buffered,
            defer: true
        )
        panel.backgroundColor = .clear
        panel.isOpaque = false
        panel.hasShadow = true
        panel.level = .popUpMenu
        panel.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        panel.hidesOnDeactivate = false
        panel.isReleasedWhenClosed = false
        panel.ignoresMouseEvents = true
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
    }

    func show(
        preedit: String,
        candidates: [String],
        highlightedIndex: Int,
        caretRect: NSRect,
        showNumbersOverride: Bool? = nil,
        actionHint: String? = nil
    ) {
        show(
            preedit: preedit,
            items: candidates.map { CandidateDisplayItem(text: $0) },
            highlightedIndex: highlightedIndex,
            caretRect: caretRect,
            showNumbersOverride: showNumbersOverride,
            actionHint: actionHint
        )
    }

    func show(
        preedit: String,
        items: [CandidateDisplayItem],
        highlightedIndex: Int,
        caretRect: NSRect,
        showNumbersOverride: Bool? = nil,
        actionHint: String? = nil
    ) {
        guard !preedit.isEmpty, !items.isEmpty else {
            hide()
            return
        }

        let settings = AIIMEPreferences.candidateSnapshot
        switch settings.appearance {
        case .system:
            panel.appearance = nil
        case .light:
            panel.appearance = NSAppearance(named: .aqua)
        case .dark:
            panel.appearance = NSAppearance(named: .darkAqua)
        }
        configureSurface(settings)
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
        panel.orderFrontRegardless()
        Self.logger.notice(
            "Showing candidates preedit=\(preedit, privacy: .public) count=\(items.count) x=\(origin.x) y=\(origin.y)"
        )
    }

    func hide() {
        panel.orderOut(nil)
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

    static func renderDiagnosticPreview(to url: URL) throws {
        let view = CandidateContentView()
        let size = view.update(
            preedit: "ce shi",
            items: [
                CandidateDisplayItem(
                    text: "测试",
                    comment: "test · examination · trial"
                ),
                CandidateDisplayItem(
                    text: "测试一下",
                    comment: "give it a try",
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
                layout: .horizontal,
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
    private var candidateFrames: [NSRect] = []
    private var commentPlacements: [CandidateCommentPlacement] = []
    private var showNumbers = true
    var usesLiquidGlass = false
    private var settings = CandidatePreferencesSnapshot(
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
        self.preedit = preedit
        self.settings = settings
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
                badge: item.badge
            )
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
                ceil(contentWidth) + 18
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
            if highlighted {
                resolvedAccentColor.setFill()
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
                ? candidateFrame.minY + 5 + primaryLineHeight / 2
                : candidateFrame.midY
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
                ? candidateFrame.midX - primaryWidth / 2
                : candidateFrame.minX + 9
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
            if item.badge == .ni {
                drawNiBadge(
                    in: NSRect(
                        x: cursorX,
                        y: primaryCenterY - badgeSide / 2,
                        width: badgeSide,
                        height: badgeSide
                    ),
                    highlighted: highlighted
                )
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
                            ? candidateFrame.width - 10
                            : candidateFrame.maxX - titleOrigin.x - 9
                    )
                    let commentX = settings.layout == .horizontal
                        ? candidateFrame.midX - commentWidth / 2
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
        }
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
}
