import Foundation

public enum NiInputLanguage: String, CaseIterable, Codable, Sendable {
    case simplifiedChinese = "zh-Hans"
    case japanese = "ja"
    case korean = "ko"
    case vietnamese = "vi"
}

public struct MultilingualInputCandidate: Equatable, Sendable {
    public let text: String
    public let comment: String

    public init(text: String, comment: String) {
        self.text = text
        self.comment = comment
    }
}

public enum MultilingualInputComposer {
    public static func candidates(
        for rawInput: String,
        language: NiInputLanguage
    ) -> [MultilingualInputCandidate] {
        guard !rawInput.isEmpty else { return [] }
        switch language {
        case .simplifiedChinese:
            return []
        case .japanese:
            return japaneseCandidates(for: rawInput)
        case .korean:
            return deduplicated([
                MultilingualInputCandidate(
                    text: composeKorean(rawInput),
                    comment: "두벌식"
                ),
                MultilingualInputCandidate(
                    text: rawInput,
                    comment: "原始字母"
                ),
            ])
        case .vietnamese:
            return deduplicated([
                MultilingualInputCandidate(
                    text: composeVietnamese(rawInput),
                    comment: "Telex"
                ),
                MultilingualInputCandidate(
                    text: rawInput,
                    comment: "原始字母"
                ),
            ])
        }
    }

    // MARK: - Japanese

    private static func japaneseCandidates(
        for rawInput: String
    ) -> [MultilingualInputCandidate] {
        let key = rawInput.lowercased()
        let hiragana = romajiToHiragana(key)
        var values = japaneseWords[key, default: []].map {
            MultilingualInputCandidate(text: $0, comment: "漢字・かな")
        }
        values.append(
            MultilingualInputCandidate(text: hiragana, comment: "ひらがな")
        )
        values.append(
            MultilingualInputCandidate(
                text: hiraganaToKatakana(hiragana),
                comment: "カタカナ"
            )
        )
        values.append(
            MultilingualInputCandidate(text: rawInput, comment: "ローマ字")
        )
        return deduplicated(values)
    }

    private static func romajiToHiragana(_ input: String) -> String {
        let characters = Array(input)
        var output = ""
        var index = 0
        while index < characters.count {
            let current = characters[index]
            if current == "-" {
                output.append("ー")
                index += 1
                continue
            }
            if current == "'" {
                index += 1
                continue
            }

            if index + 1 < characters.count,
                current == characters[index + 1],
                isJapaneseConsonant(current),
                current != "n"
            {
                output.append("っ")
                index += 1
                continue
            }

            if current == "n" {
                if index + 1 == characters.count {
                    output.append("ん")
                    index += 1
                    continue
                }
                let next = characters[index + 1]
                if next == "'" {
                    output.append("ん")
                    index += 2
                    continue
                }
                if next == "n" {
                    output.append("ん")
                    index += 1
                    continue
                }
                if !isJapaneseVowel(next), next != "y" {
                    output.append("ん")
                    index += 1
                    continue
                }
            }

            var matched = false
            for length in stride(from: min(4, characters.count - index), through: 1, by: -1) {
                let key = String(characters[index..<(index + length)])
                if let kana = japaneseSyllables[key] {
                    output.append(contentsOf: kana)
                    index += length
                    matched = true
                    break
                }
            }
            if !matched {
                output.append(current)
                index += 1
            }
        }
        return output
    }

    private static func isJapaneseVowel(_ character: Character) -> Bool {
        "aeiou".contains(character)
    }

    private static func isJapaneseConsonant(_ character: Character) -> Bool {
        character.isLetter && !isJapaneseVowel(character)
    }

    private static func hiraganaToKatakana(_ input: String) -> String {
        String(input.unicodeScalars.map { scalar -> Character in
            let value = scalar.value
            if (0x3041...0x3096).contains(value),
                let converted = UnicodeScalar(value + 0x60)
            {
                return Character(converted)
            }
            return Character(scalar)
        })
    }

    private static let japaneseSyllables: [String: String] = [
        "a": "あ", "i": "い", "u": "う", "e": "え", "o": "お",
        "ka": "か", "ki": "き", "ku": "く", "ke": "け", "ko": "こ",
        "ga": "が", "gi": "ぎ", "gu": "ぐ", "ge": "げ", "go": "ご",
        "sa": "さ", "shi": "し", "si": "し", "su": "す", "se": "せ", "so": "そ",
        "za": "ざ", "ji": "じ", "zi": "じ", "zu": "ず", "ze": "ぜ", "zo": "ぞ",
        "ta": "た", "chi": "ち", "ti": "ち", "tsu": "つ", "tu": "つ", "te": "て", "to": "と",
        "da": "だ", "di": "ぢ", "du": "づ", "de": "で", "do": "ど",
        "na": "な", "ni": "に", "nu": "ぬ", "ne": "ね", "no": "の",
        "ha": "は", "hi": "ひ", "fu": "ふ", "hu": "ふ", "he": "へ", "ho": "ほ",
        "ba": "ば", "bi": "び", "bu": "ぶ", "be": "べ", "bo": "ぼ",
        "pa": "ぱ", "pi": "ぴ", "pu": "ぷ", "pe": "ぺ", "po": "ぽ",
        "ma": "ま", "mi": "み", "mu": "む", "me": "め", "mo": "も",
        "ya": "や", "yu": "ゆ", "yo": "よ",
        "ra": "ら", "ri": "り", "ru": "る", "re": "れ", "ro": "ろ",
        "wa": "わ", "wi": "うぃ", "we": "うぇ", "wo": "を",
        "kya": "きゃ", "kyu": "きゅ", "kyo": "きょ",
        "gya": "ぎゃ", "gyu": "ぎゅ", "gyo": "ぎょ",
        "sha": "しゃ", "shu": "しゅ", "sho": "しょ",
        "sya": "しゃ", "syu": "しゅ", "syo": "しょ",
        "ja": "じゃ", "ju": "じゅ", "jo": "じょ",
        "jya": "じゃ", "jyu": "じゅ", "jyo": "じょ",
        "cha": "ちゃ", "chu": "ちゅ", "cho": "ちょ",
        "cya": "ちゃ", "cyu": "ちゅ", "cyo": "ちょ",
        "nya": "にゃ", "nyu": "にゅ", "nyo": "にょ",
        "hya": "ひゃ", "hyu": "ひゅ", "hyo": "ひょ",
        "bya": "びゃ", "byu": "びゅ", "byo": "びょ",
        "pya": "ぴゃ", "pyu": "ぴゅ", "pyo": "ぴょ",
        "mya": "みゃ", "myu": "みゅ", "myo": "みょ",
        "rya": "りゃ", "ryu": "りゅ", "ryo": "りょ",
        "fa": "ふぁ", "fi": "ふぃ", "fe": "ふぇ", "fo": "ふぉ",
        "va": "ゔぁ", "vi": "ゔぃ", "vu": "ゔ", "ve": "ゔぇ", "vo": "ゔぉ",
        "she": "しぇ", "je": "じぇ", "che": "ちぇ",
        "tsa": "つぁ", "tsi": "つぃ", "tse": "つぇ", "tso": "つぉ",
        "kwa": "くぁ", "gwa": "ぐぁ", "ye": "いぇ",
        "la": "ぁ", "li": "ぃ", "lu": "ぅ", "le": "ぇ", "lo": "ぉ",
        "xa": "ぁ", "xi": "ぃ", "xu": "ぅ", "xe": "ぇ", "xo": "ぉ",
        "lya": "ゃ", "lyu": "ゅ", "lyo": "ょ",
        "xya": "ゃ", "xyu": "ゅ", "xyo": "ょ",
        "ltsu": "っ", "xtsu": "っ", "ltu": "っ", "xtu": "っ",
    ]

    private static let japaneseWords: [String: [String]] = [
        "nihon": ["日本"], "nippon": ["日本"], "nihongo": ["日本語"],
        "tokyo": ["東京"], "kyoto": ["京都"], "osaka": ["大阪"],
        "watashi": ["私"], "boku": ["僕"], "kare": ["彼"], "kanojo": ["彼女"],
        "sensei": ["先生"], "gakusei": ["学生"], "gakkou": ["学校"], "daigaku": ["大学"],
        "kaisha": ["会社"], "shigoto": ["仕事"], "densha": ["電車"], "kuruma": ["車"],
        "jikan": ["時間"], "kyou": ["今日"], "ashita": ["明日"], "kinou": ["昨日"], "ima": ["今"],
        "ohayou": ["おはよう"], "konnichiwa": ["こんにちは"], "konbanwa": ["こんばんは"],
        "arigatou": ["ありがとう"], "sumimasen": ["すみません"],
        "onegaishimasu": ["お願いします"], "daijoubu": ["大丈夫"], "genki": ["元気"],
        "namae": ["名前"], "tomodachi": ["友達"], "kazoku": ["家族"],
        "taberu": ["食べる"], "nomu": ["飲む"], "miru": ["見る"], "iku": ["行く"],
        "kuru": ["来る"], "kaeru": ["帰る"], "hanasu": ["話す"], "yomu": ["読む"], "kaku": ["書く"],
        "eigo": ["英語"], "chuugoku": ["中国"], "kankoku": ["韓国"], "amerika": ["アメリカ"],
        "neko": ["猫"], "inu": ["犬"], "mizu": ["水"], "gohan": ["ご飯"],
        "hon": ["本"], "hito": ["人"], "kodomo": ["子供"], "ai": ["愛"],
    ]

    // MARK: - Korean

    private struct KoreanState {
        var onset: Character?
        var vowel: Character?
        var coda: Character?
    }

    private enum KoreanKey {
        case consonant(Character)
        case vowel(Character)
    }

    private static func composeKorean(_ input: String) -> String {
        var output = ""
        var state = KoreanState()

        func rendered(_ state: KoreanState) -> String {
            guard let onset = state.onset else { return "" }
            guard let vowel = state.vowel,
                let onsetIndex = koreanOnsets[onset],
                let vowelIndex = koreanVowels[vowel]
            else {
                return String(onset)
            }
            let codaIndex = state.coda.flatMap { koreanCodas[$0] } ?? 0
            let value = 0xAC00 + (onsetIndex * 21 + vowelIndex) * 28 + codaIndex
            return UnicodeScalar(value).map(String.init) ?? String(onset)
        }

        func flush() {
            output += rendered(state)
            state = KoreanState()
        }

        for character in input {
            guard let key = koreanKeyMap[character] ?? koreanKeyMap[Character(String(character).lowercased())] else {
                flush()
                output.append(character)
                continue
            }
            switch key {
            case let .consonant(consonant):
                guard state.onset != nil else {
                    state.onset = consonant
                    continue
                }
                guard state.vowel != nil else {
                    flush()
                    state.onset = consonant
                    continue
                }
                guard let existingCoda = state.coda else {
                    if koreanCodas[consonant] != nil {
                        state.coda = consonant
                    } else {
                        flush()
                        state.onset = consonant
                    }
                    continue
                }
                if let combined = koreanCombinedCodas[String([existingCoda, consonant])] {
                    state.coda = combined
                } else {
                    flush()
                    state.onset = consonant
                }

            case let .vowel(vowel):
                guard state.onset != nil else {
                    state.onset = "ㅇ"
                    state.vowel = vowel
                    continue
                }
                guard let existingVowel = state.vowel else {
                    state.vowel = vowel
                    continue
                }
                guard let coda = state.coda else {
                    if let combined = koreanCombinedVowels[String([existingVowel, vowel])] {
                        state.vowel = combined
                    } else {
                        flush()
                        state.onset = "ㅇ"
                        state.vowel = vowel
                    }
                    continue
                }

                if let split = koreanSplitCodas[coda] {
                    state.coda = split.0
                    flush()
                    state.onset = split.1
                } else {
                    state.coda = nil
                    flush()
                    state.onset = coda
                }
                state.vowel = vowel
            }
        }
        flush()
        return output
    }

    private static let koreanKeyMap: [Character: KoreanKey] = [
        "r": .consonant("ㄱ"), "R": .consonant("ㄲ"), "s": .consonant("ㄴ"),
        "e": .consonant("ㄷ"), "E": .consonant("ㄸ"), "f": .consonant("ㄹ"),
        "a": .consonant("ㅁ"), "q": .consonant("ㅂ"), "Q": .consonant("ㅃ"),
        "t": .consonant("ㅅ"), "T": .consonant("ㅆ"), "d": .consonant("ㅇ"),
        "w": .consonant("ㅈ"), "W": .consonant("ㅉ"), "c": .consonant("ㅊ"),
        "z": .consonant("ㅋ"), "x": .consonant("ㅌ"), "v": .consonant("ㅍ"), "g": .consonant("ㅎ"),
        "k": .vowel("ㅏ"), "o": .vowel("ㅐ"), "O": .vowel("ㅒ"), "i": .vowel("ㅑ"),
        "j": .vowel("ㅓ"), "p": .vowel("ㅔ"), "P": .vowel("ㅖ"), "u": .vowel("ㅕ"),
        "h": .vowel("ㅗ"), "y": .vowel("ㅛ"), "n": .vowel("ㅜ"), "b": .vowel("ㅠ"),
        "m": .vowel("ㅡ"), "l": .vowel("ㅣ"),
    ]

    private static let koreanOnsets: [Character: Int] = Dictionary(
        uniqueKeysWithValues: Array("ㄱㄲㄴㄷㄸㄹㅁㅂㅃㅅㅆㅇㅈㅉㅊㅋㅌㅍㅎ").enumerated().map { ($0.element, $0.offset) }
    )
    private static let koreanVowels: [Character: Int] = Dictionary(
        uniqueKeysWithValues: Array("ㅏㅐㅑㅒㅓㅔㅕㅖㅗㅘㅙㅚㅛㅜㅝㅞㅟㅠㅡㅢㅣ").enumerated().map { ($0.element, $0.offset) }
    )
    private static let koreanCodas: [Character: Int] = Dictionary(
        uniqueKeysWithValues: Array(" ㄱㄲㄳㄴㄵㄶㄷㄹㄺㄻㄼㄽㄾㄿㅀㅁㅂㅄㅅㅆㅇㅈㅊㅋㅌㅍㅎ").enumerated().map { ($0.element, $0.offset) }
    )
    private static let koreanCombinedVowels: [String: Character] = [
        "ㅗㅏ": "ㅘ", "ㅗㅐ": "ㅙ", "ㅗㅣ": "ㅚ",
        "ㅜㅓ": "ㅝ", "ㅜㅔ": "ㅞ", "ㅜㅣ": "ㅟ", "ㅡㅣ": "ㅢ",
    ]
    private static let koreanCombinedCodas: [String: Character] = [
        "ㄱㅅ": "ㄳ", "ㄴㅈ": "ㄵ", "ㄴㅎ": "ㄶ", "ㄹㄱ": "ㄺ",
        "ㄹㅁ": "ㄻ", "ㄹㅂ": "ㄼ", "ㄹㅅ": "ㄽ", "ㄹㅌ": "ㄾ",
        "ㄹㅍ": "ㄿ", "ㄹㅎ": "ㅀ", "ㅂㅅ": "ㅄ",
    ]
    private static let koreanSplitCodas: [Character: (Character, Character)] = [
        "ㄳ": ("ㄱ", "ㅅ"), "ㄵ": ("ㄴ", "ㅈ"), "ㄶ": ("ㄴ", "ㅎ"),
        "ㄺ": ("ㄹ", "ㄱ"), "ㄻ": ("ㄹ", "ㅁ"), "ㄼ": ("ㄹ", "ㅂ"),
        "ㄽ": ("ㄹ", "ㅅ"), "ㄾ": ("ㄹ", "ㅌ"), "ㄿ": ("ㄹ", "ㅍ"),
        "ㅀ": ("ㄹ", "ㅎ"), "ㅄ": ("ㅂ", "ㅅ"),
    ]

    // MARK: - Vietnamese

    private static func composeVietnamese(_ input: String) -> String {
        var output: [Character] = []
        var tone: Character?
        var removeMarks = false

        for original in input {
            let lower = Character(String(original).lowercased())
            if "sfrxj".contains(lower), output.contains(where: isVietnameseVowel) {
                tone = lower
                continue
            }
            if lower == "z", output.contains(where: isVietnameseVowel) {
                tone = nil
                removeMarks = true
                continue
            }
            if lower == "d", output.last.map({ Character(String($0).lowercased()) }) == "d" {
                let uppercase = output.last?.isUppercase == true
                output[output.count - 1] = uppercase ? "Đ" : "đ"
                continue
            }
            if lower == "w", applyVietnameseW(to: &output) {
                continue
            }
            if ["a", "e", "o"].contains(lower),
                let last = output.last,
                Character(String(last).lowercased()) == lower
            {
                let uppercase = last.isUppercase
                let replacement: Character = switch lower {
                case "a": uppercase ? "Â" : "â"
                case "e": uppercase ? "Ê" : "ê"
                default: uppercase ? "Ô" : "ô"
                }
                output[output.count - 1] = replacement
                continue
            }
            output.append(original)
        }

        if removeMarks {
            output = output.map(vietnameseUnmarkedCharacter)
        }
        if let tone, let index = vietnameseToneIndex(in: output) {
            output[index] = vietnameseToneCharacter(output[index], tone: tone)
        }
        return String(output)
    }

    private static func applyVietnameseW(to output: inout [Character]) -> Bool {
        guard !output.isEmpty else { return false }
        if output.count >= 2 {
            let previous = Character(String(output[output.count - 2]).lowercased())
            let last = Character(String(output[output.count - 1]).lowercased())
            if previous == "u", last == "o" {
                output[output.count - 2] = output[output.count - 2].isUppercase ? "Ư" : "ư"
                output[output.count - 1] = output[output.count - 1].isUppercase ? "Ơ" : "ơ"
                return true
            }
        }
        let last = output[output.count - 1]
        let lower = Character(String(last).lowercased())
        let replacement: Character?
        switch lower {
        case "a": replacement = last.isUppercase ? "Ă" : "ă"
        case "o": replacement = last.isUppercase ? "Ơ" : "ơ"
        case "u": replacement = last.isUppercase ? "Ư" : "ư"
        default: replacement = nil
        }
        guard let replacement else { return false }
        output[output.count - 1] = replacement
        return true
    }

    private static func isVietnameseVowel(_ character: Character) -> Bool {
        vietnameseBaseCharacter(character) != nil
    }

    private static func vietnameseToneIndex(in characters: [Character]) -> Int? {
        let vowelIndices = characters.indices.filter {
            isVietnameseVowel(characters[$0])
        }
        guard !vowelIndices.isEmpty else { return nil }

        if let shaped = vowelIndices.last(where: {
            "ăâêôơư".contains(Character(String(characters[$0]).lowercased()))
        }) {
            return shaped
        }
        if vowelIndices.count == 1 { return vowelIndices[0] }

        let lower = characters.map { Character(String($0).lowercased()) }
        if vowelIndices.count == 2 {
            let first = vowelIndices[0]
            let second = vowelIndices[1]
            if first > 0,
                (lower[first - 1] == "q" && lower[first] == "u"
                    || lower[first - 1] == "g" && lower[first] == "i")
            {
                return second
            }
            return first
        }
        return vowelIndices[vowelIndices.count / 2]
    }

    private static func vietnameseBaseCharacter(_ character: Character) -> Character? {
        vietnameseToneBases[Character(String(character).lowercased())]
    }

    private static func vietnameseUnmarkedCharacter(_ character: Character) -> Character {
        let uppercase = character.isUppercase
        guard let base = vietnameseBaseCharacter(character) else {
            return character
        }
        return uppercase
            ? Character(String(base).uppercased())
            : base
    }

    private static func vietnameseToneCharacter(
        _ character: Character,
        tone: Character
    ) -> Character {
        let uppercase = character.isUppercase
        let lower = Character(String(character).lowercased())
        let untoned = vietnameseToneBases[lower] ?? lower
        let key = String([untoned, tone])
        guard let value = vietnameseToneForms[key] else { return character }
        return uppercase ? Character(String(value).uppercased()) : value
    }

    private static let vietnameseToneBases: [Character: Character] = {
        var values: [Character: Character] = [:]
        let groups = [
            "aáàảãạ", "ăắằẳẵặ", "âấầẩẫậ", "eéèẻẽẹ", "êếềểễệ",
            "iíìỉĩị", "oóòỏõọ", "ôốồổỗộ", "ơớờởỡợ", "uúùủũụ",
            "ưứừửữự", "yýỳỷỹỵ",
        ]
        for group in groups {
            let characters = Array(group)
            for character in characters {
                values[character] = characters[0]
            }
        }
        return values
    }()

    private static let vietnameseToneForms: [String: Character] = {
        var values: [String: Character] = [:]
        let groups: [(Character, String)] = [
            ("a", "áàảãạ"), ("ă", "ắằẳẵặ"), ("â", "ấầẩẫậ"),
            ("e", "éèẻẽẹ"), ("ê", "ếềểễệ"), ("i", "íìỉĩị"),
            ("o", "óòỏõọ"), ("ô", "ốồổỗộ"), ("ơ", "ớờởỡợ"),
            ("u", "úùủũụ"), ("ư", "ứừửữự"), ("y", "ýỳỷỹỵ"),
        ]
        let toneKeys = Array("sfrxj")
        for (base, forms) in groups {
            for (index, value) in forms.enumerated() {
                values[String([base, toneKeys[index]])] = value
            }
        }
        return values
    }()

    private static func deduplicated(
        _ candidates: [MultilingualInputCandidate]
    ) -> [MultilingualInputCandidate] {
        var seen = Set<String>()
        return candidates.filter { candidate in
            !candidate.text.isEmpty && seen.insert(candidate.text).inserted
        }
    }
}
