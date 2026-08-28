#!/usr/bin/env xcrun swift

import Carbon.HIToolbox
import Foundation

private func stringProperty(
    _ source: TISInputSource,
    _ key: CFString
) -> String? {
    guard let pointer = TISGetInputSourceProperty(source, key) else {
        return nil
    }

    return Unmanaged<CFString>
        .fromOpaque(pointer)
        .takeUnretainedValue() as String
}

private func boolProperty(
    _ source: TISInputSource,
    _ key: CFString
) -> Bool? {
    guard let pointer = TISGetInputSourceProperty(source, key) else {
        return nil
    }

    let value = Unmanaged<CFBoolean>
        .fromOpaque(pointer)
        .takeUnretainedValue()
    return CFBooleanGetValue(value)
}

private func urlProperty(
    _ source: TISInputSource,
    _ key: CFString
) -> URL? {
    guard let pointer = TISGetInputSourceProperty(source, key) else {
        return nil
    }

    return Unmanaged<CFURL>
        .fromOpaque(pointer)
        .takeUnretainedValue() as URL
}

private func stringArrayProperty(
    _ source: TISInputSource,
    _ key: CFString
) -> [String]? {
    guard let pointer = TISGetInputSourceProperty(source, key) else {
        return nil
    }

    let value = Unmanaged<CFArray>
        .fromOpaque(pointer)
        .takeUnretainedValue() as NSArray
    return value.compactMap { $0 as? String }
}

var arguments = Array(CommandLine.arguments.dropFirst())
var selectRequested = false
var enableRequested = false
var disableRequested = false

if arguments.first == "--current" {
    let currentSource = TISCopyCurrentKeyboardInputSource().takeRetainedValue()
    let identifier = stringProperty(
        currentSource,
        kTISPropertyInputSourceID
    ) ?? "<unknown>"
    print("id=\(identifier)")
    exit(0)
}

if arguments.first == "--select" {
    selectRequested = true
    arguments.removeFirst()
}

if arguments.first == "--enable" {
    enableRequested = true
    arguments.removeFirst()
}

if arguments.first == "--disable" {
    disableRequested = true
    arguments.removeFirst()
}

if arguments.first == "--register" {
    guard arguments.count >= 2 else {
        FileHandle.standardError.write(
            Data("usage: inspect_input_sources.swift --register <bundle> [id]\n".utf8)
        )
        exit(2)
    }

    let bundleURL = URL(fileURLWithPath: arguments[1]) as CFURL
    let status = TISRegisterInputSource(bundleURL)
    guard status == noErr else {
        FileHandle.standardError.write(
            Data("TISRegisterInputSource failed with status \(status)\n".utf8)
        )
        exit(1)
    }

    print("registered=\(arguments[1])")
    arguments.removeFirst(2)
}

let targetIdentifier = arguments.first
    ?? "com.bluuemp.inputmethod.aiime.pinyin"
let listAll = targetIdentifier == "--all"
let inputSources = TISCreateInputSourceList(nil, true).takeRetainedValue()
    as NSArray

var found = false
for case let source as TISInputSource in inputSources {
    let identifier = stringProperty(source, kTISPropertyInputSourceID)
    guard listAll || identifier == targetIdentifier else {
        continue
    }

    found = true
    let name = stringProperty(source, kTISPropertyLocalizedName) ?? "<unknown>"
    let bundleIdentifier = stringProperty(source, kTISPropertyBundleID)
        ?? "<unknown>"
    let category = stringProperty(source, kTISPropertyInputSourceCategory)
        ?? "<unknown>"
    let type = stringProperty(source, kTISPropertyInputSourceType)
        ?? "<unknown>"
    let enabled = boolProperty(source, kTISPropertyInputSourceIsEnabled) ?? false
    let selected = boolProperty(source, kTISPropertyInputSourceIsSelected)
        ?? false
    let asciiCapable = boolProperty(
        source,
        kTISPropertyInputSourceIsASCIICapable
    ) ?? false
    let enableCapable = boolProperty(
        source,
        kTISPropertyInputSourceIsEnableCapable
    ) ?? false
    let selectable = boolProperty(
        source,
        kTISPropertyInputSourceIsSelectCapable
    ) ?? false
    let inputMode = stringProperty(source, kTISPropertyInputModeID)
        ?? "<unknown>"
    let languages = stringArrayProperty(
        source,
        kTISPropertyInputSourceLanguages
    ) ?? []
    let iconURL = urlProperty(source, kTISPropertyIconImageURL)

    print("id=\(identifier ?? "<unknown>")")
    print("name=\(name)")
    print("bundle=\(bundleIdentifier)")
    print("category=\(category)")
    print("type=\(type)")
    print("mode=\(inputMode)")
    print("languages=\(languages.joined(separator: ","))")
    print("ascii_capable=\(asciiCapable)")
    print("enable_capable=\(enableCapable)")
    print("enabled=\(enabled)")
    print("selected=\(selected)")
    print("selectable=\(selectable)")
    print("icon=\(iconURL?.path ?? "<unknown>")")

    if enableRequested {
        let status = TISEnableInputSource(source)
        guard status == noErr else {
            FileHandle.standardError.write(
                Data("TISEnableInputSource failed with status \(status)\n".utf8)
            )
            exit(1)
        }
        print("enabled_now=true")
    }

    if disableRequested {
        let status = TISDisableInputSource(source)
        guard status == noErr else {
            FileHandle.standardError.write(
                Data("TISDisableInputSource failed with status \(status)\n".utf8)
            )
            exit(1)
        }
        print("enabled_now=false")
    }

    if selectRequested {
        let status = TISSelectInputSource(source)
        guard status == noErr else {
            FileHandle.standardError.write(
                Data("TISSelectInputSource failed with status \(status)\n".utf8)
            )
            exit(1)
        }
        print("selected=true")
    }
}

if !found && !listAll {
    FileHandle.standardError.write(
        Data("Input source not found: \(targetIdentifier)\n".utf8)
    )
    exit(1)
}
