import AppKit
import SwiftUI

#if SWIFT_PACKAGE
    import XCTest
    @testable import Skyfall
    final class SkyfallTests: XCTestCase {
        @MainActor func testOffline() async throws { try await Checks.offline() }
    }
#else
    @main enum Runner {
        @MainActor static func main() async {
            do { try await run() } catch {
                FileHandle.standardError.write(Data("Test failed: \(error.localizedDescription)\n".utf8))
                exit(1)
            }
        }
        @MainActor static func run() async throws {
            if CommandLine.arguments.contains("browser-voice") {
                try await Checks.browserVoice()
                return
            }
            if CommandLine.arguments.contains("browser-read") {
                try await Checks.browserRead()
                return
            }
            if CommandLine.arguments.contains("browser-surface") {
                try await Checks.browserSurface()
                return
            }
            if CommandLine.arguments.contains("brief-linear") {
                let rules = try BriefRules.load()
                let brief = try await BriefClients(connectedLinear: ConnectedLinear.read).run(
                    rules, keys: [:])
                guard let row = brief.rows.first(where: { $0.id == .linear }) else {
                    throw Failure("Missing Linear step.")
                }
                if row.problem { throw Failure(row.text) }
                print("PASS · read assigned Linear issues via Codex and built the briefing row")
                return
            }
            if CommandLine.arguments.contains("visual-voice") {
                try await Checks.visualVoice()
                return
            }
            if CommandLine.arguments.contains("handsfree-voice") {
                try await Checks.handsFreeVoice()
                return
            }
            if CommandLine.arguments.contains("brief-voice") {
                try await Checks.briefVoice()
                return
            }
            if CommandLine.arguments.contains("desktop-demo") {
                try await Checks.desktopDemo()
                return
            }
            if CommandLine.arguments.contains("eval") {
                try await Checks.textFlows()
                return
            }
            if CommandLine.arguments.contains("realtime") {
                try await Checks.liveConversation()
                return
            }
            if CommandLine.arguments.contains("rehearsal") {
                try await Checks.rehearse()
                return
            }
            if CommandLine.arguments.contains("benchmark") {
                try Checks.benchmark()
                return
            }
            if CommandLine.arguments.contains("terra") {
                let planner = Terra()
                defer { planner.close() }
                try await Checks.exercise(planner)
                try await Checks.exercise(planner)
                return
            }
            if CommandLine.arguments.contains("voice") {
                try await Checks.voiceCheck()
                return
            }
            if CommandLine.arguments.contains("smoke") {
                try await Checks.smoke()
                return
            }
            try await Checks.offline()
            print("Offline checks passed")
        }
    }
#endif

@MainActor final class FakeSpeech: SpeechInput {
    var emit: ((SpeechEvent) -> Void)?
    var denied = false
    var finished = false
    func start(_ handler: @escaping (SpeechEvent) -> Void) async throws {
        if denied { throw Failure("Microphone denied") }
        finished = false
        emit = handler
        handler(.ready)
    }
    func finish() { finished = true }
    func cancel() {}
}

@MainActor enum Checks {
    static func check(_ value: @autoclosure () throws -> Bool, file: String = #fileID, line: Int = #line)
        throws
    {
        guard try value() else { throw Failure("Check failed at \(file):\(line)") }
    }

    static func smoke(command: String = "open Calculator") async throws {
        _ = NSApplication.shared
        let panel = CommandPanel()
        let state = Controller()
        let view = NSHostingView(rootView: Widget(state: state))
        view.sizingOptions = [.minSize, .intrinsicContentSize, .maxSize]
        panel.contentView = view
        panel.setContentSize(view.fittingSize)
        panel.makeKeyAndOrderFront(nil)
        try check(panel.isVisible)
        panel.orderOut(nil)
        try check(!panel.isVisible)
        panel.makeKeyAndOrderFront(nil)
        try check(panel.isVisible)
        let height = panel.frame.height
        state.status = String(repeating: "A longer message for the panel. ", count: 10)
        try await Task.sleep(for: .milliseconds(150))
        print("Panel sizes", height, panel.frame.height, view.fittingSize)
        try check(panel.frame.height > height && panel.frame.width >= 500)
        panel.orderOut(nil)
        let action = try Commands.parse(command)!
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
            do {
                try Desktop.perform(action, on: nil) { error in
                    if let error { continuation.resume(throwing: error) } else { continuation.resume() }
                }
            } catch { continuation.resume(throwing: error) }
        }
        print("Panel hide/reopen and Calculator launch passed")
    }

    static func rejects(file: String = #fileID, line: Int = #line, _ work: () throws -> Void) throws {
        do { try work() } catch { return }
        throw Failure("Expected rejection at \(file):\(line)")
    }

    static func offline() async throws {
        try await liveBrowserChecks()
        try await browserLifecycle()
        try await computerUseChecks()
        try await briefingChecks()
        let browser = "Open a new browser tab and go to google.com."
        try check(try Commands.parse(browser)?.description == "Open https://google.com")

        for phrase in [
            "open Calculator!", "Please open Calculator.", "Open Calculator, please.",
            "Can you open Calculator?", "Launch Calculator",
        ] {
            try check(try Commands.parse(phrase) == .launch("Calculator"))
        }
        try check(try Commands.parse("please scroll down.") == .scroll(up: false))
        try check(try Commands.parse("type Hello, please!") == .type("Hello, please!"))
        try check(try Commands.parse("Please type Hello.") == .type("Hello."))
        try check(try Commands.parse("SCROLL down") == .scroll(up: false))
        try check(try Commands.parse("type Hello  World") == .type("Hello  World"))
        for key in Key.allCases { try check(try Commands.parse(key.rawValue) == .key(key)) }
        for ignored in [
            "don't scroll down", "do not open Mail", "enter then tab", "not up", "scroll up and down",
        ] {
            try check(try Commands.parse(ignored) == nil)
        }
        for blocked in [
            "open /tmp", "open https://example.org", "open Mail then Safari", "type a\nb", "type a\u{202e}",
        ] {
            try rejects { _ = try Commands.parse(blocked) }
        }
        let state = Controller()
        state.front = { nil }
        var sent: [Action] = []
        state.perform = { action, _, _, done in
            sent.append(action)
            done(nil)
        }
        state.input = "scroll up"
        state.submit()
        try check(sent == [.scroll(up: true)])
        state.endEditing = { [weak state] in state?.stop() }
        state.input = "zoom out"
        state.submit()
        try check(sent.count == 1)
        state.endEditing = {}
        let speech = FakeSpeech()
        state.speech = speech
        try check(state.talkTitle == "Unmute")
        state.voice()
        try check(state.preparing && state.talkTitle == "Mute")
        try await until { speech.emit != nil }
        try check(state.talkTitle == "Mute" && state.recording)
        let late = speech.emit
        try check(late != nil)
        late?(.partial("enter"))
        state.stop()
        late?(.final("enter"))
        try check(sent.count == 1)
        speech.emit = nil
        state.voice()
        try await until { speech.emit != nil }
        state.voice()
        try check(!state.listening && state.talkTitle == "Unmute")
        speech.emit?(.final("zoom in"))
        try check(sent.count == 1)
        state.voice()
        try await until { state.recording }
        let first = speech.emit!
        first(.final("zoom in"))
        first(.final("zoom in"))
        try check(sent == [.scroll(up: true), .key(.zoomIn)])
        state.pauseDelay = .milliseconds(5)
        for phrase in ["zoom out", "Open Calculator", "press left"] {
            try await until { state.recording }
            let emit = speech.emit!
            let count = sent.count
            emit(.partial(phrase))
            try await until { !state.recording }
            try check(state.listening && sent.count == count)
            emit(.final(phrase))
            emit(.final(phrase))
            try check(sent.count == count + 1 && state.listening)
        }
        try await until { state.recording }
        speech.emit?(.final("zoom out"))
        try check(sent.count == 6 && sent.last == .key(.zoomOut))
        try await until { state.recording }
        speech.emit?(.partial("What can you see?"))
        try await until { !state.recording }
        speech.emit?(.final("What can you see?"))
        try check(state.listening && state.status.contains("Terra") && sent.count == 6)
        state.stop()
        try Terra.verifyTools(["data": [JSON]()], disabled: [])
        let disabled: JSON = ["name": "fixture", "runtimeStatus": "disabled", "tools": JSON()]
        try Terra.verifyTools(["data": [disabled]], disabled: ["fixture"])
        try rejects { try Terra.verifyTools(["data": [disabled]], disabled: []) }
        try rejects {
            try Terra.verifyTools(
                ["data": [["name": "fixture", "runtimeStatus": "connected", "tools": JSON()]]],
                disabled: ["fixture"])
        }
        try rejects { try Terra.verifyTools(["data": [JSON](), "nextCursor": "more"], disabled: []) }
        speech.denied = true
        state.voice()
        try await until { !state.listening }
        try check(!state.listening && state.status == "Microphone denied")
        try check(state.talkTitle == "Unmute" && !state.preparing)
        state.input = "open /tmp"
        state.submit()
        try check(state.input == "open /tmp" && sent.count == 6)
        state.input = "open Calculator"
        state.perform = { _, _, _, done in done(Failure("Launch denied")) }
        state.submit()
        try check(state.input == "open Calculator" && state.status == "Launch denied")
        var hidden = false
        state.hidePanel = { hidden = true }
        let id = state.operation
        state.hide()
        try check(hidden && id != state.operation)
        try await realtimeChecks()
        try await calendarChecks()
        try await adversarial()
        try await browserChecks()
        try await intentChecks()
        try await conversationChecks()
        try await handsFree()
        try await visual()
        try terraChecks()
    }
}
