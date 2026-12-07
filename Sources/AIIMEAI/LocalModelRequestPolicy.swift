import Foundation

/// Small models need a short task prompt. Preserve the existing response
/// contract so ranking, syllable checks, and stale-result guards still apply.
public enum LocalModelRequestPolicy {
    /// An explicit grammar guarantees text/metadata precede the translation.
    /// JSON objects (including Swift Dictionary) do not guarantee key order;
    /// schema conversion can otherwise force the model to translate first.
    public static func candidateGrammar(messages: [AIChatMessage]) -> String {
        let budget = AICandidateOutputBudget(messages: messages)
        return #"""
        root ::= "{" ws "\"suggestions\"" ws ":" ws "[" ws candidate ws "]" ws "}" ws
        candidate ::= "{" ws "\"text\"" ws ":" ws text ws "," ws "\"confidence\"" ws ":" ws confidence ws "," ws "\"kind\"" ws ":" ws kind ws "," ws "\"gloss\"" ws ":" ws gloss ws "}"
        text ::= "\"" character{1,80} "\""
        gloss ::= "\"" character{0,\#(budget.maximumGlossCharacters)} "\""
        character ::= [^"\\\x7F\x00-\x1F] | "\\" (["\\/bfnrt] | "u" [0-9a-fA-F]{4})
        confidence ::= "0" ("." [0-9]{1,3})? | "1" ("." "0"{1,3})?
        kind ::= "\"" ("local" | "context" | "entity" | "fuzzy" | "literal") "\""
        ws ::= [ \t\n\r]{0,4}
        """#
    }

    public static func messages(_ messages: [AIChatMessage], purpose: AIChatRequestPurpose, model: String? = nil) -> [AIChatMessage] {
        if purpose == .translation,
           let source = messages.last(where: { $0.role == "user" })?.content,
           messages.first?.content == AIStreamingTranslationGenerator.messages(text: "")[0].content {
            // Small models struggle with the cloud prompt's conditional
            // language detection and may answer a question instead of
            // translating it. Resolve direction in code, not by generation.
            return translationMessages(source: source, model: model)
        }
        guard purpose == .candidate,
              let content = messages.last(where: { $0.role == "user" })?.content,
              let data = content.data(using: .utf8),
              let original = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return messages }
        let keys = ["pinyin", "pinyin_segments", "phrase_hints", "previous_text", "previously_selected",
                    "previously_rejected", "allowed_fuzzy_pairs", "allow_initial_abbreviation"]
        var payload = original.filter { keys.contains($0.key) }
        let locals = original["local_candidates"] as? [String] ?? []
        let context = AICandidateRequestContext(pinyin: original["pinyin"] as? String ?? "", localCandidates: locals)
        // Rime also returns prefix candidates. They are useful for manual
        // segmented entry, but they are invalid whole-composition answers and
        // distract the small model into returning only the first word.
        let segments = context.pinyin.split { $0.isWhitespace || $0 == "'" }
        var wholeWords = Array((segments.count >= 4 ? locals.filter {
            AICandidateRankingPolicy.isPlausible($0, for: context)
        } : locals).prefix(5))
        if segments.count >= 4, let hints = original["phrase_hints"] as? [String: [String]] {
            let split = (segments.count + 1) / 2
            if let first = hints[segments.prefix(split).joined(separator: " ")]?.first,
               let second = hints[segments.dropFirst(split).joined(separator: " ")]?.first,
               !wholeWords.contains(first + second) {
                wholeWords.append(first + second)
            }
        }
        payload["local_candidates"] = wholeWords
        guard let encoded = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let input = String(data: encoded, encoding: .utf8) else { return messages }
        let hasHints = original["phrase_hints"] != nil
        let guidance = hasHints ? "先按整串拼音判断常用搭配，再检查local_candidates。phrase_hints是各段拼音的备选读法，结合前后搭配确定整词。即使列表没有合适整词，也可以生成与拼音一致的自然词组；若首项准确则保留。" : "local_candidates仅是线索，选择正确的词，不拼接多个候选；首项正确时直接确认，不编造替代词。"
        let formatExample = hasHints ? "" : #"例：{"suggestions":[{"text":"萝卜","confidence":0.95,"kind":"local","gloss":"radish"}]}。"#
        return [AIChatMessage(role: "system", content: """
            你是中文拼音输入法。将pinyin完整转成一个自然的简体中文词句，不续写。每个完整音节对应一个汉字，必须覆盖全部pinyin_segments，不能漏掉末尾。\(guidance)例：luo bo→萝卜，san wei kui→散尾葵，hui xi niu→灰犀牛。只输出JSON，suggestions仅一项，依次输出text、confidence、kind、gloss：text是中文结果，confidence是可信度0至1，kind是local/context/entity/fuzzy/literal之一。gloss是text的英文：单词给简短释义，词组或句子完整翻译；保留人名、动作、否定、时间，不续写；不确定时留空，不要重复中文或解释拼音。\(formatExample)不要解释或Markdown。
            """), AIChatMessage(role: "user", content: input)]
    }

    public static func translationMessages(source: String, model: String? = nil) -> [AIChatMessage] {
        let toEnglish = translationTarget(for: source) == "English"
        let instruction = toEnglish
            ? "将用户的中文翻译成英文，只输出英文译文。"
            : "将用户的英文翻译成简体中文，只输出中文译文。"
        // Qwen 3.5 benefits from an explicit source label on Chinese phrases.
        // The same label dropped negation in Qwen 3 regression samples, so
        // keep that model and English input on the validated plain prompt.
        let labelsSource = model == "qwen35-08b-q4" && toEnglish
            && CandidateTranslationPolicy.requiresWholePhrase(source)
        let input = labelsSource ? "待译文本：\n" + source : source
        return [.init(role: "system", content: instruction), .init(role: "user", content: input)]
    }

    public static func translationTarget(for source: String) -> String {
        source.unicodeScalars.contains {
            (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value)
                || (0x20000...0x2FA1F).contains($0.value)
        } ? "English" : "Simplified Chinese"
    }
}
