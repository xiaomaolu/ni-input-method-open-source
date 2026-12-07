import AIIMEBridge
import Foundation

guard CommandLine.arguments.count >= 3 else {
    fputs(
        "usage: AIIMERimeSmokeTest SHARED_DATA_DIR USER_DATA_DIR [--schema ID] [--query PINYIN]\n",
        stderr
    )
    exit(2)
}

var schemaIdentifier = "aiime_pinyin"
var hints: String?
var correction: String?
var query: String?
var argumentIndex = 3
while argumentIndex < CommandLine.arguments.count {
    let option = CommandLine.arguments[argumentIndex]
    guard argumentIndex + 1 < CommandLine.arguments.count else {
        fputs("missing value for \(option)\n", stderr)
        exit(2)
    }
    let value = CommandLine.arguments[argumentIndex + 1]
    switch option {
    case "--schema":
        schemaIdentifier = value
    case "--phrase-hints": hints = value
    case "--correction": correction = value
    case "--query":
        query = value
    default:
        fputs("unknown option: \(option)\n", stderr)
        exit(2)
    }
    argumentIndex += 2
}

let session = AIIMERimeSession(
    sharedDataPath: CommandLine.arguments[1],
    userDataPath: CommandLine.arguments[2],
    schemaIdentifier: schemaIdentifier
)
guard session.ready else {
    fputs("Rime initialization failed: \(session.errorMessage)\n", stderr)
    exit(1)
}

@MainActor
func candidates(for pinyin: String) -> [String] {
    session.clear()
    var queryCandidates: [String] = []
    for scalar in pinyin.unicodeScalars {
        queryCandidates = session.processKey(
            Int(scalar.value),
            modifiers: 0
        ).candidates
    }
    return queryCandidates
}

if let hints {
    let original = candidates(for: "nihao")
    let result = session.phraseHints(for: hints)
    guard !original.isEmpty, session.rawInput == "nihao",
          session.selectVisibleCandidate(at: 0).commitText == original.first else { exit(1) }
    print(String(decoding: try JSONEncoder().encode(result), as: UTF8.self))
    exit(0)
}

if let correction {
    let native = candidates(for: correction)
    print("\(native.first ?? "")\t\(session.wordSuggestion)")
    exit(0)
}

if let query {
    let queryCandidates = candidates(for: query)
    print(queryCandidates.enumerated().map { "\($0 + 1)\t\($1)" }.joined(separator: "\n"))
    exit(0)
}

var candidates: [String] = []
for scalar in "nihao".unicodeScalars {
    let result = session.processKey(Int(scalar.value), modifiers: 0)
    candidates = result.candidates
}

guard candidates.contains("你好") else {
    fputs("Expected candidate 你好, got \(candidates)\n", stderr)
    exit(1)
}

let committedText = session.processKey(32, modifiers: 0).commitText
guard committedText == "\u{4f60}\u{597d}" else {
    fputs("Expected 你好, got \(committedText ?? "<nothing>")\n", stderr)
    exit(1)
}

session.setCandidatePageSize(3)
var firstPage: [String] = []
for scalar in "shi".unicodeScalars {
    firstPage = session.processKey(
        Int(scalar.value),
        modifiers: 0
    ).candidates
}
guard firstPage.count == 3 else {
    fputs("Expected a 3-item candidate page, got \(firstPage)\n", stderr)
    exit(1)
}

let secondPage = session.changeCandidatePageBackward(false)
guard
    secondPage.handled,
    secondPage.candidates.count == 3,
    secondPage.candidates.first != firstPage.first
else {
    fputs("Candidate paging diagnostic failed\n", stderr)
    exit(1)
}

let highlighted = session.moveCandidateHighlight(1)
guard highlighted.highlightedCandidateIndex == 1 else {
    fputs("Candidate highlight diagnostic failed\n", stderr)
    exit(1)
}

let selected = session.selectHighlightedCandidate()
guard selected.handled, selected.commitText?.isEmpty == false else {
    fputs("Candidate selection diagnostic failed\n", stderr)
    exit(1)
}

let expectedSecondSegmentPage = candidates(for: "hao")
session.clear()
session.setCandidatePageSize(3)
var multiSegmentPage: AIIMERimeResult?
for scalar in "nihao".unicodeScalars {
    multiSegmentPage = session.processKey(Int(scalar.value), modifiers: 0)
}
var secondSegmentResult: AIIMERimeResult?
var didAdvanceMultiSegmentPage = false
for _ in 0..<40 {
    guard let page = multiSegmentPage else { break }
    if didAdvanceMultiSegmentPage,
        let index = page.candidates.firstIndex(where: { $0.count == 1 })
    {
        secondSegmentResult = session.selectVisibleCandidate(at: index)
        break
    }
    let nextPage = session.changeCandidatePageBackward(false)
    guard nextPage.handled, nextPage.candidates != page.candidates else { break }
    multiSegmentPage = nextPage
    didAdvanceMultiSegmentPage = true
}
guard
    let secondSegmentResult,
    secondSegmentResult.handled,
    secondSegmentResult.commitText?.isEmpty != false,
    secondSegmentResult.candidates == expectedSecondSegmentPage
else {
    fputs(
        "A new pinyin segment inherited the previous candidate page: "
            + "expected \(expectedSecondSegmentPage), got "
            + "\(secondSegmentResult?.candidates ?? [])\n",
        stderr
    )
    exit(1)
}

session.clear()
session.setCandidatePageSize(9)
var incompleteWhyCandidates: [String] = []
for scalar in "weishenm".unicodeScalars {
    incompleteWhyCandidates = session.processKey(
        Int(scalar.value),
        modifiers: 0
    ).candidates
}
guard incompleteWhyCandidates.first == "为什么" else {
    fputs(
        "Incomplete phrase ranking diagnostic failed: \(incompleteWhyCandidates)\n",
        stderr
    )
    exit(1)
}

session.clear()
var properNounCandidates: [String] = []
for scalar in "fudimo".unicodeScalars {
    properNounCandidates = session.processKey(
        Int(scalar.value),
        modifiers: 0
    ).candidates
}
guard properNounCandidates.first == "伏地魔" else {
    fputs(
        "Core phrase ranking diagnostic failed: \(properNounCandidates)\n",
        stderr
    )
    exit(1)
}

session.clear()
var fuzzyCandidates: [String] = []
for scalar in "zongguo".unicodeScalars {
    fuzzyCandidates = session.processKey(
        Int(scalar.value),
        modifiers: 0
    ).candidates
}
guard fuzzyCandidates.first == "中国" else {
    fputs(
        "Fuzzy pinyin diagnostic failed: \(fuzzyCandidates)\n",
        stderr
    )
    exit(1)
}

let initialAbbreviationCandidates = candidates(for: "xz")
guard initialAbbreviationCandidates.first == "现在" else {
    fputs(
        "Initial abbreviation diagnostic failed: \(initialAbbreviationCandidates)\n",
        stderr
    )
    exit(1)
}

guard session.selectSchemaIdentifier("aiime_pinyin_precise") else {
    fputs("Unable to select precise pinyin schema\n", stderr)
    exit(1)
}
let preciseFuzzyCandidates = candidates(for: "zongguo")
guard preciseFuzzyCandidates.first != "中国" else {
    fputs("Precise pinyin unexpectedly accepted zongguo as 中国\n", stderr)
    exit(1)
}
let preciseAbbreviationCandidates = candidates(for: "xz")
guard !preciseAbbreviationCandidates.contains("现在") else {
    fputs("Precise pinyin unexpectedly accepted xz as 现在\n", stderr)
    exit(1)
}
guard !candidates(for: "zhnog").contains("中") else {
    fputs("Precise pinyin unexpectedly accepted a transposition\n", stderr)
    exit(1)
}

guard session.selectSchemaIdentifier("aiime_pinyin_broad") else {
    fputs("Unable to select broad fuzzy pinyin schema\n", stderr)
    exit(1)
}
let broadFuzzyCandidates = candidates(for: "lengli")
guard broadFuzzyCandidates.contains("能力") else {
    fputs(
        "Broad fuzzy pinyin diagnostic failed: \(broadFuzzyCandidates)\n",
        stderr
    )
    exit(1)
}
let broadAbbreviationCandidates = candidates(for: "xz")
guard broadAbbreviationCandidates.first == "现在" else {
    fputs(
        "Broad initial abbreviation diagnostic failed: \(broadAbbreviationCandidates)\n",
        stderr
    )
    exit(1)
}
guard candidates(for: "zhnog").first == "中" else {
    fputs("Broad pinyin transposition diagnostic failed\n", stderr)
    exit(1)
}

// Double-pinyin must preserve physical keys for editing and use Rime's
// segmentation when only the first character of a phrase is selected.
for (schema, helloKeys, haoKeys) in [
    ("aiime_double_pinyin_flypy", "nihc", "hc"),
    ("aiime_double_pinyin_ziranma", "nihk", "hk"),
    ("aiime_double_pinyin_flypy_mixed", "nihc", "hc"),
    ("aiime_double_pinyin_ziranma_mixed", "nihk", "hk"),
] {
    guard session.selectSchemaIdentifier(schema) else {
        fputs("Unable to select \(schema)\n", stderr)
        exit(1)
    }
    for (keys, expected, expectedPreedit) in [
        (helloKeys, "你好", "ni hao"),
        ("vsgo", "中国", "zhong guo"),
        ("aa", "啊", "a"),
        ("an", "按", "an"),
        ("nv", "女", "nü"),
        ("ui", "是", "shi"),
    ] {
        session.clear()
        var result: AIIMERimeResult?
        for scalar in keys.unicodeScalars {
            result = session.processKey(Int(scalar.value), modifiers: 0)
        }
        guard let result, let expectedIndex = result.candidates.firstIndex(of: expected),
              result.preedit == expectedPreedit, session.rawInput == keys else {
            fputs("\(schema) \(keys): candidates=\(result?.candidates ?? []), preedit=\(result?.preedit ?? "nil")\n", stderr)
            exit(1)
        }
        let commit = session.selectVisibleCandidate(at: expectedIndex)
        guard commit.commitText == expected, session.rawInput.isEmpty else {
            fputs("Double-pinyin commit failed for \(keys)\n", stderr)
            exit(1)
        }
    }
    if schema.hasSuffix("_mixed") {
        let doubleHello = helloKeys
        for (keys, expected, preedit) in [
            ("nihao", "你好", "ni hao"),
            ("shanghai", "上海", "shang hai"),
            ("nihaovsgo", "你好中国", "ni hao zhong guo"),
            (doubleHello + "shijie", "你好世界", "ni hao shi jie"),
        ] {
            session.clear()
            var result: AIIMERimeResult?
            for scalar in keys.unicodeScalars {
                result = session.processKey(Int(scalar.value), modifiers: 0)
            }
            guard let result, let index = result.candidates.firstIndex(of: expected),
                  result.preedit == preedit, session.rawInput == keys,
                  session.selectVisibleCandidate(at: index).commitText == expected else {
                fputs("Mixed pinyin failed \(schema) \(keys): \(result?.candidates ?? []) preedit=\(result?.preedit ?? "nil")\n", stderr)
                exit(1)
            }
        }
        let expectedFullRemainder = candidates(for: "hao")
        let fullPhrase = candidates(for: "nihao")
        guard let firstCharacter = fullPhrase.firstIndex(of: "你"),
              session.selectVisibleCandidate(at: firstCharacter).candidates == expectedFullRemainder,
              session.selectVisibleCandidate(at: 0).commitText == "你好" else {
            fputs("Mixed pinyin full-spelling partial selection failed for \(schema)\n", stderr)
            exit(1)
        }
    }
    _ = candidates(for: helloKeys)
    let backspace = session.processKey(0xff08, modifiers: 0)
    guard session.rawInput == "nih", backspace.candidates.contains("你好") else {
        fputs("Double-pinyin backspace / incomplete syllable failed\n", stderr)
        exit(1)
    }
    let restored = session.processKey(Int(haoKeys.unicodeScalars.last!.value), modifiers: 0)
    guard restored.candidates.first == "你好", session.rawInput == helloKeys else {
        fputs("Double-pinyin retyping failed\n", stderr)
        exit(1)
    }
    let expectedRemainder = candidates(for: haoKeys)
    let wholePhrase = candidates(for: helloKeys)
    guard let firstCharacter = wholePhrase.firstIndex(of: "你") else {
        fputs("Double-pinyin first-character candidate unavailable\n", stderr)
        exit(1)
    }
    let remainder = session.selectVisibleCandidate(at: firstCharacter)
    guard remainder.commitText?.isEmpty != false,
          remainder.candidates == expectedRemainder,
          session.selectVisibleCandidate(at: 0).commitText == "你好" else {
        fputs("Double-pinyin partial selection failed for \(schema)\n", stderr)
        exit(1)
    }
}
print("Double-pinyin: both layouts, preedit, commit, backspace and partial selection passed")

for fuzzy in ["precise", "balanced", "broad"] {
    for abbreviation in [false, true] {
        for typo in [false, true] {
            let legacy = abbreviation == (fuzzy != "precise") && typo == (fuzzy != "precise")
            let schema = legacy
                ? (fuzzy == "balanced" ? "aiime_pinyin" : "aiime_pinyin_\(fuzzy)")
                : "aiime_pinyin_\(fuzzy)_a\(abbreviation ? 1 : 0)_t\(typo ? 1 : 0)"
            guard session.selectSchemaIdentifier(schema), candidates(for: "nihao").contains("你好"),
                  candidates(for: "nh").contains("你好") == abbreviation,
                  candidates(for: "zongguo").contains("中国") == (fuzzy != "precise"),
                  candidates(for: "zhnog").contains("中") == typo,
                  (candidates(for: "cuebiezi").first == "错别字") == typo else {
                fputs("Independent pinyin controls failed for \(schema)\n", stderr)
                exit(1)
            }
        }
    }
}
print("Full pinyin: all 12 fuzzy/abbreviation/typo combinations passed")

for schema in ["aiime_pinyin", "aiime_pinyin_precise_a0_t1", "aiime_pinyin_balanced_a1_t0", "aiime_double_pinyin_flypy"] {
    guard session.selectSchemaIdentifier(schema) else { exit(1) }
    let enabled = schema == "aiime_pinyin" || schema.hasSuffix("_t1")
    for (raw, word) in [("tushugun", "图书馆"), ("zixxingche", "自行车"), ("jisusnji", "计算机"),
                        ("tushuguan", ""), ("zixingche", ""), ("jisuanji", ""), ("gongyuan", "")] {
        let native = candidates(for: raw)
        let result = session.wordSuggestion
        guard result == (enabled ? word : ""), session.rawInput == raw else {
            fputs("Word correction failed for \(schema) / \(raw): \(result), native \(native)\n", stderr)
            exit(1)
        }
    }
}

guard session.selectSchemaIdentifier("aiime_pinyin") else {
    fputs("Unable to restore balanced pinyin schema\n", stderr)
    exit(1)
}

let regressionURL = URL(
    fileURLWithPath: CommandLine.arguments[1],
    isDirectory: true
).appendingPathComponent("candidate_regression.tsv")
let regressionText: String
do {
    regressionText = try String(contentsOf: regressionURL, encoding: .utf8)
} catch {
    fputs("Unable to load candidate regression corpus: \(error)\n", stderr)
    exit(1)
}

var regressionCount = 0
var regressionFailures: [String] = []
for rawLine in regressionText.split(whereSeparator: \.isNewline) {
    let line = String(rawLine)
    if line.isEmpty || line.hasPrefix("#") { continue }
    let fields = line.split(separator: "\t", omittingEmptySubsequences: false)
    guard fields.count == 3, let maximumRank = Int(fields[2]) else {
        regressionFailures.append("invalid row: \(line)")
        continue
    }
    let pinyin = String(fields[0])
    let expected = String(fields[1])
    let values = candidates(for: pinyin)
    regressionCount += 1
    guard
        let actualIndex = values.firstIndex(of: expected),
        actualIndex < maximumRank
    else {
        regressionFailures.append(
            "\(pinyin) expected \(expected) in top \(maximumRank), got \(values)"
        )
        continue
    }
}
guard regressionFailures.isEmpty else {
    fputs(
        "Candidate regression failures (\(regressionFailures.count)):\n" +
            regressionFailures.joined(separator: "\n") + "\n",
        stderr
    )
    exit(1)
}

struct CuratedLexiconRow: Hashable {
    let word: String
    let code: String
}

func dictionaryRows(at url: URL) throws -> [(CuratedLexiconRow, Int)] {
    let text = try String(contentsOf: url, encoding: .utf8)
    var reachedBody = false
    var rows: [(CuratedLexiconRow, Int)] = []
    for rawLine in text.split(whereSeparator: \.isNewline) {
        let line = String(rawLine)
        if line == "..." {
            reachedBody = true
            continue
        }
        guard reachedBody, !line.isEmpty, !line.hasPrefix("#") else {
            continue
        }
        let fields = line.split(
            separator: "\t",
            omittingEmptySubsequences: false
        )
        guard fields.count == 3, let weight = Int(fields[2]) else {
            throw NSError(
                domain: "AIIMERimeSmokeTest.CuratedLexicon",
                code: 1,
                userInfo: [NSLocalizedDescriptionKey: "invalid row: \(line)"]
            )
        }
        rows.append((
            CuratedLexiconRow(
                word: String(fields[0]),
                code: String(fields[1])
            ),
            weight
        ))
    }
    return rows
}

let resourceURL = URL(
    fileURLWithPath: CommandLine.arguments[1],
    isDirectory: true
)
let supplementURL = resourceURL.appendingPathComponent(
    "ni_supplement.dict.yaml"
)
let supplementNoticeURL = resourceURL.appendingPathComponent(
    "NOTICE.curated-supplement.md"
)
do {
    let supplementRows = try dictionaryRows(at: supplementURL)
    guard supplementRows.count >= 150 else {
        throw NSError(
            domain: "AIIMERimeSmokeTest.CuratedLexicon",
            code: 2,
            userInfo: [
                NSLocalizedDescriptionKey:
                    "expected at least 150 supplement entries, got \(supplementRows.count)",
            ]
        )
    }

    var seen = Set<CuratedLexiconRow>()
    let validCodeCharacters = CharacterSet.lowercaseLetters.union(
        .whitespaces
    )
    for (row, weight) in supplementRows {
        guard
            !row.word.isEmpty,
            !row.code.isEmpty,
            row.code == row.code.lowercased(),
            row.code.unicodeScalars.allSatisfy(
                validCodeCharacters.contains
            ),
            !row.code.contains("  "),
            row.code.first != " ",
            row.code.last != " ",
            (180_000 ... 700_000).contains(weight),
            seen.insert(row).inserted
        else {
            throw NSError(
                domain: "AIIMERimeSmokeTest.CuratedLexicon",
                code: 3,
                userInfo: [
                    NSLocalizedDescriptionKey:
                        "invalid or duplicate supplement entry: \(row.word) / \(row.code)",
                ]
            )
        }
    }

    var existingRows = Set<CuratedLexiconRow>()
    for filename in [
        "ni_core.dict.yaml",
        "ni_modern.dict.yaml",
        "pinyin_simp.dict.yaml",
    ] {
        let rows = try dictionaryRows(
            at: resourceURL.appendingPathComponent(filename)
        )
        existingRows.formUnion(rows.map(\.0))
    }
    let crossLayerDuplicates = seen.intersection(existingRows)
    guard crossLayerDuplicates.isEmpty else {
        let values = crossLayerDuplicates
            .map { "\($0.word)/\($0.code)" }
            .sorted()
            .joined(separator: ", ")
        throw NSError(
            domain: "AIIMERimeSmokeTest.CuratedLexicon",
            code: 4,
            userInfo: [
                NSLocalizedDescriptionKey:
                    "supplement duplicates existing dictionaries: \(values)",
            ]
        )
    }

    let notice = try String(
        contentsOf: supplementNoticeURL,
        encoding: .utf8
    )
    guard
        notice.contains("https://nlp.ccnu.edu.cn/news/148"),
        notice.contains("运行时 AI 不会直接编辑")
    else {
        throw NSError(
            domain: "AIIMERimeSmokeTest.CuratedLexicon",
            code: 5,
            userInfo: [
                NSLocalizedDescriptionKey:
                    "supplement provenance or runtime policy is missing",
            ]
        )
    }
    print("Curated supplement: \(supplementRows.count) validated entries")
} catch {
    fputs("Curated supplement validation failed: \(error)\n", stderr)
    exit(1)
}

session.clear()
var emojiCandidates: [String] = []
for scalar in "xiaolian".unicodeScalars {
    emojiCandidates = session.processKey(
        Int(scalar.value),
        modifiers: 0
    ).candidates
}
guard emojiCandidates.contains(where: { $0.contains("😀") || $0.contains("😊") }) else {
    fputs("Emoji matching diagnostic failed: \(emojiCandidates)\n", stderr)
    exit(1)
}

session.clear()
let halfShapePunctuation = session.processKey(0x5c, modifiers: 0)
guard halfShapePunctuation.commitText == "、" else {
    let value = halfShapePunctuation.commitText ?? "<nothing>"
    fputs(
        "Half-shape punctuation diagnostic failed: \(value)\n",
        stderr
    )
    exit(1)
}

session.clear()
let halfShapeAtSign = session.processKey(0x40, modifiers: 0)
guard
    halfShapeAtSign.commitText == "@",
    halfShapeAtSign.preedit.isEmpty,
    halfShapeAtSign.candidates.isEmpty
else {
    let value = halfShapeAtSign.commitText ?? "<nothing>"
    fputs(
        "Half-shape @ should commit directly without candidates: \(value), "
            + "candidates=\(halfShapeAtSign.candidates)\n",
        stderr
    )
    exit(1)
}

let shapeToggle = session.processKey(0x20, modifiers: 1)
let fullShapePunctuation = session.processKey(0x5c, modifiers: 0)
guard
    shapeToggle.handled,
    fullShapePunctuation.commitText == "＼"
else {
    let value = fullShapePunctuation.commitText ?? "<nothing>"
    fputs(
        "Full-shape punctuation diagnostic failed: \(value)\n",
        stderr
    )
    exit(1)
}

let userDictionaryURL = URL(
    fileURLWithPath: CommandLine.arguments[2],
    isDirectory: true
).appendingPathComponent("pinyin_simp.userdb", isDirectory: true)
guard FileManager.default.fileExists(atPath: userDictionaryURL.path) else {
    fputs("Rime user dictionary was not created\n", stderr)
    exit(1)
}

print("Rime \(session.version): nihao -> \(committedText!)")
print("Candidate paging: 3 items per page, selection -> \(selected.commitText!)")
print("Candidate page reset: every new pinyin segment starts on page 1")
print("Incomplete phrase ranking: weishenm -> \(incompleteWhyCandidates[0])")
print("Core phrase ranking: fudimo -> \(properNounCandidates[0])")
print("Fuzzy pinyin: zongguo -> \(fuzzyCandidates[0])")
print("Initial abbreviation: xz -> \(initialAbbreviationCandidates[0])")
print("Pinyin modes: precise / balanced / broad ready")
print("Candidate regression: \(regressionCount) cases passed")
let matchedEmoji = emojiCandidates.first {
    $0.contains("😀") || $0.contains("😊")
}!
print("Emoji matching: xiaolian -> \(matchedEmoji)")
print("Punctuation: half 、 / full ＼")
print("User dictionary: \(userDictionaryURL.lastPathComponent) ready")
