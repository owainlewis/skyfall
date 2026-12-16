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

@MainActor final class VoiceReply {
    private var synthesizer: AVSpeechSynthesizer?

    var speaking: Bool { synthesizer?.isSpeaking == true }

    func say(_ text: String) {
        stop()
        let voice = AVSpeechSynthesizer()
        synthesizer = voice
        voice.speak(AVSpeechUtterance(string: text))
    }

    func stop() {
        synthesizer?.stopSpeaking(at: .immediate)
        synthesizer = nil
    }
}
