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

    public static func messages(_ messages: [AIChatMessage], purpose: AIChatRequestPurpose) -> [AIChatMessage] {
        if purpose == .translation,
           let source = messages.last(where: { $0.role == "user" })?.content,
           messages.first?.content == AIStreamingTranslationGenerator.messages(text: "")[0].content {
            // Small models struggle with the cloud prompt's conditional
            // language detection and may answer a question instead of
            // translating it. Resolve direction in code, not by generation.
            let instruction = translationTarget(for: source) == "English"
                ? "将用户的中文翻译成英文，只输出英文译文。"
                : "将用户的英文翻译成简体中文，只输出中文译文。"
            return [.init(role: "system", content: instruction),
                    .init(role: "user", content: source)]
        }
        guard purpose == .candidate,
              let content = messages.last(where: { $0.role == "user" })?.content,
              let data = content.data(using: .utf8),
              let original = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        else { return messages }
        let keys = ["pinyin", "pinyin_segments", "previous_text", "previously_selected",
                    "previously_rejected", "allowed_fuzzy_pairs", "allow_initial_abbreviation"]
        var payload = original.filter { keys.contains($0.key) }
        let locals = original["local_candidates"] as? [String] ?? []
        let context = AICandidateRequestContext(pinyin: original["pinyin"] as? String ?? "", localCandidates: locals)
        // Rime also returns prefix candidates. They are useful for manual
        // segmented entry, but they are invalid whole-composition answers and
        // distract the small model into returning only the first word.
        let isSentence = context.pinyin.split { $0.isWhitespace || $0 == "'" }.count >= 5
        payload["local_candidates"] = Array((isSentence ? locals.filter {
            AICandidateRankingPolicy.isPlausible($0, for: context)
        } : locals).prefix(5))
        guard let encoded = try? JSONSerialization.data(withJSONObject: payload, options: [.sortedKeys]),
              let input = String(data: encoded, encoding: .utf8) else { return messages }
        return [AIChatMessage(role: "system", content: """
            你是中文拼音输入法。将pinyin完整转成一个自然的简体中文词句，不续写。每个完整音节对应一个汉字，必须覆盖全部pinyin_segments，不能漏掉末尾。local_candidates仅是线索，选择正确的词，不拼接多个候选；首项正确时直接确认，不编造替代词。例：luo bo→萝卜，san wei kui→散尾葵，hui xi niu→灰犀牛。只输出JSON，suggestions仅一项，依次输出text、confidence、kind、gloss：text是中文结果，confidence是可信度0至1，kind是local/context/entity/fuzzy/literal之一。gloss是text的英文：单词给简短释义，词组或句子完整翻译；保留人名、动作、否定、时间，不续写；不确定时留空，不要重复中文或解释拼音。例：{"suggestions":[{"text":"萝卜","confidence":0.95,"kind":"local","gloss":"radish"}]}。不要解释或Markdown。
            """), AIChatMessage(role: "user", content: input)]
    }

    public static func translationTarget(for source: String) -> String {
        source.unicodeScalars.contains {
            (0x3400...0x4DBF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value)
                || (0x20000...0x2FA1F).contains($0.value)
        } ? "English" : "Simplified Chinese"
    }
}
