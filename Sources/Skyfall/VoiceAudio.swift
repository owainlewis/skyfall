import AVFoundation

@MainActor protocol VoiceAudio: AnyObject {
    func start(_ input: @escaping (Data) -> Void) async throws
    func play(_ pcm: Data, drained: @escaping () -> Void) throws
    func interrupt() -> Int
    func stop()
}

/// The tap owns the converter. Only a copy of the mono PCM leaves its callback.
final class VoiceConverter {
    private var converter: AVAudioConverter
    private var envelope = 0.0
    init(_ source: AVAudioFormat) throws {
        converter = try Self.makeConverter(source)
    }
    private static func makeConverter(_ source: AVAudioFormat) throws -> AVAudioConverter {
        guard source.sampleRate > 0, source.channelCount > 0,
            let mono = AVAudioFormat(
                commonFormat: .pcmFormatInt16, sampleRate: 24000, channels: 1, interleaved: false),
            let converter = AVAudioConverter(from: source, to: mono)
        else { throw Failure("Choose an available microphone in Sound settings.") }
        converter.primeMethod = .none
        return converter
    }
    func pcm(_ input: AVAudioPCMBuffer) -> Data? {
        guard input.frameLength > 0 else { return nil }
        if input.format != converter.inputFormat {
            guard let updated = try? Self.makeConverter(input.format) else { return nil }
            converter = updated
            envelope = 0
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
        // Preserve headroom for loud syllables. Let the peak decay over half a
        // second, limiting quiet sources to +18 dB without changing device gain.
        let frames = UnsafeMutableBufferPointer(start: samples[0], count: Int(out.frameLength))
        let peak = frames.reduce(0) { max($0, abs(Int($1))) }
        envelope = max(Double(peak), envelope * exp(-Double(frames.count) / 12000))
        let gain = min(8, 12000 / max(1, envelope))
        if gain > 1 {
            for i in frames.indices { frames[i] = Int16(Double(frames[i]) * gain) }
        }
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
    private var direct: DirectMicrophone?
    private(set) var name = "System microphone"

    func start(_ input: @escaping (Data) -> Void) async throws {
        guard await AVCaptureDevice.requestAccess(for: .audio) else {
            throw Failure("Allow microphone access for Skyfall in System Settings.")
        }
        try Task.checkCancellation()
        guard engine.outputNode.outputFormat(forBus: 0).channelCount > 0
        else {
            throw Failure("Select a microphone and speakers in Sound settings.")
        }
        let selection = UserDefaults.standard.string(forKey: "realtimeMic") ?? ""
        let device =
            selection.isEmpty
            ? AVCaptureDevice.default(for: .audio)
            : DirectMicrophone.devices.first(where: { $0.uniqueID == selection })
        guard let device else { throw Failure("Microphone unavailable. Choose another in the … menu.") }
        name = device.localizedName
        let builtInDefault =
            device.transportType == Int32(kAudioDeviceTransportTypeBuiltIn)
            && device.uniqueID == AVCaptureDevice.default(for: .audio)?.uniqueID
        if !builtInDefault {
            direct = try DirectMicrophone(device: device, input: input)
            attachPlayer()
            try engine.start()
            direct?.start()
            return
        }
        let node = engine.inputNode
        guard node.outputFormat(forBus: 0).channelCount > 0 else {
            throw Failure("Choose a working microphone.")
        }
        // Keep system echo cancellation for the built-in mic and speakers.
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
        direct?.stop()
        direct = nil
        _ = interrupt()
        if installed {
            engine.inputNode.removeTap(onBus: 0)
            installed = false
        }
        engine.stop()
    }
}

enum VoiceLevel {
    static func peak(_ data: Data) -> Int {
        data.withUnsafeBytes { bytes in
            bytes.bindMemory(to: Int16.self).reduce(0) { max($0, abs(Int($1))) }
        }
    }

    static func display(_ peak: Int) -> Double {
        guard peak > 0 else { return 0 }
        return min(1, max(0, (20 * log10(Double(peak) / 32768) + 60) / 55))
    }
}

/// External and non-default inputs use AVCaptureSession, independent of the system output and
/// the voice-processing aggregate device. No device defaults are changed.
final class DirectMicrophone: NSObject, AVCaptureAudioDataOutputSampleBufferDelegate {
    static var devices: [AVCaptureDevice] {
        AVCaptureDevice.DiscoverySession(
            deviceTypes: [.microphone, .external], mediaType: .audio, position: .unspecified
        ).devices.filter { !$0.localizedName.hasPrefix("CADefaultDeviceAggregate-") }
    }
    private let session = AVCaptureSession()
    private let lifecycle = DispatchQueue(label: "org.skyfall.mic.session")
    private let buffers = DispatchQueue(label: "org.skyfall.mic.pcm")
    private let input: (Data) -> Void
    private var converter: VoiceConverter?
    init(device: AVCaptureDevice, input: @escaping (Data) -> Void) throws {
        self.input = input
        super.init()
        let source = try AVCaptureDeviceInput(device: device)
        guard session.canAddInput(source) else { throw Failure("Cannot open the selected microphone.") }
        session.addInput(source)
        let output = AVCaptureAudioDataOutput()
        guard session.canAddOutput(output) else { throw Failure("Cannot capture microphone audio.") }
        session.addOutput(output)
        output.setSampleBufferDelegate(self, queue: buffers)
    }
    func start() {
        lifecycle.async { [self] in session.startRunning() }
    }
    func stop() {
        lifecycle.async { [self] in session.stopRunning() }
    }
    func captureOutput(
        _ output: AVCaptureOutput, didOutput sample: CMSampleBuffer, from connection: AVCaptureConnection
    ) {
        let frames = CMSampleBufferGetNumSamples(sample)
        guard frames > 0, frames < 240000, let format = CMSampleBufferGetFormatDescription(sample) else {
            return
        }
        let source = AVAudioFormat(cmAudioFormatDescription: format)
        guard let buffer = AVAudioPCMBuffer(pcmFormat: source, frameCapacity: AVAudioFrameCount(frames))
        else { return }
        buffer.frameLength = buffer.frameCapacity
        guard
            CMSampleBufferCopyPCMDataIntoAudioBufferList(
                sample, at: 0, frameCount: Int32(frames), into: buffer.mutableAudioBufferList) == noErr
        else {
            DispatchQueue.main.async { [input] in input(Data()) }
            return
        }
        if converter == nil { converter = try? VoiceConverter(source) }
        guard let data = converter?.pcm(buffer) else {
            DispatchQueue.main.async { [input] in input(Data()) }
            return
        }
        guard !data.isEmpty else { return }
        DispatchQueue.main.async { [input] in input(data) }
    }
}
