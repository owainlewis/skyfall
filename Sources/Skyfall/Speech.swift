import AVFoundation
import Speech

enum SpeechEvent {
    case ready
    case sound
    case partial(String)
    case final(String)
    case failed(String)
}

// Input taps and generated fixtures provide noninterleaved float PCM.
// A little energy defers an endpoint. Audio alone can never trigger a command.
enum SpeechLevel {
    static func active(_ pcm: AVAudioPCMBuffer) -> Bool {
        guard let channel = pcm.floatChannelData?[0], pcm.frameLength > 0 else { return false }
        var energy: Float = 0
        for i in 0..<Int(pcm.frameLength) { energy += channel[i] * channel[i] }
        return energy > Float(pcm.frameLength) * 0.0001
    }
}

@MainActor protocol SpeechInput: AnyObject {
    func start(_ emit: @escaping (SpeechEvent) -> Void) async throws
    func finish()
    func cancel()
}

@MainActor final class Dictation: SpeechInput {
    private let engine = AVAudioEngine()
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var tapped = false

    func start(_ emit: @escaping (SpeechEvent) -> Void) async throws {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "en-US")),
            recognizer.supportsOnDeviceRecognition, recognizer.isAvailable
        else {
            throw Failure(
                "On-device US English speech unavailable. Enable English dictation or type instead.")
        }
        let auth = await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { continuation.resume(returning: $0) }
        }
        try Task.checkCancellation()
        guard auth == .authorized else {
            throw Failure("Allow Speech Recognition in System Settings → Privacy & Security or type instead.")
        }
        let granted = await AVCaptureDevice.requestAccess(for: .audio)
        try Task.checkCancellation()
        guard granted else {
            throw Failure("Allow Microphone in System Settings → Privacy & Security or type instead.")
        }
        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        guard format.channelCount > 0, format.sampleRate > 0 else {
            throw Failure("No microphone available.")
        }
        let request = SFSpeechAudioBufferRecognitionRequest()
        self.request = request
        request.requiresOnDeviceRecognition = true
        request.shouldReportPartialResults = true
        request.addsPunctuation = false
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            if SpeechLevel.active(buffer) { DispatchQueue.main.async { emit(.sound) } }
            request.append(buffer)
        }
        tapped = true
        engine.prepare()
        try engine.start()
        task = recognizer.recognitionTask(with: request) { result, error in
            let text = result?.bestTranscription.formattedString ?? ""
            let final = result?.isFinal == true
            DispatchQueue.main.async {
                if final {
                    emit(.final(text))
                } else if error != nil {
                    emit(.failed("Speech ended without a final result. Try again or type."))
                } else {
                    emit(.partial(text))
                }
            }
        }
        emit(.ready)
    }

    func finish() {
        if tapped {
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            tapped = false
            request?.endAudio()
        }
    }

    func cancel() {
        finish()
        task?.cancel()
        task = nil
        request = nil
    }
}
