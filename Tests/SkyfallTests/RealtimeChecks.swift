import AVFoundation
import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func realtimeChecks() async throws {
        let slowMic = GeneratedVoice()
        slowMic.ready = false
        let probe = Realtime(audio: slowMic)
        probe.testMicrophone()
        try await until { slowMic.input != nil }
        try check(probe.phase == .connecting)
        slowMic.input?(Data([0, 0]))
        try check(probe.phase == .testing)
        probe.stop()
        let failedInput = GeneratedVoice()
        failedInput.startError = NSError(domain: NSOSStatusErrorDomain, code: -10875)
        let failedSession = Realtime(audio: failedInput)
        var audioError = ""
        failedSession.onFailure = { audioError = $0 }
        failedSession.testMicrophone()
        try await until { !audioError.isEmpty }
        try check(audioError.contains("-10875") && audioError.contains("audio"))
        // EarPods input rate, quiet spoken signal followed by absolute silence.
        let format = AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1)!
        let samples = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 4410)!
        samples.frameLength = 4410
        let converter = try VoiceConverter(format)
        for i in 0..<4410 { samples.floatChannelData![0][i] = 0.012 * sin(Float(i) * 0.09) }
        let chunk = converter.pcm(samples)!
        try check((4500...4800).contains(chunk.count))
        try check(VoiceLevel.peak(chunk) > 1500)
        let changed = AVAudioFormat(standardFormatWithSampleRate: 48000, channels: 1)!
        let other = AVAudioPCMBuffer(pcmFormat: changed, frameCapacity: 4800)!
        other.frameLength = 4800
        for i in 0..<4800 { other.floatChannelData![0][i] = 0.12 * sin(Float(i) * 0.09) }
        try check(converter.pcm(other).map { VoiceLevel.peak($0) > 0 } == true)
        try check(converter.pcm(samples).map { VoiceLevel.peak($0) > 0 } == true)
        let blank = Data(repeating: 0, count: 4800)
        try check(VoiceLevel.peak(blank) == 0)
        try check(try Commands.parse("Open a new tab.") == .key(.newTab))
        try check(try BrowserTabs.index("swift", in: ["Google", "Swift.org"]) == 1)
        try rejects { _ = try BrowserTabs.index("swift", in: ["Swift 1", "Swift 2"]) }
        try rejects { _ = try BrowserTabs.index("private", in: ["Swift"]) }
        let device = GeneratedVoice()
        let w = Realtime(audio: device)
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
        func turn(_ id: String, _ words: String = "Scroll down the page.") throws {
            try event("input_audio_buffer.speech_started", ["item_id": id])
            try event("input_audio_buffer.committed", ["item_id": id])
            try event(
                "conversation.item.input_audio_transcription.completed",
                ["item_id": id, "transcript": words])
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
        controller.speak = { _ in }
        try turn("launch-local", "Open calculator")
        try check(w.expected == nil)
        try await until { sent.count == 1 && !controller.busy }
        try check(controller.launchReview == nil && sent.removeFirst() == .launch("Calculator"))
        try turn("polite", "Could you open the calculator?")
        try check(w.expected == nil)
        try await until { sent.count == 1 && !controller.busy }
        try check(controller.launchReview == nil && sent.removeFirst() == .launch("Calculator"))
        try check(AppControl.launchName("Could you open the calculator app?") == "Calculator")
        try check(AppControl.launchName("Do not open the calculator.") == nil)
        try check(AppControl.launchName("Open the calculator and then Mail") == nil)
        var opened = 0
        controller.openBrowser = { url, app in
            try check(url == nil && app == nil)
            opened += 1
            controller.interrupted()
            return target
        }
        try turn("open-default", "Open the browser.")
        try check(w.expected == nil)
        try await until { opened == 1 && !controller.busy }
        try check(w.lines.last?.text == "Opened Browser")
        // Proposals must be silent. A model message cannot stand in for execution.
        let plan = AgentTurn.Pass.plan.response(token: "task")
        try check(plan["tool_choice"] as? String == "required")
        try check(plan["output_modalities"] as? [String] == ["text"])
        for words in ["Click the first result.", "What can you see?", "Describe this screen."] {
            try check(AgentTurn(words: words).decision(#"{"action":"conversation"}"#) == .blocked)
        }
        var gated = false
        controller.speak = { _ in gated = w.phase == .speaking }
        try turn("invented", "Scroll down")
        try event(
            "response.output_audio.delta",
            ["response_id": "invented", "item_id": "bogus", "delta": blank.base64EncodedString()])
        try event(
            "response.output_audio_transcript.done",
            ["response_id": "invented", "item_id": "bogus", "transcript": "Done!"])
        try finish("invented", count: 0)
        try check(device.attempts == 0 && w.lines.last?.text == "No action taken." && sent.isEmpty)
        try check(gated && w.phase == .listening)
        controller.speak = { _ in }
        try turn("bypass", "Scroll down")
        try finish("bypass", args: #"{"action":"conversation"}"#)
        try await until { w.phase != .working }
        try check(w.expected == nil && sent.isEmpty && w.lines.last?.text == "No action taken.")
        func conversation(_ id: String) throws {
            try turn(id + "-request", "Tell me about the piano")
            try finish(id + "-request", args: #"{"action":"conversation"}"#)
            try check(w.expected != nil)
            try event(
                "response.created", ["response": ["id": id, "metadata": ["turn": w.expected ?? ""]] as JSON])
        }
        // A broken speaker must never end this microphone session.
        device.playError = NSError(domain: NSOSStatusErrorDomain, code: -10875)
        try conversation("speaker")
        let delta: JSON = [
            "item_id": "reply", "response_id": "speaker", "delta": blank.base64EncodedString(),
        ]
        try event("response.output_audio.delta", delta)
        try event("response.output_audio.delta", delta)
        try event(
            "response.output_audio_transcript.done",
            ["response_id": "speaker", "item_id": "reply", "transcript": "Piano"])
        try finish("speaker", count: 0)
        try check(
            w.phase == .listening && w.lines.last?.text == "Piano" && device.attempts == 1
                && w.playbackUnavailable)
        device.suppressMicrophone = true
        try conversation("echo")
        try finish("echo", count: 0)
        try check(w.phase == .speaking)
        device.suppressMicrophone = false
        try turn("a")
        try finish("a")
        try finish("a")
        try await until { sent.count == 1 }
        try check(sent == [.scroll(up: false)])
        try check(
            w.expected == nil && w.lines.last?.text == controller.status
                && controller.status.contains("unverified"))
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
        try turn("scroll", "Would you move down the page a little?")
        try finish("scroll")
        try await until { sent.count == 2 }
        try check(sent.last == .scroll(up: false) && !controller.busy)
        try turn("negative", "Don't scroll down.")
        try finish("negative")
        try await until { w.phase != .working }
        try check(sent.count == 2)
        let final = "conversation.item.input_audio_transcription.completed"
        try turn("duplicate", "Don't scroll down.")
        try event(final, ["item_id": "duplicate", "transcript": "Scroll down."])
        try finish("duplicate")
        try await until { w.phase != .working }
        try check(sent.count == 2 && controller.status == "No action taken.")
        try check(w.lines.first { $0.id == "duplicate" }?.text == "Don't scroll down.")
        controller.isBrowser = { _ in true }
        controller.currentWindow = { Window(target: $0, number: 1, bounds: .zero) }
        controller.focused = { _ in AXUIElementCreateApplication(getpid()) }
        for (i, command) in [
            "scroll down", "scroll up", "new tab", "next tab", "previous tab", "zoom in", "zoom out",
            "reset zoom",
        ].enumerated() {
            let id = "question-\(i)"
            try turn(id, "What time is it?")
            try finish(id, args: #"{"action":"navigate","command":"\#(command)"}"#)
            try await until { w.phase != .working || controller.busy }
            try check(sent.count == 2 && !controller.busy)
        }
        try turn("reverse", "Would you move down the page a little?")
        try finish("reverse", args: #"{"action":"navigate","command":"scroll up"}"#)
        try await until { w.phase != .working || controller.busy }
        try check(sent.count == 2 && !controller.busy)
        try turn("mention", "How do I switch to the News tab?")
        try finish("mention", args: #"{"action":"select_tab","title":"News"}"#)
        try await until { w.phase != .working || controller.busy }
        try check(sent.count == 2 && !controller.busy)
        // A turn interrupted before commit cannot come back with new words.
        let started = "input_audio_buffer.speech_started"
        let commit = "input_audio_buffer.committed"
        try event(started, ["item_id": "retired"])
        try event(final, ["item_id": "retired", "transcript": "Don't scroll down."])
        try event(started, ["item_id": "current"])
        try event(started, ["item_id": "retired"])
        try event(final, ["item_id": "retired", "transcript": "Scroll down."])
        try event(commit, ["item_id": "retired"])
        try check(w.expected == nil)
        try event(final, ["item_id": "current", "transcript": "Don't scroll down."])
        try event(final, ["item_id": "current", "transcript": "Scroll down."])
        try event("conversation.item.input_audio_transcription.failed", ["item_id": "current"])
        try event(commit, ["item_id": "current"])
        try check(w.expected != nil)
        try event(
            "response.created",
            ["response": ["id": "current", "metadata": ["turn": w.expected ?? ""]] as JSON])
        try finish("current")
        try await until { w.phase != .working }
        try check(sent.count == 2 && controller.status == "No action taken.")
        try turn("direction", "Switch to the next tab.")
        try finish("direction", args: #"{"action":"select_tab","title":"next"}"#)
        try await until { w.phase != .working || controller.busy }
        try check(sent.count == 2 && !controller.busy)
        try check(try Commands.parse("Go to the previous tab") == .key(.previousTab))
        try turn("next", "Switch to the next tab.")
        try finish("next", args: #"{"action":"navigate","command":"next tab"}"#)
        try await until { w.phase != .working || controller.busy }
        try check(sent.count == 3 && sent.last == .key(.nextTab))
        sent.removeLast()
        try turn("named", "Switch to the News tab.")
        try finish("named", args: #"{"action":"select_tab","title":"News"}"#)
        try await until { w.phase != .working || controller.busy }
        try check(sent.count == 3 && sent.last == .switchTab("News"))
        sent.removeLast()
        controller.isBrowser = { _ in false }
        controller.isCalculator = { _ in true }
        var display = CalculatorInput.Display(input: "0")
        controller.speak = { _ in }
        controller.calculator.read = { _ in display }
        controller.calculator.type = { codes, _ in
            try check(codes == CalculatorInput.keys("1+1"))
            sent.append(.type("1+1"))
            display = .init(input: "1+1")
        }
        try turn("calc", "Insert one plus one.")
        try finish("calc", args: #"{"action":"type","text":"1 + 1"}"#)
        try await until { sent.count == 3 && !controller.busy }
        try check(sent.last == .type("1+1") && controller.submission == nil)
        try check(CalculatorInput.keys("1 + 1")?.count == 3)
        for blocked in [
            "1+1=", "1+1\n", "1+1;ls", "1+1⌘", "1+1+", "1++1", "1.3.4", "1 2",
            String(repeating: "1", count: 50),
        ] { try check(CalculatorInput.keys(blocked) == nil) }
        controller.isCalculator = { _ in false }
        controller.isBrowser = { _ in true }
        controller.currentWindow = { Window(target: $0, number: 1, bounds: .zero) }
        let field = AXUIElementCreateApplication(getpid())
        controller.focused = { _ in field }
        controller.isSearchField = { _, _ in true }
        let type = #"{"action":"type","text":"swift programming"}"#
        try turn("query", "Type swift programming into the Google search bar.")
        try finish("query", args: type)
        try await until { sent.count == 4 || controller.submission != nil }
        try check(sent.last == .type("swift programming") && controller.submission == nil)
        try turn("visual", "Click the first result.")
        try finish(
            "visual", args: #"{"action":"observe","instruction":"Ask permission to click the Swift video."}"#)
        try await until { controller.sharing != nil }
        let request = try JSONDecoder().decode(
            [String: String].self, from: Data((controller.sharing?.prompt ?? "").utf8))
        try check(request["currentRequest"] == "Click the first result.")
        try check(request["referenceHint"] == "Ask permission to click the Swift video.")
        try event("input_audio_buffer.cleared")
        try await until { controller.reviewListening }
        try event(started, ["item_id": "cancel-share"])
        try event(commit, ["item_id": "cancel-share"])
        try event(final, ["item_id": "cancel-share", "transcript": "Cancel"])
        try check(controller.sharing == nil && sent.count == 4)
        try turn("rewrite", "Type something else")
        try finish("rewrite", args: type)
        try await until { controller.submission != nil }
        try check(sent.count == 4)
        controller.isSearchField = { _, _ in false }
        try event(started, ["item_id": "before-prompt"])
        try await Task.sleep(for: .milliseconds(550))
        try check(!controller.reviewListening)
        try event("input_audio_buffer.cleared")
        try await until { controller.reviewListening }
        try event(started, ["item_id": "before-prompt"])
        try event(commit, ["item_id": "before-prompt"])
        try event(final, ["item_id": "before-prompt", "transcript": "Confirm"])
        try check(controller.reviewListening && sent.count == 4)
        try event(started, ["item_id": "cancel-insert"])
        try event(commit, ["item_id": "cancel-insert"])
        try event(final, ["item_id": "cancel-insert", "transcript": "Cancel."])
        try check(controller.submission == nil && sent.count == 4)
        try turn("overlap", "Type swift programming")
        try finish("overlap", args: type)
        try await until { controller.submission != nil }
        try event("input_audio_buffer.cleared")
        try await until { controller.reviewListening }
        try event(started, ["item_id": "slow-cancel"])
        try event(commit, ["item_id": "slow-cancel"])
        try event(started, ["item_id": "overlapping-confirm"])
        try event(commit, ["item_id": "overlapping-confirm"])
        try event(final, ["item_id": "overlapping-confirm", "transcript": "Confirm"])
        try event(final, ["item_id": "slow-cancel", "transcript": "Cancel"])
        try check(controller.submission == nil && sent.count == 4)
        try turn("ordinary", "Type swift programming")
        try finish("ordinary", args: type)
        try await until { controller.submission != nil }
        try check(sent.count == 4)
        try event("input_audio_buffer.cleared")
        try await until { controller.reviewListening }
        try event(started, ["item_id": "approve-insert"])
        try event(final, ["item_id": "approve-insert", "transcript": "Confirm."])
        try check(sent.count == 4)
        try event(commit, ["item_id": "approve-insert"])
        try event(commit, ["item_id": "approve-insert"])
        try check(sent.count == 5 && controller.submission == nil)
        sent.removeLast()
        var delayed: Approval?
        var callback: ((Error?) -> Void)?
        controller.isSearchField = { _, _ in true }
        controller.perform = { _, _, binding, done in
            delayed = binding
            callback = done
        }
        try turn("in-flight", "Type swift programming")
        try finish("in-flight", args: type)
        try await until { delayed != nil }
        try check(controller.busy && delayed?.current() == true)
        controller.interrupted()
        callback?(nil)
        try check(!controller.busy && delayed?.current() == false && controller.status.contains("Cancelled"))
        try turn("e")
        controller.stop()
        try finish("e")
        try check(sent.count == 4 && !controller.micOn && w.lines.isEmpty)
    }
}

@MainActor final class GeneratedVoice: VoiceAudio {
    var input: ((Data) -> Void)?
    var output = 0
    var silence: Task<Void, Never>?
    var player: MacVoiceAudio?
    var playError: Error?
    var attempts = 0
    var ready = true
    var suppressMicrophone = false
    var startError: Error?
    func start(_ input: @escaping (Data) -> Void) async throws {
        if let startError { throw startError }
        try player?.startSilentPlayback()
        self.input = input
        if ready { input(Data([0, 0])) }
    }
    func play(_ pcm: Data, drained: @escaping () -> Void) throws {
        attempts += 1
        if let playError { throw playError }
        let buffer = try MacVoiceAudio.playbackBuffer(
            pcm, format: AVAudioFormat(standardFormatWithSampleRate: 24000, channels: 1)!)
        output += Int(buffer.frameLength)
        if let player { try player.play(pcm, drained: drained) } else { drained() }
    }
    func interrupt() -> Int { player?.interrupt() ?? 0 }
    func stop() {
        silence?.cancel()
        input = nil
        player?.stop()
    }
    static func fixture(_ words: String, leadIn: Bool = false) throws -> URL {
        let url = URL(fileURLWithPath: ".build/realtime.aiff")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
        process.arguments = [
            "-o", url.path, "--data-format=BEI16@44100", leadIn ? "[[slnc 500]] " + words : words,
        ]
        try process.run()
        process.waitUntilExit()
        guard process.terminationStatus == 0 else { throw Failure("Audio fixture failed") }
        return url
    }
    func say(_ words: String) async throws {
        let file = try AVAudioFile(forReading: Self.fixture(words))
        try Checks.check(file.processingFormat.sampleRate == 44100)
        silence?.cancel()
        let converter = try VoiceConverter(file.processingFormat)
        let buffer = AVAudioPCMBuffer(pcmFormat: file.processingFormat, frameCapacity: 2048)!
        while file.framePosition < file.length {
            try file.read(into: buffer)
            // Exercise quiet speech at the wired headset sample rate.
            if let channel = buffer.floatChannelData?[0] {
                for i in 0..<Int(buffer.frameLength) { channel[i] *= 0.035 }
            }
            guard let data = converter.pcm(buffer) else { throw Failure("Conversion failed") }
            input?(data)
            try await Task.sleep(for: .seconds(Double(data.count) / 48000))
        }
        silence = Task { [weak self] in
            while !Task.isCancelled {
                self?.input?(Data(repeating: 0, count: 4800))
                try? await Task.sleep(for: .milliseconds(100))
            }
        }
        try await Task.sleep(for: .milliseconds(1200))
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
        var outcome = ""
        state.speak = { outcome = $0 }
        let before = sound.output
        state.approveBrowser(state.operation)
        try await waitFor { w.phase == .listening && outcome.contains("Sent draft") }
        try check(
            drafts == 1 && !w.playbackUnavailable && sound.output == before && w.lines.last?.text == outcome)
        print("Correct draft reviewed once, received spoken result")
        var launchReply = ""
        state.speak = { launchReply = $0 }
        try await sound.say("Could you open the calculator?")
        try await waitFor { launches == 1 && launchReply == "Opened Calculator" && w.phase == .listening }
        guard visible else { throw Failure("Could not verify Calculator activation: " + state.status) }
        state.stop()
        try check(sound.input == nil && w.lines.isEmpty && !state.micOn)
        print("Realtime launched Calculator once, mute cleared session")
    }
}
