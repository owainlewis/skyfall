import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func handsFree() async throws {
        let launcher = Fixture()
        let launchState = Controller(planner: launcher)
        launchState.front = { nil }
        var launches = [Action]()
        launchState.perform = { action, _, _, done in
            launches.append(action)
            done(nil)
        }
        launchState.useTerra = true
        launcher.response = #"{"action":"launch","name":"Calculator"}"#
        launchState.offer("Open calculator", target: nil)
        try await until { !launchState.planning }
        try check(launchState.launchReview == nil && launches == [.launch("Calculator")])
        launchState.stop()
        let calendar = Target(pid: 42, name: "Calendar")
        launchState.front = { calendar }
        launchState.isSystemApp = { _ in true }
        launchState.currentWindow = { Window(target: $0, number: 7, bounds: .zero) }
        var closed = 0
        launchState.closeWindow = { window in
            try check(window.number == 7 && window.target == calendar)
            closed += 1
        }
        launchState.input = "Type 1+1 in Calculator please."
        launchState.submit()
        try await until { !launchState.busy }
        try check(launches.count == 1 && launchState.status.contains("Bring Calculator"))
        launchState.input = "Close Apple Calendar."
        launchState.submit()
        try await until { !launchState.busy }
        try check(closed == 1)
        launchState.input = "Close Mail"
        launchState.submit()
        try await until { !launchState.busy }
        try check(closed == 1)
        launchState.input = "Close Calendar"
        launchState.submit()
        launchState.stop()
        await Task.yield()
        try check(closed == 1)
        launchState.isSystemApp = { _ in false }
        launchState.focused = { _ in AXUIElementCreateApplication(getpid()) }
        launchState.input = "Close Calendar"
        launchState.submit()
        try await until { launchState.submission != nil || closed > 1 }
        try check(closed == 1 && launchState.submission != nil)
        launchState.stop()
        launchState.offer("Help me with my sums", target: calendar)
        try await until { !launchState.planning }
        try check(launchState.launchReview != nil && launches.count == 1)
        launchState.stop()
        for phrase in [
            "Insert one plus one.", "type 1+1.", "1 + 1", "Put 1+1 into calculator",
            "Could you put one plus one in the Calculator app?",
        ] {
            try check(CalculatorInput.parse(phrase) == .expression("1+1", evaluate: false))
        }
        for phrase in ["calculate 1 + 1", "Add one and one", "Enter 1+1 and press equals"] {
            try check(CalculatorInput.parse(phrase) == .expression("1+1", evaluate: true))
        }
        for phrase in [
            "Do not insert one plus one.", "Insert 1+1 and quit", "1+1=", "What is 1+1?",
            "Put 1+1 into Slack", "Do not put 1+1 into Calculator",
        ] {
            try check(CalculatorInput.parse(phrase) == nil)
        }
        try check(CalculatorInput.Display.normalize("\u{200e}1\u{200e}×\u{200e}2") == "1*2")
        let target = Target(pid: 12345, name: "Example")
        var driver = CalculatorInput.Driver()
        driver.wait = .zero
        var typed = 0
        driver.read = { _ in .init(input: "0") }
        driver.type = { _, _ in typed += 1 }
        driver.equals = { _, _ in throw Failure("Unexpected Equals") }
        do {
            _ = try await driver.run(.expression("1+1", evaluate: true), on: target) { true }
            throw Failure("An unchanged display must not report success")
        } catch {
            try check(error.localizedDescription.contains("didn’t confirm") && typed == 1)
        }

        let fixture = Fixture()
        let speech = FakeSpeech()
        let state = Controller(planner: fixture)
        defer { state.stop() }
        let focus = AXUIElementCreateApplication(getpid())
        var number: CGWindowID = 1
        state.front = { target }
        state.isBrowser = { _ in true }
        state.focused = { _ in focus }
        state.currentWindow = {
            Window(target: $0, number: number, bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        }
        state.speech = speech
        var prompts = [String]()
        state.speakReplies = true
        state.speak = { prompts.append($0) }
        var sent = [Action]()
        state.perform = { action, _, _, done in
            sent.append(action)
            done(nil)
        }
        var captures = 0
        state.capture = { window in
            captures += 1
            return Frame(window: window, focus: focus, snapshot: try pixels(42))
        }
        state.useTerra = true
        state.voice()
        func ask(_ words: String) async throws {
            try await until { state.recording }
            speech.emit?(.final(words))
            try await until { state.reviewListening }
        }
        try await ask("Close this tab")
        let old = speech.emit!
        old(.partial("confirm"))
        try check(sent.isEmpty && state.reviewListening && prompts.last?.contains("confirm") == true)
        old(.final("Confirm."))
        old(.final("Confirm."))
        try check(sent == [.key(.closeTab)])
        try await ask("press enter")
        old(.final("Confirm."))
        try check(state.reviewListening && sent.count == 1)
        number += 1
        speech.emit?(.final("Confirm."))
        try await ask("press enter")
        speech.emit?(.final("don't confirm"))
        try await ask("press enter")
        let late = speech.emit!
        await state.timeout(state.operation, seconds: 0).value
        late(.final("Confirm"))
        try check(sent.count == 1 && !state.reviewListening)
        fixture.response = #"{"action":"launch","name":"Calculator"}"#
        try await ask("please help me with my math")
        try check(state.launchReview != nil)
        speech.emit?(.final("Confirm"))
        try check(sent.last == .launch("Calculator"))
        fixture.response = #"{"action":"browser"}"#
        try await ask("take me to the internet")
        try check(state.browserReview != nil)
        speech.emit?(.final("cancel"))
        fixture.response = #"{"action":"observe"}"#
        try await ask("find the inspector")
        speech.emit?(.final("Confirm"))
        try check(captures == 0)
        try await ask("find the inspector")
        let share = speech.emit!
        fixture.response = #"{"action":"click","x":250,"y":500}"#
        share(.final("share window."))
        try await until { state.reviewListening && state.review != nil }
        share(.final("approve once"))
        try check(sent.count == 2 && captures == 1)
        speech.emit?(.final("approve once"))
        try await until { state.recording }
        try check(sent.count == 3 && captures == 2)
        fixture.response = #"{"action":"observe"}"#
        try await ask("find the inspector")
        fixture.response = #"{"action":"click","x":250,"y":500}"#
        speech.emit?(.final("share window"))
        try await until { state.reviewListening && state.review != nil }
        speech.emit?(.final("approve and continue"))
        try await until { state.recording }
        // A new observation is authorized. An unchanged frame stops the task.
        try check(sent.count == 4 && captures == 5 && state.review == nil)
        try await ask("Close this tab")
        let stopped = speech.emit!
        state.stop()
        stopped(.final("Confirm"))
        try check(sent.count == 4 && !state.reviewListening && !state.micOn)
    }
}

extension Checks {
    // Opt-in only. The input is synthesized, the window and all delivery are simulated.
    static func handsFreeVoice() async throws {
        _ = NSApplication.shared
        guard let key = Realtime.parseKey(try String(contentsOfFile: ".env", encoding: .utf8)) else {
            throw Failure("Missing Realtime key")
        }
        for cloud in [false, true] {
            let engine = cloud ? "Realtime" : "Mac"
            let controller = Controller(planner: Fixture())
            defer { controller.stop() }
            let local = FakeSpeech()
            let audio = GeneratedVoice()
            let session = Realtime(audio: audio)
            var app = Target(pid: 12345, name: "Calculator")
            let focus = AXUIElementCreateApplication(getpid())
            controller.front = { app }
            controller.focused = { _ in focus }
            controller.currentWindow = { Window(target: $0, number: 1, bounds: .zero) }
            controller.isCalculator = { $0.name == "Calculator" }
            controller.isBrowser = { $0.name == "Browser" }
            controller.installedBrowser = { _ in nil }
            controller.openBrowser = { _, _ in throw Failure("Unexpected browser") }
            controller.customBriefTrigger = { _ in false }
            controller.speak = { _ in }
            controller.speech = local
            var display = CalculatorInput.Display(input: "0")
            var deliveries = 0
            controller.calculator.read = { _ in display }
            controller.calculator.type = { keys, _ in
                try check(keys == CalculatorInput.keys("1+1") && deliveries == 0)
                deliveries += 1
                display = .init(input: "1+1")
            }
            controller.calculator.equals = { _, before in
                try check(before.input == "1+1" && deliveries == 1)
                deliveries += 1
                display = .init(input: "2", previous: "1+1")
            }
            controller.perform = { action, _, binding, done in
                try check(action == .key(.closeTab) && binding != nil && deliveries == 2)
                deliveries += 1
                done(nil)
            }
            func wait(_ condition: () -> Bool) async throws {
                for _ in 0..<400 {
                    guard controller.micOn else { throw Failure("Lost voice session. " + controller.status) }
                    if condition() { return }
                    try await Task.sleep(for: .milliseconds(50))
                }
                throw Failure(
                    engine + " timed out. " + controller.status + " " + (session.lines.last?.text ?? ""))
            }
            if cloud {
                controller.connect(session)
                session.start(key: key)
            } else {
                controller.voice()
            }
            func speak(_ words: String, review: Bool = false) async throws {
                try await wait {
                    review
                        ? controller.reviewListening
                        : (cloud ? session.phase == .listening && !controller.busy : controller.recording)
                }
                if cloud {
                    try await audio.say(words)
                } else {
                    let transcript = try await transcribe(
                        GeneratedVoice.fixture(words, leadIn: true).path, listening: local)
                    local.emit?(.final(transcript))
                }
            }
            try await speak("Insert one plus one.")
            try await wait { deliveries == 1 && !controller.runningLocal }
            try await speak("Equals.")
            try await wait { deliveries == 2 && !controller.runningLocal }
            try check(controller.status == "Calculator shows 2.")
            app = Target(pid: 12346, name: "Browser")
            if !cloud { controller.interrupted() }
            try await speak("Close this tab.")
            try await speak("Cancel.", review: true)
            try await wait { !controller.reviewListening }
            try check(deliveries == 2)
            try await speak("Close this tab.")
            try await speak("Confirm.", review: true)
            try await wait { deliveries == 3 && !controller.reviewListening }
            print("PASS \(engine) generated speech · insert, equals, cancel and confirm · simulated desktop")
        }
    }
}

extension Checks {
    /// Real Realtime and Terra. The only frame and click receiver are synthetic.
    static func visualVoice() async throws {
        _ = NSApplication.shared
        guard let key = Realtime.parseKey(try String(contentsOfFile: ".env", encoding: .utf8)),
            let png = try sample().png, let image = NSBitmapImageRep(data: png)?.cgImage
        else {
            throw Failure("Missing Realtime key or synthetic image")
        }
        let state = Controller()
        let audio = GeneratedVoice()
        let session = Realtime(audio: audio)
        defer {
            state.stop()
            state.terra.close()
        }
        let target = Target(pid: 12345, name: "Example")
        let frame = Frame(
            window: Window(target: target, number: 1, bounds: CGRect(x: 0, y: 0, width: 800, height: 400)),
            focus: AXUIElementCreateApplication(getpid()), snapshot: try Snapshot(image))
        var captures = 0
        var clicks = 0
        state.customBriefTrigger = { _ in false }
        state.isCalculator = { _ in false }
        state.isBrowser = { _ in false }
        state.installedBrowser = { _ in nil }
        state.openBrowser = { _, _ in throw Failure("Unexpected browser") }
        state.front = { target }
        state.currentWindow = { _ in frame.window }
        state.capture = { _ in
            captures += 1
            return frame
        }
        state.speak = { _ in }
        state.perform = { action, recipient, approval, done in
            guard case .click(let point) = action, (500..<700).contains(point.x),
                (40..<160).contains(point.y),
                recipient == target, approval?.window == frame.window, captures == 2, clicks == 0
            else {
                throw Failure("Wrong simulated delivery")
            }
            clicks += 1
            done(nil)
        }
        func wait(_ test: () -> Bool) async throws {
            for _ in 0..<900 {
                guard state.micOn else { throw Failure(state.status) }
                if test() { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw Failure("Timed out. " + state.status + " " + (session.lines.last?.text ?? ""))
        }
        state.connect(session)
        session.start(key: key)
        try await wait { session.phase == .listening }
        try await audio.say("Click the center of the red rectangle in the current window.")
        try await wait { state.sharing != nil && state.reviewListening }
        try check(clicks == 0 && captures == 0)
        try await audio.say("Share window.")
        try await wait { state.review != nil && state.reviewListening }
        try check(clicks == 0 && captures == 1)
        try await audio.say("Approve once.")
        try await wait { clicks == 1 && !state.busy }
        try check(captures == 2)
        print("PASS Realtime + Terra · spoken request, share, review, verify and one simulated click")
    }
}
