import AppKit
import Foundation

@MainActor
enum SettingsPlatformActions {
    static func openKeyboardSettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.Keyboard-Settings.extension?Shortcuts",
            "x-apple.systempreferences:com.apple.preference.keyboard?Shortcuts",
        ]
        for value in candidates {
            guard let url = URL(string: value) else { continue }
            if NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    static func openInputSourceSettings() {
        // Opens the Keyboard settings pane where the user adds an input source
        // via Edit > "+". There is no public anchor for the add sheet itself, so
        // the user still clicks through; this just saves them finding the pane.
        let candidates = [
            "x-apple.systempreferences:com.apple.Keyboard-Settings.extension",
            "x-apple.systempreferences:com.apple.preference.keyboard",
        ]
        for value in candidates {
            guard let url = URL(string: value) else { continue }
            if NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    static func openAccessibilitySettings() {
        let candidates = [
            "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility",
            "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_Accessibility",
        ]
        for value in candidates {
            guard let url = URL(string: value) else { continue }
            if NSWorkspace.shared.open(url) {
                return
            }
        }
    }

    static func openUserDataDirectory() {
        try? FileManager.default.createDirectory(
            at: AIIMEPreferences.userDataURL,
            withIntermediateDirectories: true
        )
        NSWorkspace.shared.activateFileViewerSelecting([
            AIIMEPreferences.userDataURL
        ])
    }

    static func copyDiagnostics() {
        let version = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleShortVersionString"
        ) as? String ?? "未知"
        let build = Bundle.main.object(
            forInfoDictionaryKey: "CFBundleVersion"
        ) as? String ?? "未知"
        let settings = AIIMEPreferences.candidateSnapshot
        let pinyinSettings = AIIMEPreferences.pinyinSnapshot
        let report = """
        \(ProductBrand.displayName) \(version) (\(build))
        macOS \(ProcessInfo.processInfo.operatingSystemVersionString)
        候选布局：\(settings.layout.title)
        候选数量：\(settings.count)
        候选字号：\(Int(settings.fontSize))
        每项释义：\(settings.translationMeaningCount)
        拼音方案：\(pinyinSettings.inputScheme.title)
        模糊拼音：\(pinyinSettings.fuzzyMode.title)
        首字母简拼：\(pinyinSettings.abbreviationEnabled)
        按键纠错：\(pinyinSettings.typoCorrectionEnabled)
        双拼兼容全拼：\(pinyinSettings.fullPinyinCompatible)
        当前拼音配置：\(pinyinSettings.schemaIdentifier)
        用户数据：\(AIIMEPreferences.userDataURL.path)
        """
        copyDiagnostics(report)
    }

    static func copyDiagnostics(_ report: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(report, forType: .string)
    }
}
