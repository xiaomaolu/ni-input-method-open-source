import Carbon.HIToolbox
import Foundation

public enum InputSourceHealthReader {
    public static let bundleID = "com.bluuemp.inputmethod.aiime"
    public static let modeID = bundleID + ".pinyin"

    /// Read only the two source-list keys through cfprefsd, not cached plist
    /// files or entire preference domains. No synchronize/write operations.
    @MainActor public static func capture() -> InputSourceHealthSnapshot {
        guard Thread.isMainThread else {
            return InputSourceHealthSnapshot(parentRegistered: nil, modeRegistered: nil,
                modeEnabled: nil, modeSelectable: nil, modeSelected: nil,
                preferences: .init(modern: .unavailable, legacy: .unavailable))
        }
        func membership(_ domain: String, _ key: String) -> InputSourceListMembership {
            InputSourceListMembership.parse(CFPreferencesCopyAppValue(key as CFString, domain as CFString),
                bundleID: bundleID, modeID: modeID)
        }
        let preferences = InputSourcePreferenceEvidence(
            modern: membership("com.apple.inputsources", "AppleEnabledThirdPartyInputSources"),
            legacy: membership("com.apple.HIToolbox", "AppleEnabledInputSources"))
        let filter = [kTISPropertyBundleID as String: bundleID] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] else {
            return InputSourceHealthSnapshot(parentRegistered: nil, modeRegistered: nil,
                modeEnabled: nil, modeSelectable: nil, modeSelected: nil, preferences: preferences)
        }
        func string(_ source: TISInputSource, _ key: CFString) -> String? {
            guard let pointer = TISGetInputSourceProperty(source, key) else { return nil }
            let value = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
            return CFGetTypeID(value) == CFStringGetTypeID() ? value as? String : nil
        }
        func flag(_ source: TISInputSource?, _ key: CFString) -> Bool? {
            guard let source, let pointer = TISGetInputSourceProperty(source, key) else { return nil }
            let value = Unmanaged<CFTypeRef>.fromOpaque(pointer).takeUnretainedValue()
            guard CFGetTypeID(value) == CFBooleanGetTypeID() else { return nil }
            return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(pointer).takeUnretainedValue())
        }
        let mode = list.first { string($0, kTISPropertyInputSourceID) == modeID }
        let current = TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
        return InputSourceHealthSnapshot(
            parentRegistered: list.contains { string($0, kTISPropertyInputSourceID) == bundleID },
            modeRegistered: mode != nil,
            modeEnabled: flag(mode, kTISPropertyInputSourceIsEnabled),
            modeSelectable: flag(mode, kTISPropertyInputSourceIsSelectCapable),
            modeSelected: current.map { string($0, kTISPropertyInputSourceID) == modeID },
            preferences: preferences)
    }
}
