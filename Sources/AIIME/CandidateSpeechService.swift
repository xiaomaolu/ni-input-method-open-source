@preconcurrency import AVFoundation
import Foundation

/// Keeps pronunciation local to the Mac. Candidate text never leaves the
/// device, and the system-selected compact or enhanced voice is reused.
@MainActor
final class CandidateSpeechService {
    static let shared = CandidateSpeechService()

    private let synthesizer = AVSpeechSynthesizer()

    private init() {}

    func canSpeak(_ text: String) -> Bool {
        voice(for: text) != nil
    }

    @discardableResult
    func speak(_ text: String) -> Bool {
        let value = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, let voice = voice(for: value) else {
            return false
        }
        if synthesizer.isSpeaking {
            synthesizer.stopSpeaking(at: .immediate)
        }
        let utterance = AVSpeechUtterance(string: value)
        utterance.voice = voice
        utterance.rate = AVSpeechUtteranceDefaultSpeechRate
        synthesizer.speak(utterance)
        return true
    }

    private func voice(for text: String) -> AVSpeechSynthesisVoice? {
        let language = Self.containsHanText(text) ? "zh-CN" : "en-US"
        return AVSpeechSynthesisVoice(language: language)
    }

    private static func containsHanText(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            switch scalar.value {
            case 0x3400...0x4DBF,
                 0x4E00...0x9FFF,
                 0xF900...0xFAFF,
                 0x20000...0x2FA1F:
                true
            default:
                false
            }
        }
    }
}
