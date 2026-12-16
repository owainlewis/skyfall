import AVFoundation
import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    /// Use a generated audio clip and the production stream without microphone permission.
    static func transcribe(_ path: String, listening: FakeSpeech? = nil) async throws -> String {
        #if compiler(>=6.2)
            if #available(macOS 26, *) {
                let url = URL(fileURLWithPath: path)
                let file = try AVAudioFile(forReading: url)
                let audio = try await CommandAudio(format: file.processingFormat)
                guard let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else {
                    throw Failure("Cannot allocate the voice test buffer.")
                }
                async let transcript = audio.recognize { listening?.emit?(.partial($0)) }
                while file.framePosition < file.length, listening?.finished != true {
                    try file.read(into: pcm)
                    if SpeechLevel.active(pcm) { listening?.emit?(.sound) }
                    audio.append(pcm)
                    try await Task.sleep(
                        for: .seconds(Double(pcm.frameLength) / file.processingFormat.sampleRate))
                }
                let start = ContinuousClock.now
                if let listening {
                    // Trailing silence keeps the analyzer alive while the actual
                    // controller decides whether to commit on pause.
                    guard
                        let silence = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024),
                        let data = silence.floatChannelData
                    else { throw Failure("Expected floating point audio.") }
                    silence.frameLength = 1024
                    for i in 0..<Int(file.processingFormat.channelCount) {
                        data[i].update(repeating: 0, count: 1024)
                    }
                    while !listening.finished && start.duration(to: .now) < .seconds(4) {
                        audio.append(silence)
                        try await Task.sleep(for: .seconds(1024 / file.processingFormat.sampleRate))
                    }
                    if !listening.finished {
                        audio.finish()
                        throw Failure("No automatic finish after 4 s of silence.")
                    }
                }
                audio.finish()
                let command = try await transcript
                print("Recognized “\(command)” in \(start.duration(to: .now)) after audio ended")
                return command
            }
        #endif
        throw Failure("The generated voice test requires macOS 26 and Xcode 26 command line tools.")
    }

    static func voiceCheck() async throws {
        _ = NSApplication.shared
        let state = Controller()
        let speech = FakeSpeech()
        state.speech = speech
        var dispatched = 0
        var completed = false
        state.perform = { action, target, approval, done in
            guard case .launch(let name) = action, name.lowercased() == "calculator" else {
                throw Failure("Unexpected generated command")
            }
            dispatched += 1
            try Desktop.perform(action, on: target, approval: approval) { error in
                completed = error == nil
                done(error)
            }
        }
        state.voice()
        try await until { state.recording }
        let command = try await transcribe(".build/command.aiff", listening: speech)
        guard case .launch(let app) = try Commands.parse(command), app.lowercased() == "calculator" else {
            throw Failure("Unexpected transcription of the generated command: \(command)")
        }
        speech.emit?(.final(command))
        for _ in 0..<100 {
            if completed, let target = Target.front,
                NSRunningApplication(processIdentifier: target.pid)?.bundleIdentifier
                    == "com.apple.calculator",
                (try? Window.current(target)) != nil
            {
                try check(dispatched == 1)
                print("Automatic voice submission brought the Calculator window to the front")
                return
            }
            try await Task.sleep(for: .milliseconds(50))
        }
        throw Failure("Calculator did not come to the front. " + state.status)
    }
}
