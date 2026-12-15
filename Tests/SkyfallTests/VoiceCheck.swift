import AVFoundation

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    /// Use a generated audio clip and the production stream without microphone permission.
    static func voiceCheck() async throws {
        #if compiler(>=6.2)
            if #available(macOS 26, *) {
                let url = URL(fileURLWithPath: ".build/command.aiff")
                let file = try AVAudioFile(forReading: url)
                let audio = try await CommandAudio(format: file.processingFormat)
                guard let pcm = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 1024) else {
                    throw Failure("Cannot allocate the voice test buffer.")
                }
                async let transcript = audio.recognize { _ in }
                while file.framePosition < file.length {
                    try file.read(into: pcm)
                    audio.append(pcm)
                    try await Task.sleep(
                        for: .seconds(Double(pcm.frameLength) / file.processingFormat.sampleRate))
                }
                let start = ContinuousClock.now
                audio.finish()
                let command = try await transcript
                guard case .launch(let app) = try Commands.parse(command), app.lowercased() == "calculator"
                else {
                    throw Failure("Unexpected transcription of the generated command: \(command)")
                }
                print(
                    "Recognized “\(command)” and parsed launch action in \(start.duration(to: .now)) after audio ended"
                )
                try await smoke(command: command)
                return
            }
        #endif
        throw Failure("The generated voice test requires macOS 26 and Xcode 26 command line tools.")
    }
}
