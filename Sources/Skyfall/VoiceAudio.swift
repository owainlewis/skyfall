import AVFoundation

@MainActor protocol VoiceAudio: AnyObject {
    func start(_ input: @escaping (Data) -> Void) async throws
    func play(_ pcm: Data, drained: @escaping () -> Void) throws
    func interrupt() -> Int
    func stop()
}

/// The tap owns the converter. Only a copy of the mono PCM leaves its callback.
final class VoiceConverter {
    private let converter: AVAudioConverter
    init(_ source: AVAudioFormat) throws {
        guard source.sampleRate > 0, source.channelCount > 0,
            let mono = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: source, to: mono)
        else { throw Failure("Choose an available microphone in Sound settings.") }
        converter.primeMethod = .none
        self.converter = converter
    }
    func pcm(_ input: AVAudioPCMBuffer) -> Data? {
        guard input.frameLength > 0, input.format == converter.inputFormat, input.format.sampleRate > 0 else {
            return nil
        }
        let capacity = ceil(Double(input.frameLength) * 24000 / input.format.sampleRate)
        guard
            capacity > 0, capacity <= 240000,
            let out = AVAudioPCMBuffer(
                pcmFormat: converter.outputFormat, frameCapacity: AVAudioFrameCount(capacity))
        else { return nil }
        var sent = false
        let result = converter.convert(to: out, error: nil) { _, status in
            status.pointee = sent ? .noDataNow : .haveData
            defer { sent = true }
            return sent ? nil : input
        }
        guard result != .error, let samples = out.int16ChannelData else { return nil }
        return Data(bytes: samples[0], count: Int(out.frameLength) * 2)
    }
}

@MainActor final class MacVoiceAudio: VoiceAudio {
    private let engine = AVAudioEngine()
    private let player = AVAudioPlayerNode()
    private let format = AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!
    private var installed = false
    private var queued = 0
    private var generation = 0
    private var observer: NSObjectProtocol?

    func start(_ input: @escaping (Data) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw Failure("Allow microphone access for Skyfall in System Settings.")
        }
        try Task.checkCancellation()
        let node = engine.inputNode
        guard node.outputFormat(forBus: 0).channelCount > 0,
            engine.outputNode.outputFormat(forBus: 0).channelCount > 0
        else {
            throw Failure("Select a microphone and speakers in Sound settings.")
        }
        // Voice processing provides echo cancellation while the user talks over a reply.
        try node.setVoiceProcessingEnabled(true)
        attachPlayer()
        let converter = try VoiceConverter(node.outputFormat(forBus: 0))
        node.installTap(onBus: 0, bufferSize: 2048, format: nil) { buffer, _ in
            let copy = converter.pcm(buffer)
            if copy?.isEmpty == true { return }
            DispatchQueue.main.async { input(copy ?? Data()) }
        }
        installed = true
        try engine.start()
        observer = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { _ in DispatchQueue.main.async { input(Data()) } }
    }

    private func attachPlayer() {
        engine.attach(player)
        engine.connect(player, to: engine.mainMixerNode, format: format)
    }

    #if CHECKS || SWIFT_PACKAGE
        func startSilentPlayback() throws {
            attachPlayer()
            engine.mainMixerNode.outputVolume = 0
            try engine.start()
        }
    #endif

    static func playbackBuffer(_ data: Data, format: AVAudioFormat) throws -> AVAudioPCMBuffer {
        guard !data.isEmpty, data.count.isMultiple(of: 2), data.count <= 480000,
            let buffer = AVAudioPCMBuffer(
                pcmFormat: format, frameCapacity: AVAudioFrameCount(data.count / 2)),
            let channel = buffer.floatChannelData?[0]
        else { throw Failure("Invalid voice audio.") }
        buffer.frameLength = buffer.frameCapacity
        data.withUnsafeBytes { bytes in
            for i in 0..<Int(buffer.frameLength) {
                channel[i] = Float(bytes.loadUnaligned(fromByteOffset: i * 2, as: Int16.self)) / 32768
            }
        }
        return buffer
    }

    func play(_ pcm: Data, drained: @escaping () -> Void) throws {
        guard engine.isRunning else { throw Failure("Audio device changed. Start voice again.") }
        let buffer = try Self.playbackBuffer(pcm, format: format)
        let id = generation
        queued += 1
        player.scheduleBuffer(buffer, completionCallbackType: .dataPlayedBack) { [weak self] _ in
            DispatchQueue.main.async {
                guard let self, self.generation == id else { return }
                self.queued -= 1
                if self.queued == 0 {
                    self.player.stop()
                    drained()
                }
            }
        }
        if !player.isPlaying { player.play() }
    }
    func interrupt() -> Int {
        guard player.engine != nil else { return 0 }
        let played = player.lastRenderTime.flatMap { player.playerTime(forNodeTime: $0) }?.sampleTime ?? 0
        generation += 1
        queued = 0
        if player.engine != nil { player.stop() }
        return max(0, Int(played) / 24)
    }
    func stop() {
        if let observer {
            NotificationCenter.default.removeObserver(observer)
            self.observer = nil
        }
        _ = interrupt()
        if installed {
            engine.inputNode.removeTap(onBus: 0)
            installed = false
        }
        engine.stop()
    }
}
