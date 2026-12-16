import AVFoundation
import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func realtimeChecks() async throws {
        let w = Realtime(audio: GeneratedVoice())
        let controller = Controller()
        var sent = [Action]()
        let target = Target(pid: 9, name: "Browser")
        controller.front = { target }
        controller.currentWindow = { _ in throw Window.changed }
        controller.perform = { action, _, _, done in
            sent.append(action)
            done(nil)
        }
        controller.connect(w)
        func event(_ type: String, _ fields: JSON = [:]) throws {
            try w.receive(fields.merging(["type": type]) { $1 })
        }
        func turn(_ id: String) throws {
            try event("input_audio_buffer.speech_started", ["item_id": id])
            try event("input_audio_buffer.committed", ["item_id": id])
            try event(
                "conversation.item.input_audio_transcription.completed",
                ["item_id": id, "transcript": "Scroll down the page."])
            try event(
                "response.created", ["response": ["id": id, "metadata": ["turn": w.expected ?? ""]] as JSON])
        }
        func finish(
            _ id: String, args: String = #"{"action":"navigate","command":"scroll down"}"#, count: Int = 1
        ) throws {
            let item: JSON = [
                "type": "function_call", "name": "mac_action", "arguments": args, "call_id": "call_" + id,
            ]
            let response: JSON = [
                "id": id, "status": "completed", "output": Array(repeating: item, count: count),
            ]
            try event("response.done", ["response": response])
        }
        try turn("a")
        try finish("a")
        try finish("a")
        try await until { sent.count == 1 }
        try check(sent == [.scroll(up: false)])
        try turn("b")
        try turn("c")
        try finish("b")
        try finish("c", count: 2)
        try check(sent.count == 1)
        try event("input_audio_buffer.committed", ["item_id": "c"])
        try check(w.expected == nil)
        try turn("stale")
        controller.interrupted()
        try finish("stale")
        try await Task.sleep(for: .milliseconds(25))
        try check(sent.count == 1)
        try turn("d")
        try finish("d", args: #"{"action":"shell","command":"ls"}"#)
        try await until {
            controller.status.contains("unsupported") || controller.status.contains("Unsupported")
        }
        try check(sent.count == 1 && !controller.busy)
        try turn("e")
        controller.stop()
        try finish("e")
        try check(sent.count == 1 && !controller.micOn && w.lines.isEmpty)
    }
}

@MainActor final class GeneratedVoice: VoiceAudio {
    var input: ((Data) -> Void)?
    var output = 0
    var player: MacVoiceAudio?
    func start(_ input: @escaping (Data) -> Void) async throws {
        try player?.startSilentPlayback()
        self.input = input
    }
    func play(_ pcm: Data, drained: @escaping () -> Void) throws {
        let buffer = try MacVoiceAudio.playbackBuffer(
            pcm, format: AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!)
        output += Int(buffer.frameLength)
        if let player { try player.play(pcm, drained: drained) } else { drained() }
    }
    func interrupt() -> Int { player?.interrupt() ?? 0 }
    func stop() {
        input = nil
        player?.stop()
    }
    func say(_ words: String) async throws {
        let url = URL(fileURLWithPath: ".build/realtime.aiff")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = ["-o", url.path, words]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("Audio fixture failed") }
        let file = try AVAudioFile(forReading: url)
        let converter = try VoiceConverter(file.processingFormat)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048)!
        while file.framePosition < file.length {
            try file.read(into: buffer)
            guard let data = converter.pcm(buffer) else { throw Failure("Conversion failed") }
            input?(data)
            try await Task.sleep(for: .seconds(Double(data.count) / 48000))
        }
        for _ in 0..<18 {
            input?(Data(repeating: 0, count: 4800))
            try await Task.sleep(for: .milliseconds(100))
        }
    }
}

extension Checks {
    static func liveConversation() async throws {
        _ = NSApplication.shared
        guard let key = Realtime.parseKey(try String(contentsOfFile: ".env", encoding: .utf8)) else {
            throw Failure("No Realtime key in .env")
        }
        let sound = GeneratedVoice()
        sound.player = MacVoiceAudio()
        let w = Realtime(audio: sound)
        let state = Controller()
        defer { state.stop() }
        let browser = Target(pid: 77, name: "Browser")
        state.front = { browser }
        state.currentWindow = { _ in throw Window.changed }
        let chrome = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        state.installedBrowser = { $0 == "Google Chrome" ? chrome : nil }
        var drafts = 0
        var launches = 0
        var visible = false
        state.openBrowser = { url, app in
            guard url?.host == "calendar.google.com", app == chrome else {
                throw Failure("Unexpected browser")
            }
            drafts += 1
            return browser
        }
        state.perform = { action, _, _, done in
            guard case .launch(let name) = action, name.lowercased() == "calculator", launches == 0 else {
                throw Failure("Unexpected desktop command")
            }
            launches += 1
            try Desktop.perform(action, on: nil) { error in
                visible =
                    error == nil
                    && NSWorkspace.shared.frontmostApplication?.bundleIdentifier == "com.apple.calculator"
                done(error)
            }
        }
        func waitFor(_ test: () -> Bool) async throws {
            for _ in 0..<400 {
                guard state.micOn else { throw Failure(state.status) }
                if test() { return }
                try await Task.sleep(for: .milliseconds(60))
            }
            throw Failure("Timeout during \(w.phase.rawValue): \(state.status) · \(w.lines.map(\.text))")
        }
        state.connect(w)
        w.start(key: key)
        try await waitFor { sound.input != nil }
        try await sound.say("Open Chrome and create an event in my calendar")
        try await waitFor { w.phase == .listening && sound.output > 0 }
        print("Spoken clarification received", sound.output, "frames")
        try await sound.say("Tomorrow at ten thirty A M, call it Project check in, for thirty minutes")
        try await waitFor { state.browserReview != nil }
        guard case .calendar(let draft) = state.browserReview?.command,
            draft.title.lowercased().contains("project"),
            draft.minutes == 30, Calendar.current.isDateInTomorrow(draft.start),
            Calendar.current.component(.hour, from: draft.start) == 10,
            Calendar.current.component(.minute, from: draft.start) == 30, drafts == 0
        else { throw Failure("Draft verification failed") }
        let before = sound.output
        state.approveBrowser(state.operation)
        try await waitFor { w.phase == .listening && sound.output > before }
        try check(drafts == 1)
        print("Correct draft reviewed once, received spoken result")
        let previous = sound.output
        try await sound.say("Open Calculator")
        try await waitFor { launches == 1 && sound.output > previous && w.phase == .listening }
        guard visible else { throw Failure("Could not verify Calculator activation: " + state.status) }
        state.stop()
        try check(sound.input == nil && w.lines.isEmpty && !state.micOn)
        print("Realtime launched Calculator once, mute cleared session")
    }
}
