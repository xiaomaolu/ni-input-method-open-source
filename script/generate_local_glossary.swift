#!/usr/bin/env swift

import Foundation

enum GlossaryGenerationError: LocalizedError {
    case usage
    case gzipFailed(String)
    case invalidUTF8(String)

    var errorDescription: String? {
        switch self {
        case .usage:
            return "usage: generate_local_glossary.swift <rime-dict> <cedict.txt|cedict.txt.gz> <output.tsv>"
        case let .gzipFailed(message):
            return "Could not decompress CC-CEDICT: \(message)"
        case let .invalidUTF8(path):
            return "Dictionary is not valid UTF-8: \(path)"
        }
    }
}

func dictionaryText(at path: String) throws -> String {
    if path.hasSuffix(".gz") {
        let process = Process()
        let output = Pipe()
        let errors = Pipe()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/gunzip")
        process.arguments = ["-c", path]
        process.standardOutput = output
        process.standardError = errors
        try process.run()
        let data = output.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else {
            let message = String(
                data: errors.fileHandleForReading.readDataToEndOfFile(),
                encoding: .utf8
            ) ?? "unknown error"
            throw GlossaryGenerationError.gzipFailed(message)
        }
        guard let text = String(data: data, encoding: .utf8) else {
            throw GlossaryGenerationError.invalidUTF8(path)
        }
        return text
    }

    return try String(contentsOfFile: path, encoding: .utf8)
}

func rimeHeadwords(at path: String) throws -> Set<String> {
    let text = try String(contentsOfFile: path, encoding: .utf8)
    var result = Set<String>()
    var reachedEntries = false
    for rawLine in text.components(separatedBy: .newlines) {
        let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
        if line == "..." {
            reachedEntries = true
            continue
        }
        guard reachedEntries, !line.isEmpty, !line.hasPrefix("#") else {
            continue
        }
        let fields = line.split(
            separator: "\t",
            omittingEmptySubsequences: false
        )
        if let headword = fields.first, !headword.isEmpty {
            result.insert(String(headword))
        }
    }
    return result
}

func cleanedDefinition(_ definition: Substring) -> String? {
    var value = definition.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !value.isEmpty else { return nil }

    let skippedPrefixes = [
        "cl:",
        "abbr. for ",
        "also written ",
        "classifier for ",
        "old variant of ",
        "same as ",
        "see ",
        "see also ",
        "used in ",
        "variant of ",
    ]
    let lowercase = value.lowercased()
    guard !skippedPrefixes.contains(where: { lowercase.hasPrefix($0) }) else {
        return nil
    }

    // Candidate comments are intentionally compact. Remove leading usage
    // labels while retaining the useful English gloss that follows them.
    while value.hasPrefix("("),
        let closing = value.firstIndex(of: ")"),
        value.distance(from: value.startIndex, to: closing) <= 28
    {
        value = String(value[value.index(after: closing)...])
            .trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard !value.isEmpty else { return nil }

    value = value.replacingOccurrences(
        of: #"\s+"#,
        with: " ",
        options: .regularExpression
    )
    if value.count > 52 {
        let boundary = value.index(value.startIndex, offsetBy: 52)
        let prefix = value[..<boundary]
        if let lastSpace = prefix.lastIndex(of: " ") {
            value = String(prefix[..<lastSpace])
        } else {
            value = String(prefix)
        }
        value += "…"
    }
    return value
}

func parseCEDICT(
    _ text: String,
    wanted: Set<String>
) -> (values: [String: [String]], sourceDate: String) {
    var values: [String: [String]] = [:]
    var sourceDate = "unknown"

    for line in text.components(separatedBy: .newlines) {
        if line.hasPrefix("#! date=") {
            sourceDate = String(line.dropFirst("#! date=".count))
            continue
        }
        guard !line.isEmpty, !line.hasPrefix("#") else { continue }
        guard
            let bracket = line.range(of: " ["),
            let definitionsStart = line.range(
                of: "] /",
                range: bracket.upperBound..<line.endIndex
            )
        else {
            continue
        }

        let headwords = line[..<bracket.lowerBound].split(separator: " ")
        guard headwords.count == 2 else { continue }
        let traditional = String(headwords[0])
        let simplified = String(headwords[1])
        let matchedHeadwords = Set([traditional, simplified]).intersection(wanted)
        guard !matchedHeadwords.isEmpty else { continue }

        var definitionsText = String(line[definitionsStart.upperBound...])
        if definitionsText.hasSuffix("/") {
            definitionsText.removeLast()
        }
        let definitions = definitionsText.split(separator: "/")
            .compactMap(cleanedDefinition)
        guard !definitions.isEmpty else { continue }

        for headword in matchedHeadwords {
            var existing = values[headword] ?? []
            for definition in definitions where existing.count < 4 {
                if !existing.contains(where: {
                    $0.caseInsensitiveCompare(definition) == .orderedSame
                }) {
                    existing.append(definition)
                }
            }
            values[headword] = existing
        }
    }
    return (values, sourceDate)
}

do {
    guard CommandLine.arguments.count == 4 else {
        throw GlossaryGenerationError.usage
    }
    let rimePath = CommandLine.arguments[1]
    let cedictPath = CommandLine.arguments[2]
    let outputPath = CommandLine.arguments[3]
    let wanted = try rimeHeadwords(at: rimePath)
    let parsed = parseCEDICT(
        try dictionaryText(at: cedictPath),
        wanted: wanted
    )

    var lines = [
        "# Ni输入法 compact local candidate glossary",
        "# Derived from CC-CEDICT published by MDBG",
        "# Source: https://www.mdbg.net/chinese/dictionary?page=cc-cedict",
        "# License: CC BY-SA 4.0 https://creativecommons.org/licenses/by-sa/4.0/",
        "# Source snapshot: \(parsed.sourceDate)",
        "# Format: simplified-or-traditional-headword<TAB>compact English gloss",
    ]
    for headword in parsed.values.keys.sorted() {
        guard let definitions = parsed.values[headword] else { continue }
        let gloss = definitions.prefix(2).joined(separator: " · ")
        guard !gloss.isEmpty else { continue }
        lines.append("\(headword)\t\(gloss)")
    }
    let output = lines.joined(separator: "\n") + "\n"
    try output.write(
        toFile: outputPath,
        atomically: true,
        encoding: .utf8
    )
    print("Generated \(lines.count - 6) local glosses at \(outputPath)")
} catch {
    FileHandle.standardError.write(
        Data("\(error.localizedDescription)\n".utf8)
    )
    exit(1)
}
