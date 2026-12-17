import AppKit
import Carbon

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func verifyBrowserInput() async throws {
        // An Electron editor may expose its focused field only after the
        // accessibility tree has been requested. Never type on a stale reply.
        let state = Controller()
        let slack = Target(pid: 555, name: "Slack")
        state.front = { slack }
        state.currentWindow = { Window(target: $0, number: 1, bounds: .zero) }
        var requests = 0
        var ready = false
        let editor = AXUIElementCreateApplication(getpid())
        state.editable = { _ in true }
        state.prepareEditor = { _ in
            requests += 1
            return true
        }
        state.focused = { _ in
            guard ready else { throw Failure("No focus") }
            return editor
        }
        var sends = 0
        state.perform = { action, target, binding, done in
            try check(action == .type("draft") && target == slack && binding?.focus == editor)
            sends += 1
            done(nil)
        }
        state.input = "type draft"
        state.submit()
        try check(requests == 1 && sends == 0)
        try await Task.sleep(for: .milliseconds(55))
        ready = true
        try await until { state.submission != nil }
        state.enter(state.operation)
        try check(sends == 1)
        ready = false
        state.input = "type draft"
        state.submit()
        state.stop()
        ready = true
        try await Task.sleep(for: .milliseconds(100))
        try check(sends == 1 && state.submission == nil)
        typealias Edit = BrowserInput.Edit
        let empty = Edit(value: "", range: nil)
        var typed = ""
        try await BrowserInput.typeVerified("C++ 🐦", initial: empty) {
            Edit(value: typed, range: nil)
        } send: {
            typed.append($0)
        }
        try check(typed == "C++ 🐦")
        for changed in [false, true] {
            typed = ""
            var failed = false
            do {
                try await BrowserInput.typeVerified("hello", initial: empty) {
                    if changed && !typed.isEmpty { throw Window.changed }
                    return empty
                } send: {
                    typed.append($0)
                }
            } catch { failed = true }
            try check(failed && typed == "h")
        }
        typed = ""
        do {
            try await BrowserInput.typeVerified("hello", initial: empty) {
                Edit(value: "different", range: nil)
            } send: {
                typed.append($0)
            }
        } catch {}
        try check(typed.isEmpty)
    }

    static func browserChecks() async throws {
        try check(try Commands.parse("Open browser tab") == .key(.newTab))
        try check(BrowserInput.pageKey(up: false) == kVK_PageDown)
        try check(BrowserInput.pageKey(up: true) == kVK_PageUp)
        for phrase in [
            "Type C++", "Please put C++ in the search box.", "Enter C++ into the Google search bar",
        ] {
            try check(BrowserInput.explicitInsertion("C++", in: phrase))
        }
        for phrase in [
            "Don't type C++", "Type C++ and submit", "Type C", "Do you like C++?", "Type C++ in Mail",
        ] {
            try check(!BrowserInput.explicitInsertion("C++", in: phrase))
        }
        try check(
            BrowserInput.explicitInsertion("no country for old men", in: "Type no country for old men."))
        let page = URL(string: "https://www.google.com/")!
        try check(BrowserInput.googleSearch(page, label: "Search", role: "AXComboBox"))
        try check(!BrowserInput.googleSearch(page, label: "Password", role: "AXTextField"))
        try check(!BrowserInput.googleSearch(page, label: "Search", role: "AXSecureTextField"))
        for bad in [
            "http://www.google.com", "https://google.com.example.org", "https://google.com:8443",
            "https://google.com@other.org", "https://accounts.google.com", "https://google.com/forms",
        ] {
            try check(!BrowserInput.googleSearch(URL(string: bad)!, label: "Search", role: "AXComboBox"))
        }
        try check(BrowserInput.expectedValue(before: "", range: nil, text: "Swift") == "Swift")
        try check(BrowserInput.expectedValue(before: "old", range: nil, text: "Swift") == nil)
        try check(
            BrowserInput.expectedValue(before: "", range: CFRange(location: NSNotFound, length: 0), text: "a")
                == nil)
        try check(
            BrowserInput.expectedValue(before: "🐦old", range: CFRange(location: 2, length: 3), text: "new")
                == "🐦new")
        try check(
            BrowserInput.expectedValue(before: "🐦old", range: CFRange(location: 1, length: 1), text: "new")
                == nil)
        try check(
            BrowserInput.expectedValue(before: "a", range: CFRange(location: 1, length: .max), text: "new")
                == nil)

        try await verifyBrowserInput()
        for phrase in ["open browser", "Open my browser.", "Open the browser!"] {
            try check(try Commands.parse(phrase) == .browser(.open))
        }
        for phrase in [
            "Go to youtube.com.", "Go to YouTube dot com", "Open youtube.com in a new tab",
            "Open a new browser tab and go to youtube.com.", "Open a new browser tab and go to YouTube.",
            "Open YouTube",
        ] {
            try check(try Commands.parse(phrase) == .browser(.visit("youtube.com")))
        }
        for phrase in [
            "go to 127.0.0.1", "open file:///tmp", "go to user@site.org", "go to google.com and open Mail",
            "go to a.com/path", "visit -bad.com", "go to a.com:8000", "go to a.com?secret=x", "go to a..com",
            "go to localhost",
        ] {
            try rejects { _ = try Commands.parse(phrase) }
        }
        try check(try Commands.parse("don't go to youtube.com") == nil)
        try check(try Commands.parse("type Go to youtube.com.") == .type("Go to youtube.com."))
        let google = BrowserCommand.search("C++ & Swift #1", nil).destination(previous: nil)
        try check(
            google.url?.absoluteString == "https://www.google.com/search?q=C%2B%2B%20%26%20Swift%20%231")
        let fixture = Fixture()
        let state = Controller(planner: fixture)
        let speech = FakeSpeech()
        let browser = Target(pid: 123, name: "Test Browser")
        var target = Target(pid: 456, name: "Initial")
        var visits = [URL?]()
        var hidden = 0
        state.hidePanel = { hidden += 1 }
        state.front = { target }
        state.speech = speech
        state.pauseDelay = .milliseconds(5)
        state.openBrowser = { url, _ in
            visits.append(url)
            target = browser
            return browser
        }
        state.perform = { _, _, _, _ in throw Failure("Unexpected native input") }
        state.currentWindow = { _ in throw Failure("Unexpected capture") }
        state.voice()
        for (index, phrase) in ["Open browser.", "Go to YouTube.com.", "Search for Piano lessons."]
            .enumerated()
        {
            try await until { state.recording }
            let emit = speech.emit!
            emit(.partial(phrase))
            try await until { !state.recording }
            try check(visits.count == index && state.listening)
            emit(.final(phrase))
            emit(.final(phrase))
            try await until { visits.count == index + 1 }
        }
        try await until { state.recording }
        try check(
            visits.map { $0?.absoluteString } == [
                nil, "https://youtube.com", "https://www.youtube.com/results?search_query=Piano%20lessons",
            ])
        speech.emit?(.partial("Go to example.com"))
        state.stop()
        speech.emit?(.final("Go to example.com"))
        try await Task.sleep(for: .milliseconds(20))
        try check(!state.listening && visits.count == 3)
        state.voice()
        try await until { state.recording }
        speech.emit?(.partial("Go to example.com"))
        try await until { !state.recording }
        speech.emit?(.final("press enter"))
        try check(state.submission == nil && !state.listening && visits.count == 3)
        var release: CheckedContinuation<Target, Never>?
        state.openBrowser = { _, _ in await withCheckedContinuation { release = $0 } }
        state.voice()
        try await until { state.recording }
        speech.emit?(.final("Open browser"))
        try await until { release != nil }
        state.stop()
        release?.resume(returning: browser)
        try await Task.sleep(for: .milliseconds(10))
        try check(!state.supervised)
        state.perform = { action, _, _, done in
            guard action == .launch("Antigravity") else { throw Failure("Expected launch") }
            done(nil)
        }
        state.voice()
        try await until { state.recording }
        speech.emit?(.partial("Can you open Antigravity?"))
        try await until { !state.recording }
        speech.emit?(.final("Can you open Antigravity?"))
        try check(hidden == 0 && state.listening && state.status.contains("Antigravity"))
        state.stop()
        state.openBrowser = { _, _ in browser }
        state.input = "go to youtube.com"
        state.submit()
        try await until { !state.openingBrowser }
        try check(hidden == 0 && state.status.contains("youtube.com"))
        visits = []
        let named = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        state.installedBrowser = { $0 == "Google Chrome" ? named : nil }
        target = Target(pid: 456, name: "Initial")
        state.openBrowser = { url, selected in
            try check(selected == named)
            visits.append(url)
            target = browser
            return browser
        }
        state.useTerra = true
        state.voice()
        try await until { state.recording }
        speech.emit?(.final("Open Google Chrome."))
        try await until { state.recording }
        fixture.response = #"{"action":"answer","text":"Test response."}"#
        speech.emit?(.final("Tell me about browsers"))
        try await until { state.recording && state.status.contains("Test response") }
        speech.emit?(.final("Go to YouTube.com."))
        try await until { state.recording }
        try check(visits.map { $0?.absoluteString } == [nil, "https://youtube.com"] && hidden == 0)
        state.useTerra = false
        try await until { state.recording }
        try check(state.conversation.isEmpty)
        speech.emit?(.final("Search for jazz"))
        try await until { state.recording }
        try check(visits.last??.host == "www.youtube.com")
        state.stop()
    }
    static func intentChecks() async throws {
        let fixture = Fixture()
        let state = Controller(planner: fixture)
        state.front = { nil }
        var visits = [URL?]()
        state.openBrowser = { url, _ in
            visits.append(url)
            return Target(pid: 1, name: "Browser")
        }
        state.capture = { _ in throw Failure("Unexpected capture") }
        let phrase = "Find some piano lessons over on YouTube"
        fixture.response = #"{"action":"search","site":"youtube","query":"piano lessons"}"#
        state.input = phrase
        state.submit()
        let id = state.operation
        try check(fixture.calls == 0 && state.textOffer != nil)
        state.askTerra(id)
        try await until { state.browserReview != nil }
        try check(fixture.calls == 1 && fixture.textOnly && fixture.last == phrase && visits.isEmpty)
        state.approveBrowser(UUID())
        try check(visits.isEmpty)
        state.approveBrowser(id)
        state.approveBrowser(id)
        try await until { visits.count == 1 }
        try check(visits[0]?.absoluteString == "https://www.youtube.com/results?search_query=piano%20lessons")
        for raw in [
            #"{"action":"visit","host":"file:///tmp"}"#, #"{"action":"visit","host":"foo.com@bad.com"}"#,
            #"{"action":"visit","host":"example.org/path"}"#, #"{"action":"shell","text":"whoami"}"#,
            #"{"action":"search","site":"user","query":"x"}"#,
            #"{"action":"type","text":"test"}"#, #"{"action":"click","x":1,"y":1}"#,
        ] { try rejects { _ = try Proposal.decodeText(raw) } }
        try rejects { _ = try Proposal.decode(fixture.response, bounds: .zero) }
        try check(
            try Proposal.decodeText(#"{"action":"visit","host":"example.com"}"#)
                == .act(.browser(.visit("example.com"))))
        state.input = phrase
        state.submit()
        state.askTerra(state.operation)
        try await until { state.browserReview != nil }
        let stale = state.operation
        state.stop()
        state.approveBrowser(stale)
        try check(!state.supervised && visits.count == 1)
    }
    static func conversationChecks() async throws {
        let fixture = Fixture()
        let state = Controller(planner: fixture)
        let target = Target(pid: 42, name: "Example")
        let window = Window(target: target, number: 1, bounds: CGRect(x: 0, y: 0, width: 400, height: 200))
        var hides = 0
        state.hidePanel = { hides += 1 }
        let field = AXUIElementCreateApplication(42)
        var sent = [Action]()
        var spoken = [String]()
        state.front = { target }
        state.currentWindow = { _ in window }
        state.focused = { _ in field }
        state.isBrowser = { _ in true }
        state.perform = { action, _, _, done in
            if case .launch(let app) = action, app != "Visual Studio Code" { throw Desktop.AppNotFound() }
            sent.append(action)
            done(nil)
        }
        state.capture = { _ in Frame(window: window, focus: field, snapshot: try pixels(1)) }
        state.speak = { spoken.append($0) }
        state.input = "Scroll down the page."
        state.submit()
        try check(sent == [.scroll(up: false)])
        state.input = "Close this tab."
        state.submit()
        try check(sent.count == 1 && state.submission != nil)
        state.enter(state.operation)
        try check(sent.last == .key(.closeTab))
        state.useTerra = true
        fixture.response = #"{"action":"answer","text":"A language model predicts tokens."}"#
        state.input = "Open a tab and look for a short piano tutorial"
        state.submit()
        try await until { !state.planning }
        try check(fixture.last.contains("piano tutorial"))
        state.input = "Tell me about language models."
        state.submit()
        try await until { !state.planning }
        try check(spoken.isEmpty && state.status.contains("tokens"))
        state.speakReplies = true
        state.input = "How do they do it?"
        state.submit()
        try await until { !state.planning }
        try check(fixture.last.contains("language models") && spoken.count == 1)
        fixture.response = #"{"action":"observe"}"#
        state.input = "Which video looks useful?"
        state.submit()
        try await until { !state.planning }
        try check(fixture.textOnly && state.sharing != nil)
        fixture.response = #"{"action":"answer","text":"First is Test Video."}"#
        state.share(state.operation)
        try await until { !state.planning }
        fixture.response = #"{"action":"observe"}"#
        state.input = "Open the first one"
        state.submit()
        try await until { !state.planning }
        try check(fixture.last.contains("Test Video") && state.sharing != nil)
        fixture.response = #"{"action":"click","x":500,"y":500}"#
        state.share(state.operation)
        try await until { state.review != nil }
        try check(fixture.last.contains("Test Video") && sent.count == 2)
        state.stop()
        fixture.response = #"{"action":"launch","name":"Visual Studio Code"}"#
        state.input = "Open VS Code code"
        state.submit()
        try await until { !state.planning }
        try check(!fixture.last.contains("Test Video") && state.launchReview != nil)
        state.approveLaunch(state.operation)
        try check(sent.last == .launch("Visual Studio Code") && hides == 0)
        state.hide()
        try check(hides == 1)
        try rejects { _ = try Proposal.decodeText(#"{"action":"launch","name":"/tmp/bad"}"#) }
        try rejects { _ = try Proposal.decodeText(#"{"action":"navigate","command":"enter"}"#) }
    }
}
