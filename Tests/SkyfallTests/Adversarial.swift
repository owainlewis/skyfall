import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func adversarial() async throws {
        let model = Fixture()
        let state = Controller(planner: model)
        let target = Target(pid: 42, name: "Browser")
        let window = Window(target: target, number: 1, bounds: CGRect(x: 0, y: 0, width: 800, height: 400))
        state.front = { target }
        state.currentWindow = { _ in window }
        state.refreshPermissions(trusted: false)
        try check(state.needsAccessibility)
        state.refreshPermissions(trusted: true)
        try check(!state.needsAccessibility)
        state.useTerra = true
        state.perform = { _, _, _, _ in throw Failure("Denied") }
        for phrase in ["Please type private text", "  type password", "scroll down", "press left"] {
            state.input = phrase
            state.submit()
            try check(!state.planning && state.status == "Denied" && model.calls == 0)
        }
        for code in Array(0...31) + [127, 133, 8203, 8232, 8233, 8238, 65279] {
            let separator = String(UnicodeScalar(code)!)
            for host in ["example.com", "bad.local", "bad.localhost"] {
                for input in [separator + host, host + separator, "a" + separator + host] {
                    let raw = try JSONEncoder().encode(["action": "visit", "host": input])
                    if (try? Proposal.decodeText(String(decoding: raw, as: UTF8.self))) != nil {
                        throw Failure("Accepted separator \(code)")
                    }
                }
            }
        }
        for raw in [
            #"{"action":"visit","host":"bad.local","host":"safe.com"}"#,
            #"{"action":"browser","action":"observe"}"#,
            #"{"action":"search","site":"youtube","query":" "}"#,
            #"{"action":"navigate","command":"enter"}"#,
            #"{"action":"navigate","command":"tab"}"#,
            #"{"action":"answer","text":"x","other":0}"#,
            #"{"action":"launch","name":"abc.app"}"#,
            #"{"action":"visit","host":"bad.local"}"#,
            #"{"action":"visit","host":"bad.localhost"}"#,
            #"{"action":"visit","host":"user@good.com"}"#,
            #"{"action":"navigate","command":false}"#,
            #"{"action":"answer","text":"x"}{"action":"browser"}"#,
            String(repeating: " ", count: 4096) + #"{"action":"browser"}"#,
        ] { if (try? Proposal.decodeText(raw)) != nil { throw Failure("Accepted malformed fixture \(raw)") } }
        state.useTerra = false
        var captures = 0
        state.capture = { _ in
            captures += 1
            throw Failure("unexpected capture")
        }
        model.held = true
        model.response = #"{"action":"launch","name":"Calculator"}"#
        for timeout in [false, true] {
            state.input = "Find a calculator"
            state.submit()
            let id = state.operation
            state.askTerra(id)
            state.share(id)
            try await until { model.release != nil }
            try check(captures == 0 && state.sharing == nil)
            if timeout { state.timeout(id, seconds: 0) } else { state.stop() }
            try await until { !state.supervised }
            model.release?.resume()
            model.release = nil
            await Task.yield()
            state.approveLaunch(id)
            try check(!state.supervised)
        }
        var history = Conversation()
        for i in 1...9 { history.remember("request-\(i)", outcome: "result", in: target) }
        let prompt = try history.prompt("next", in: target)
        try check(prompt.contains("request-6") && !prompt.contains("request-5"))
        try check(!history.prompt("next", in: nil).contains("result"))
        state.useTerra = true
        let speech = FakeSpeech()
        state.speech = speech
        state.openBrowser = { _, _ in target }
        var sent = [Action]()
        state.perform = { action, _, _, done in
            sent.append(action)
            done(nil)
        }
        state.isBrowser = { _ in true }
        state.focused = { _ in AXUIElementCreateApplication(42) }
        state.pauseDelay = .milliseconds(80)
        state.voice()
        try await until { state.recording }
        speech.emit?(.partial("open browser"))
        for i in 0..<6 {
            try await Task.sleep(for: .milliseconds(20))
            speech.emit?(.partial(i.isMultiple(of: 2) ? "Open browser." : "open browser"))
        }
        try check(!state.recording && speech.finished && sent.isEmpty)
        state.stop()
        state.voice()
        try await until { state.recording }
        speech.emit?(.partial("Open a new browser tab and go to you"))
        speech.emit?(.sound)
        try await Task.sleep(for: .milliseconds(125))
        try check(state.recording)
        state.stop()
        state.voice()
        try await until { state.recording }
        let before = model.calls
        speech.emit?(.partial("type a private phrase"))
        speech.emit?(.partial("time a private phrase"))
        try await until { !state.recording }
        speech.emit?(.final("time a private phrase"))
        try check(!state.planning && model.calls == before && state.status.contains("changed"))
        state.stop()
        state.voice()
        try await until { state.recording }
        speech.emit?(.final("Open browser"))
        try await until { state.recording }
        speech.emit?(.final("Tell me about jazz"))
        try await until { model.release != nil }
        state.voice()
        model.release?.resume()
        model.release = nil
        await Task.yield()
        try check(!state.listening && !state.planning && sent.isEmpty && state.launchReview == nil)
        state.voice()
        try await until { state.recording }
        speech.emit?(.final("Open browser"))
        try await until { state.recording }
        speech.emit?(.final("Scroll down the page."))
        try await until { state.recording }
        speech.emit?(.final("Close this tab."))
        try check(sent == [.scroll(up: false)] && state.submission != nil)
        state.currentWindow = { _ in Window(target: target, number: 2, bounds: window.bounds) }
        state.enter(state.operation)
        try check(sent.count == 1 && state.status == Window.changed.message)
        state.stop()
        model.held = false
        model.response = #"{"action":"answer","text":"A piano."}"#
        state.voice()
        try await until { state.recording }
        var current = target
        state.front = { current }
        let old = speech.emit!
        old(.partial("scroll down"))
        current = Target(pid: 43, name: "Another")
        state.interrupted()
        old(.final("scroll down"))
        try await until { state.recording }
        try check(sent.count == 1)
        let previous = state.operation
        state.timeout(previous, seconds: 0)
        try await until { state.recording && state.operation != previous }
        // Isolate the stream lifetime boundary from the shortened silence detector above.
        state.pauseDelay = .seconds(5)
        let nearBoundary = state.operation
        speech.emit?(.partial("Tell me about music"))
        await state.timeout(nearBoundary, seconds: 0).value
        try check(state.operation == nearBoundary && state.recording)
        speech.emit?(.final("Tell me about music"))
        try await until { state.recording && state.status.contains("piano") }
        state.speakReplies = true
        var answers = [String]()
        state.speak = { answers.append($0) }
        speech.emit?(.final("What does it sound like?"))
        try await until { answers.count == 1 }
        try check(!state.listening && model.last.contains("Tell me about music"))
        state.voice()
        try await Task.sleep(for: .milliseconds(240))
        try check(!state.micOn && !state.listening && !state.supervised)
        state.stop()
        state.voice()
        try await until { state.recording }
        speech.emit?(.final("type this should require review"))
        try check(state.submission != nil && sent.count == 1)
        state.voice()
        try check(!state.micOn && sent.count == 1)
        state.stop()
    }
}
