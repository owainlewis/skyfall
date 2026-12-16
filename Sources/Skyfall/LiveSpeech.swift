import AVFoundation
import Speech

@MainActor func systemSpeech() -> SpeechInput {
    #if compiler(>=6.2)
        if #available(macOS 26, *), SpeechTranscriber.isAvailable { return LiveSpeech() }
    #endif
    return Dictation()
}

#if compiler(>=6.2)
    /// Feed the analyzer the same way for live audio and for the recorded-command check.
    @available(macOS 26, *)
    final class CommandAudio {
        private let converter: AVAudioConverter
        private let input: AsyncThrowingStream<AnalyzerInput, Error>.Continuation
        private let stream: AsyncThrowingStream<AnalyzerInput, Error>
        private let transcriber: SpeechTranscriber
        private let analyzer: SpeechAnalyzer

        init(format: AVAudioFormat) async throws {
            let locale = Locale(identifier: "en_US")
            guard await SpeechTranscriber.installedLocales.contains(locale) else {
                throw Failure("Install English (US) in Keyboard → Dictation languages or type a command.")
            }
            if !(await AssetInventory.reservedLocales.contains(locale)) {
                _ = try await AssetInventory.reserve(locale: locale)
            }
            let module = SpeechTranscriber(
                locale: locale, transcriptionOptions: [],
                reportingOptions: [.volatileResults, .fastResults], attributeOptions: [])
            guard let output = await SpeechAnalyzer.bestAvailableAudioFormat(compatibleWith: [module]),
                let converter = AVAudioConverter(from: format, to: output)
            else {
                throw Failure("Unsupported microphone format.")
            }
            self.converter = converter
            converter.primeMethod = .none
            (stream, input) = AsyncThrowingStream.makeStream(of: AnalyzerInput.self)
            transcriber = module
            analyzer = SpeechAnalyzer(modules: [module])
        }

        // The tap's buffer belongs to the audio engine. Only enqueue owned PCM.
        func append(_ source: AVAudioPCMBuffer) {
            let output = converter.outputFormat
            let count = ceil(Double(source.frameLength) * output.sampleRate / source.format.sampleRate)
            guard let buffer = AVAudioPCMBuffer(pcmFormat: output, frameCapacity: AVAudioFrameCount(count))
            else {
                input.finish(throwing: Failure("Unable to allocate microphone audio."))
                return
            }
            var sent = false
            let status = converter.convert(to: buffer, error: nil) { _, result in
                result.pointee = sent ? .noDataNow : .haveData
                defer { sent = true }
                return sent ? nil : source
            }
            if status == .error {
                input.finish(throwing: Failure("Microphone conversion failed."))
            } else if buffer.frameLength > 0 {
                input.yield(AnalyzerInput(buffer: buffer))
            }
        }

        func finish() { input.finish() }

        func recognize(partial: @escaping @MainActor (String) -> Void) async throws -> String {
            try await withTaskCancellationHandler {
                async let words = collect(partial)
                if let end = try await analyzer.analyzeSequence(stream) {
                    try await analyzer.finalizeAndFinish(through: end)
                } else {
                    await analyzer.cancelAndFinishNow()
                }
                return try await words
            } onCancel: {
                self.finish()
                Task { await self.analyzer.cancelAndFinishNow() }
            }
        }

        private func collect(_ partial: @escaping @MainActor (String) -> Void) async throws -> String {
            var final = ""
            for try await segment in transcriber.results {
                let text = String(segment.text.characters)
                await partial(final + text)
                if segment.isFinal { final += text }
            }
            let command = final.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !command.isEmpty else { throw Failure("No speech heard. Try again or type.") }
            return command
        }
    }

    @available(macOS 26, *)
    @MainActor final class LiveSpeech: SpeechInput {
        private let engine = AVAudioEngine()
        private var audio: CommandAudio?
        private var task: Task<Void, Never>?

        func start(_ emit: @escaping (SpeechEvent) -> Void) async throws {
            guard await AVCaptureDevice.requestAccess(for: .audio) else {
                throw Failure("Allow Microphone in System Settings → Privacy & Security or type instead.")
            }
            try Task.checkCancellation()
            let node = engine.inputNode
            let format = node.outputFormat(forBus: 0)
            guard format.channelCount > 0, format.sampleRate > 0 else {
                throw Failure("No microphone available.")
            }
            let audio = try await CommandAudio(format: format)
            try Task.checkCancellation()
            self.audio = audio
            node.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
                if SpeechLevel.active(buffer) { DispatchQueue.main.async { emit(.sound) } }
                audio.append(buffer)
            }
            try engine.start()
            task = Task {
                do {
                    let command = try await audio.recognize { emit(.partial($0)) }
                    if !Task.isCancelled { emit(.final(command)) }
                } catch {
                    if !Task.isCancelled { emit(.failed(error.localizedDescription)) }
                }
            }
            emit(.ready)
        }

        func finish() {
            guard let audio else { return }
            engine.stop()
            engine.inputNode.removeTap(onBus: 0)
            audio.finish()
            self.audio = nil
        }

        func cancel() {
            task?.cancel()
            task = nil
            finish()
        }
    }
#endif
