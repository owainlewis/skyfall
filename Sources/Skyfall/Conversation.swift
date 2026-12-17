import AVFoundation

/// Keep a short text history for one foreground app. Never retain images or audio.
struct Conversation {
    private struct Turn: Encodable {
        let request: String
        let outcome: String
    }
    private var turns: [Turn] = []
    private var target: Target?

    var isEmpty: Bool { turns.isEmpty }

    mutating func remember(_ command: String, outcome: String, in app: Target?) {
        if target != app { turns = [] }
        target = app
        turns.append(Turn(request: command, outcome: outcome))
        turns = Array(turns.suffix(4))
    }

    func prompt(_ command: String, in app: Target?) throws -> String {
        struct Request: Encodable {
            let app: String?
            let history: [Turn]
            let currentRequest: String
        }
        let context = Request(app: app?.name, history: target == app ? turns : [], currentRequest: command)
        return String(decoding: try JSONEncoder().encode(context), as: UTF8.self)
    }
}

@MainActor final class VoiceReply: NSObject, AVSpeechSynthesizerDelegate {
    private var synthesizer: AVSpeechSynthesizer?

    // isSpeaking can still be false while a new utterance is starting.
    // Keep the mic gated until that exact synthesizer finishes or is stopped.
    var speaking: Bool { synthesizer != nil }

    nonisolated func speechSynthesizer(_ sender: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance)
    {
        drained(sender)
    }

    nonisolated func speechSynthesizer(_ sender: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance)
    {
        drained(sender)
    }

    nonisolated private func drained(_ sender: AVSpeechSynthesizer) {
        let id = ObjectIdentifier(sender)
        Task { @MainActor [weak self] in
            guard let self, let current = synthesizer, ObjectIdentifier(current) == id else { return }
            try? await Task.sleep(for: .milliseconds(250))
            if synthesizer === current { synthesizer = nil }
        }
    }

    func say(_ text: String) {
        stop()
        let voice = AVSpeechSynthesizer()
        synthesizer = voice
        voice.delegate = self
        voice.speak(AVSpeechUtterance(string: text))
    }

    func stop() {
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil
    }
}
