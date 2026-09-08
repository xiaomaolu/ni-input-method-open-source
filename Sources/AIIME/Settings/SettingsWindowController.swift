import AppKit
import OSLog
import SwiftUI

@MainActor
final class SettingsWindowController: NSWindowController, NSWindowDelegate {
    static let shared = SettingsWindowController()

    private static let logger = Logger(
        subsystem: "com.bluuemp.inputmethod.aiime",
        category: "SettingsWindow"
    )

    private static var windowTitle: String {
        Bundle.main.bundleIdentifier == "com.bluuemp.ni.localmodels.preview"
            ? "\(ProductBrand.settingsWindowTitle)（独立预览）"
            : ProductBrand.settingsWindowTitle
    }

    private init() {
        AIIMEPreferences.registerDefaults()
        let hostingController = NSHostingController(
            rootView: SettingsRootView()
        )
        let window = NSWindow(
            contentRect: NSRect(x: 0, y: 0, width: 900, height: 640),
            styleMask: [.titled, .closable, .miniaturizable, .resizable],
            backing: .buffered,
            defer: false
        )
        window.title = Self.windowTitle
        window.titleVisibility = .visible
        window.titlebarAppearsTransparent = false
        window.titlebarSeparatorStyle = .line
        window.toolbar = nil
        window.contentViewController = hostingController
        window.minSize = NSSize(width: 760, height: 560)
        window.isReleasedWhenClosed = false
        window.hidesOnDeactivate = false
        window.tabbingMode = .disallowed
        window.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary]
        window.setFrameAutosaveName("AIIMESettingsWindow")
        super.init(window: window)
        window.delegate = self
        shouldCascadeWindows = false
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    func show() {
        guard let window else { return }
        // Navigation containers can attach a toolbar after the hosting view is
        // mounted. Ni uses its own fixed sidebar, so keep the AppKit title bar
        // compact and prevent an empty toolbar row from covering page headers.
        window.toolbar = nil
        let policyChanged = NSApp.setActivationPolicy(.regular)
        SettingsApplicationMenu.installIfNeeded()
        Self.logger.notice(
            "Settings activation policy regular=\(policyChanged)"
        )
        if !window.isVisible, !window.setFrameUsingName("AIIMESettingsWindow") {
            window.center()
        }
        showWindow(nil)
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        Self.logger.notice("Settings window shown")
    }

    func windowWillClose(_: Notification) {
        let policyChanged = NSApp.setActivationPolicy(.accessory)
        Self.logger.notice(
            "Settings activation policy accessory=\(policyChanged)"
        )
    }

    var isConfigured: Bool {
        guard let window else { return false }
        SettingsApplicationMenu.installIfNeeded()
        return window.title == Self.windowTitle
            && window.contentViewController != nil
            && window.minSize.width >= 760
            && window.minSize.height >= 560
            && window.toolbar == nil
            && !window.hidesOnDeactivate
            && window.collectionBehavior.contains(.canJoinAllSpaces)
            && SettingsApplicationMenu.isConfigured
    }
}
