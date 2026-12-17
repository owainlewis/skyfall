import Foundation

/// One spoken decision per visible review. A subsequent review (including on
/// the same visual step) always has its own lifetime and requires new speech.
@MainActor final class VoiceReview {
    enum Kind {
        case input, launch, browser, share
        case visual(Bool)

        var phrase: String {
            switch self {
            case .share: return "share window"
            case .visual: return "approve once"
            default: return "confirm"
            }
        }

        var hint: String {
            if case .visual(true) = self {
                return "Say “approve once”, “approve and continue” to share another image, or “cancel”."
            }
            return "Say “\(phrase)” or “cancel”."
        }
    }

    let kind: Kind
    let operation: UUID
    private var task: Task<Void, Never>?
    private var pause: Task<Void, Never>?
    private var local: SpeechInput?
    private var finishing = false
    private(set) var ready = false

    init(_ kind: Kind, operation: UUID) {
        self.kind = kind
        self.operation = operation
    }

    func stop() {
        ready = false
        task?.cancel()
        pause?.cancel()
        local?.cancel()
        local = nil
    }

    func listen(_ state: Controller, prompt: String) {
        state.live?.beginReview()
        task = Task { [weak self, weak state] in
            guard let self, let state, state.voiceReview === self else { return }
            if state.live != nil || state.speakReplies {
                let summary = prompt.utf8.count <= 145 ? prompt : "Review the request on screen."
                state.speak(summary + " " + kind.hint)
                repeat {
                    try? await Task.sleep(for: .milliseconds(200))
                    guard !Task.isCancelled, state.voiceReview === self else { return }
                } while state.replySpeaking
                // Leave the end of playback out of the input stream.
                try? await Task.sleep(for: .milliseconds(250))
            }
            guard !Task.isCancelled, state.voiceReview === self else { return }
            if let live = state.live {
                while !live.reviewInputCleared {
                    try? await Task.sleep(for: .milliseconds(40))
                    guard !Task.isCancelled, state.voiceReview === self else { return }
                }
                live.reviewReply = { [weak state, weak self] words in
                    guard let self, let state else { return }
                    self.decide(words, in: state)
                }
                ready = true
                live.reporting(false)
                state.reviewListening = true
            } else {
                do {
                    local = state.speech
                    try await state.speech.start { [weak state, weak self] event in
                        guard let self, let state, state.voiceReview === self else { return }
                        switch event {
                        case .ready:
                            self.ready = true
                            state.reviewListening = true
                        case .partial(let text):
                            guard !text.isEmpty else { return }
                            self.scheduleFinish()
                        case .sound: self.scheduleFinish()
                        case .final(let text): self.decide(text, in: state)
                        case .failed(let message): state.cancelReview(message)
                        }
                    }
                } catch {
                    if state.voiceReview === self { state.cancelReview("Couldn’t listen for approval.") }
                }
            }
        }
    }

    private func scheduleFinish() {
        guard !finishing else { return }
        pause?.cancel()
        pause = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(850))
            guard !Task.isCancelled, let self, ready else { return }
            finishing = true
            local?.finish()
        }
    }

    private func decide(_ words: String, in state: Controller) {
        guard ready, state.voiceReview === self, state.operation == operation, state.micOn else { return }
        let reply = BriefRules.normalized(words)
        if reply == "stop" || reply == "mute" {
            state.stop()
            return
        }
        let continuing: Bool
        if case .visual(true) = kind {
            continuing = reply == "approve and continue"
        } else {
            continuing = false
        }
        guard reply == kind.phrase || continuing else {
            state.cancelReview("Cancelled. No action taken.")
            return
        }
        state.endVoiceReview()
        switch kind {
        case .input: state.enter(operation)
        case .launch: state.approveLaunch(operation)
        case .browser: state.approveBrowser(operation)
        case .share: state.share(operation)
        case .visual: state.approve(operation, continuing: continuing)
        }
    }
}
