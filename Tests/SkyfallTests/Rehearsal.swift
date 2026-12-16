import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    // Synthetic input only. Never record a microphone, capture a screen or deliver events.
    static func rehearse() async throws {
        let terra = Terra()
        defer { terra.close() }
        let app = Target(pid: 1, name: "Safari")
        var context = Conversation()
        func plan(_ phrase: String, image: Data? = nil) async throws -> Proposal {
            let request = PlanRequest(prompt: try context.prompt(phrase, in: app), png: image)
            let start = ContinuousClock.now
            let task = Task { try await terra.plan(request) }
            let timeout = Task {
                try await Task.sleep(for: .seconds(40))
                task.cancel()
            }
            defer { timeout.cancel() }
            let raw = try await task.value
            let proposal =
                try image == nil
                ? Proposal.decodeText(raw)
                : Proposal.decode(raw, bounds: CGRect(x: 0, y: 0, width: 800, height: 400))
            print(phrase, proposal, start.duration(to: .now))
            return proposal
        }
        let examples: [(String, Action)] = [
            ("Open browser", .browser(.open)),
            ("Go to YouTube dot com", .browser(.visit("youtube.com"))),
            ("Search for Claude videos", .browser(.search("claude videos", nil))),
            ("Scroll down the page", .scroll(up: false)),
            ("Close this tab", .key(.closeTab)),
            ("Open a new browser tab and go to YouTube", .browser(.visit("youtube.com"))),
            ("Open Calculator", .launch("Calculator")),
            ("Open VS Code code", .launch("Visual Studio Code")),
        ]
        var failed = [String]()
        let controller = Controller(planner: terra)
        defer { controller.stop() }
        controller.front = { app }
        controller.currentWindow = { _ in
            Window(target: app, number: 1, bounds: CGRect(x: 0, y: 0, width: 800, height: 400))
        }
        controller.isBrowser = { _ in true }
        controller.focused = { _ in AXUIElementCreateApplication(app.pid) }
        let speech = FakeSpeech()
        controller.speech = speech
        var visits = [String]()
        var sent = [Action]()
        controller.openBrowser = { url, _ in
            visits.append(url?.absoluteString.lowercased() ?? "browser")
            return app
        }
        controller.perform = { action, _, _, done in
            if case .launch(let name) = action {
                guard
                    let canonical = ["Calculator", "Visual Studio Code"].first(where: {
                        $0.caseInsensitiveCompare(name) == .orderedSame
                    })
                else { throw Desktop.AppNotFound() }
                sent.append(.launch(canonical))
            } else {
                sent.append(action)
            }
            done(nil)
        }
        controller.useTerra = true
        controller.voice()
        func say(_ phrase: String) async throws {
            let path = ".build/rehearsal.aiff"
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/usr/bin/say")
            process.arguments = ["-o", path, phrase]
            try process.run()
            process.waitUntilExit()
            try check(process.terminationStatus == 0)
            try await until { controller.recording }
            speech.finished = false
            let text = try await transcribe(path, listening: speech)
            speech.emit?(.final(text))
        }
        for (phrase, expected) in examples {
            try await say(phrase)
            if expected == .launch("Visual Studio Code") {
                let start = ContinuousClock.now
                while controller.planning && start.duration(to: .now) < .seconds(42) {
                    try await Task.sleep(for: .milliseconds(20))
                }
                guard controller.launchReview?.name == "Visual Studio Code" else {
                    throw Failure(controller.status)
                }
                print("Terra resolved VS Code in", start.duration(to: .now))
                controller.approveLaunch(controller.operation)
            }
            if expected == .key(.closeTab) {
                try check(controller.submission != nil && sent == [.scroll(up: false)])
                controller.enter(controller.operation)
            }
            try await until { controller.recording }
        }
        controller.voice()
        try check(!controller.micOn && !controller.listening)
        try check(
            visits == [
                "browser", "https://youtube.com",
                "https://www.youtube.com/results?search_query=claude%20videos", "https://youtube.com",
            ])
        try check(
            sent == [
                .scroll(up: false), .key(.closeTab), .launch("Calculator"), .launch("Visual Studio Code"),
            ])
        let chrome = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        controller.installedBrowser = { $0 == "Google Chrome" ? chrome : nil }
        var drafts = [URL]()
        controller.openBrowser = { url, selected in
            guard let url, url.host == "calendar.google.com", selected == chrome else {
                throw Failure("Unexpected calendar target")
            }
            drafts.append(url)
            return app
        }
        func calendarTurn(_ phrase: String) async throws {
            try await say(phrase)
            let start = ContinuousClock.now
            while controller.planning && start.duration(to: .now) < .seconds(42) {
                try await Task.sleep(for: .milliseconds(20))
            }
            print(controller.status, start.duration(to: .now))
        }
        controller.voice()
        try await calendarTurn("Open Chrome and create an event in my calendar")
        guard controller.status.contains("?"), drafts.isEmpty else {
            throw Failure("Missing calendar question")
        }
        try await calendarTurn("Tomorrow at ten thirty A M, call it Project check in")
        guard case .calendar(let draft) = controller.browserReview?.command,
            draft.title.lowercased().contains("project"), draft.minutes == 30,
            Calendar.current.isDateInTomorrow(draft.start),
            Calendar.current.component(.hour, from: draft.start) == 10,
            Calendar.current.component(.minute, from: draft.start) == 30, drafts.isEmpty
        else { throw Failure("Incorrect calendar draft") }
        controller.approveBrowser(controller.operation)
        try await until { controller.recording }
        try check(drafts.count == 1)
        controller.stop()
        if case .answer = try await plan("Don't create a calendar event.") {
        } else {
            failed.append("calendar negation")
        }
        if case .act(.browser(.search(let query, .youtube))) = try await plan(
            "Show me some piano tutorials over on YouTube"), query.lowercased().contains("piano")
        {
        } else {
            failed.append("search")
        }
        if case .answer = try await plan("Don't close the tab.") {} else { failed.append("negation") }
        if case .answer = try await plan("Tell me briefly about the piano.") {
        } else {
            failed.append("answer")
        }
        if try await plan("What can you see?") != .observe { failed.append("observe") }
        context.remember("What can you see?", outcome: "One red rectangle toward the upper right.", in: app)
        if try await plan("Click that one.") != .observe { failed.append("reference") }
        if case .act(.click(let p)) = try await plan("Click that one.", image: sample().png),
            (500..<700).contains(p.x), (40..<160).contains(p.y)
        {
        } else {
            failed.append("click")
        }
        guard failed.isEmpty else { throw Failure("Rehearsal failures: " + failed.joined(separator: ", ")) }
        print("Rehearsal passed")
    }
}
