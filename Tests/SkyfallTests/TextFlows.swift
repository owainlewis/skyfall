import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    /// Exercise the production session and control policy without granting a model
    /// control over a user's real tabs. Every desktop effect has a test double.
    static func textFlows() async throws {
        guard let key = Realtime.parseKey(try String(contentsOfFile: ".env", encoding: .utf8)) else {
            throw Failure("Set OPENAI_API_KEY in the project .env")
        }
        let session = Realtime(textOnly: true)
        let sky = Controller()
        defer { sky.stop() }
        let chrome = Target(pid: 1001, name: "Google Chrome")
        let calculator = Target(pid: 1002, name: "Calculator")
        let chromeURL = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        let field = AXUIElementCreateApplication(getpid())
        var app = Target(pid: 1000, name: "Finder")
        var tabs = ["Unrelated tab"]
        var selected = 0
        var visits = [URL]()
        var scrolls = 0
        var display = ""
        var actions = [Action]()
        var resultOf: String?
        sky.calculator.read = { _ in .init(input: display.isEmpty ? "0" : display, previous: resultOf) }
        sky.calculator.type = { codes, target in
            guard target == calculator, codes == CalculatorInput.keys("1+1") else {
                throw Failure("Unexpected keys")
            }
            actions.append(.type("1+1"))
            display = "1+1"
        }
        sky.calculator.equals = { target, expected in
            guard target == calculator, expected.input == display, display == "1+1" else {
                throw Failure("Unexpected equals")
            }
            resultOf = display
            display = "2"
        }
        var query = ""
        sky.isSearchField = { target, _ in
            target == chrome && tabs[selected] == "Google" && query.isEmpty
        }
        sky.front = { app }
        sky.focused = { _ in field }
        sky.currentWindow = {
            Window(target: $0, number: 1, bounds: CGRect(x: 0, y: 0, width: 800, height: 600))
        }
        sky.isBrowser = { $0 == chrome }
        sky.isCalculator = { $0 == calculator }
        sky.installedBrowser = { $0 == chrome.name ? chromeURL : nil }
        sky.openBrowser = { url, browser in
            guard browser == chromeURL else { throw Failure("Wrong browser") }
            app = chrome
            if let url {
                visits.append(url)
                tabs.append(url.path == "/search" ? "Swift programming language - Google Search" : "Google")
                selected = tabs.count - 1
            }
            return app
        }
        sky.perform = { action, target, approval, done in
            actions.append(action)
            switch action {
            case .key(.newTab) where target == chrome:
                tabs.append("New Tab")
                selected = tabs.count - 1
            case .scroll(up: false) where target == chrome: scrolls += 1
            case .type(let text) where target == chrome && approval?.searchOnly == true:
                query = text
            case .switchTab(let name) where target == chrome: selected = try BrowserTabs.index(name, in: tabs)
            case .key(.closeTab) where target == chrome && approval != nil && selected > 0:
                tabs.remove(at: selected)
                selected -= 1
            case .launch(let name) where name == "Calculator": app = calculator
            default: throw Failure("Unexpected input: " + action.description)
            }
            done(nil)
        }
        func waitForTurn(_ label: String) async throws {
            for _ in 0..<600 {
                guard sky.live != nil else { throw Failure(sky.status) }
                if (session.phase == .listening && !sky.busy)
                    || (sky.busy && !sky.openingBrowser && !sky.planning && !sky.runningLocal)
                {
                    return
                }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw Failure("Timed out in " + label)
        }
        func turn(_ text: String, confirm: Bool = false, verify: () -> Bool) async throws {
            guard !sky.micOn, session.phase == .listening, !sky.busy else {
                throw Failure("Session not ready")
            }
            let count = actions.count
            sky.input = text
            sky.sendText()
            try await waitForTurn(text)
            if confirm {
                guard let approval = sky.submission, actions.count == count else {
                    throw Failure("Expected one outstanding confirmation for " + text + " · " + sky.status)
                }
                sky.enter(approval.id)
                sky.enter(approval.id)
                try await waitForTurn(text)
            }
            guard !sky.busy, !sky.micOn, verify() else {
                throw Failure(
                    "Failed: " + text + " · " + sky.status + " · " + (session.lines.last?.text ?? ""))
            }
            print("PASS", text)
        }
        sky.connect(session)
        session.start(key: key)
        try await waitForTurn("setup")
        try await turn("Open Google Chrome") { app == chrome && tabs.count == 1 }
        try await turn("Go to google.com") { visits.first?.host == "google.com" }
        try await turn("Type swift programming in the Google search bar") {
            query.lowercased() == "swift programming" && sky.submission == nil
        }
        try await turn("Close this tab", confirm: true) { tabs == ["Unrelated tab"] }
        try await turn("Open a new tab") { tabs.count == 2 && selected == 1 }
        try await turn("Search Google for Swift programming language") {
            guard visits.count == 2, let url = visits.last, url.host == "www.google.com" else {
                return false
            }
            return URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems?.first?.value
                == "Swift programming language"
        }
        try await turn("Scroll down the page") { scrolls == 1 }
        try await turn("Switch to the New Tab tab") { selected == 1 }
        try await turn("Switch to the Swift programming language tab") { selected == 2 }
        try await turn("Do not close this tab") { tabs.count == 3 && selected == 2 }
        try await turn("Close this tab", confirm: true) { tabs == ["Unrelated tab", "New Tab"] }
        try await turn("Open Calculator") { app == calculator }
        try await turn("Put 1+1 into calculator") { display == "1+1" }
        try await turn("Press Enter") { display == "2" }
        let before = actions.count
        sky.input = "Tell me about the piano"
        sky.sendText()
        sky.stop()
        try await Task.sleep(for: .milliseconds(250))
        try check(actions.count == before && session.lines.isEmpty && !sky.micOn)
        print("PASS stop during request. Desktop simulated, microphone off.")
    }
}
