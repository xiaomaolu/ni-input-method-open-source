// Run in the user's Aqua session with Ni selected and an empty Codex composer focused.
// Sends physical key events to that process only. Never press Return or log draft content.
import AppKit
import ApplicationServices
import Carbon

func stop(_ reason: String) -> Never { print(reason); exit(1) }
guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: "com.openai.codex").first(where: { $0.isActive }) else { stop("Codex must be frontmost") }
let root = AXUIElementCreateApplication(app.processIdentifier)
func attr(_ el: AXUIElement, _ key: String) -> CFTypeRef? {
    var value: CFTypeRef?
    guard AXUIElementCopyAttributeValue(el, key as CFString, &value) == .success else { return nil }
    return value
}
guard let focused = attr(root, kAXFocusedUIElementAttribute) else { stop("No accessible focused element") }
let editor = focused as! AXUIElement
func value() -> String {
    guard app.isActive, let current = attr(root, kAXFocusedUIElementAttribute), CFEqual(current, editor),
          attr(editor,kAXRoleAttribute) as? String == "AXTextArea",
          attr(editor,kAXDescriptionAttribute) as? String == "和 Codex 一起工作",
          let text = attr(editor,kAXValueAttribute) as? String else { stop("Focus changed or editor unavailable") }
    let source = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    guard let ptr = TISGetInputSourceProperty(source,kTISPropertyInputSourceID),
          Unmanaged<CFString>.fromOpaque(ptr).takeUnretainedValue() as String == "com.bluuemp.inputmethod.aiime.pinyin" else { stop("Ni is not selected") }
    return text
}
let original = value()
guard original.isEmpty || original == "\n" else { stop("Skipping nonempty draft") }
func key(_ code: CGKeyCode) {
    _ = value()
    for down in [true,false] {
        guard let e = CGEvent(keyboardEventSource:nil,virtualKey:code,keyDown:down) else { stop("No keyboard event") }
        e.flags = []; e.postToPid(app.processIdentifier)
        usleep(45000)
    }
    usleep(120000)
}
for k: CGKeyCode in [45,34,4,0,31] { key(k) }
func visible() -> String { value().trimmingCharacters(in: .newlines) }
guard ["nihao","ni hao"].contains(visible()) else { stop("Composition was not observed; stopped without submitting") }
key(49)
guard visible() == "你好" else { stop("Chinese commit failed; stopped without submitting") }
key(51)
guard visible() == "你" else { stop("Editor changed during cleanup") }
key(51)
guard value() == original else { stop("Editor did not return to its original empty state") }
print("PASS: nihao + Space committed 你好 in Codex; empty draft restored")
