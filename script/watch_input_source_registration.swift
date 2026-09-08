#!/usr/bin/env swift
// Read-only Ni registration/notification probe. Never enables, selects, or
// registers an input source; captures no keystrokes or editor contents.
import Carbon.HIToolbox
import Foundation

let duration = CommandLine.arguments.dropFirst().first.flatMap(Double.init) ?? 0
guard duration.isFinite, duration >= 0, duration <= 60 else {
  fputs("usage: watch_input_source_registration.swift [seconds: 0...60]\n", stderr)
  exit(2)
}
@MainActor enum RegistrationProbe {
  static let bundleID = "com.bluuemp.inputmethod.aiime"
  static func string(_ source: TISInputSource, _ key: CFString) -> String? {
    guard let value = TISGetInputSourceProperty(source, key) else { return nil }
    return Unmanaged<CFString>.fromOpaque(value).takeUnretainedValue() as String
  }
  static func flag(_ source: TISInputSource, _ key: CFString) -> Bool {
    guard let value = TISGetInputSourceProperty(source, key) else { return false }
    return CFBooleanGetValue(Unmanaged<CFBoolean>.fromOpaque(value).takeUnretainedValue())
  }
  static func snapshot(_ event: String) {
    let filter = [kTISPropertyBundleID as String: bundleID] as CFDictionary
    var record: [String: Any] = [
      "time": ISO8601DateFormatter().string(from: Date()), "event": event,
      "scope": "tis_only_not_menu_validation",
    ]
    for allInstalled in [true, false] {
      let sources = TISCreateInputSourceList(filter, allInstalled).takeRetainedValue() as NSArray
      record[allInstalled ? "installed" : "enabled_list"] = sources.map { value -> [String: Any] in
        let source = value as! TISInputSource
        return [
          "id": string(source, kTISPropertyInputSourceID) ?? "unknown",
          "enabled": flag(source, kTISPropertyInputSourceIsEnabled),
          "selected": flag(source, kTISPropertyInputSourceIsSelected),
          "selectable": flag(source, kTISPropertyInputSourceIsSelectCapable),
        ]
      }
    }
    if let data = try? JSONSerialization.data(withJSONObject: record, options: [.sortedKeys]),
      let line = String(data: data, encoding: .utf8)
    {
      print(line)
      fflush(stdout)
    }
  }
}
let center = DistributedNotificationCenter.default()
let observers = [
  kTISNotifyEnabledKeyboardInputSourcesChanged,
  kTISNotifySelectedKeyboardInputSourceChanged,
].map { name in
  center.addObserver(forName: Notification.Name(name as String), object: nil, queue: .main) {
    let event = $0.name.rawValue
    MainActor.assumeIsolated { RegistrationProbe.snapshot(event) }
  }
}
MainActor.assumeIsolated { RegistrationProbe.snapshot("initial") }
if duration > 0 {
  RunLoop.current.run(until: Date().addingTimeInterval(duration))
  MainActor.assumeIsolated { RegistrationProbe.snapshot("final") }
}
observers.forEach { center.removeObserver($0) }
