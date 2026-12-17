import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func calendarChecks() async throws {
        let model = Fixture()
        let controller = Controller(planner: model)
        let speech = FakeSpeech()
        let app = Target(pid: 42, name: "Finder")
        let chrome = URL(fileURLWithPath: "/Applications/Google Chrome.app")
        let request = "Open Chrome and create an event in my calendar"
        let reply = "Team sync tomorrow at 10:30 for 30 minutes."
        let json =
            #"{"action":"calendar","title":"Team sync + Q&A","start":"2099-04-12T10:30","minutes":"30","browser":"Google Chrome"}"#
        var visits = [URL]()
        var replies = [String]()
        controller.useTerra = true
        controller.speakReplies = true
        controller.speak = { replies.append($0) }
        controller.speech = speech
        controller.front = { app }
        controller.currentWindow = { _ in throw Failure("no window") }
        controller.installedBrowser = { $0 == "Google Chrome" ? chrome : nil }
        controller.openBrowser = { url, selected in
            guard let url, selected == chrome else { throw Failure("wrong browser") }
            visits.append(url)
            return app
        }
        controller.voice()
        try await until { controller.recording }
        speech.emit?(.failed("Speech ended unexpectedly"))
        try await until { controller.recording || !controller.micOn }
        try check(controller.micOn && controller.useTerra)
        model.held = true
        model.response = #"{"action":"answer","text":"What is the event name, day and start time?"}"#
        speech.emit?(.final(request))
        try await until { model.release != nil }
        controller.interrupted()
        try check(controller.planning)
        model.held = false
        model.release?.resume()
        model.release = nil
        try await until { controller.recording && replies.count == 1 }
        model.response = json
        speech.emit?(.final(reply))
        try await until { !controller.planning }
        try check(model.last.contains(request) && model.last.contains(reply))
        try check(controller.browserReview != nil && visits.isEmpty)
        let id = controller.operation
        controller.approveBrowser(id)
        controller.approveBrowser(id)
        try await until { controller.recording }
        try check(visits.count == 1)
        let url = visits[0]
        try check(
            url.scheme == "https" && url.host == "calendar.google.com" && url.path == "/calendar/r/eventedit")
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)!.queryItems!
        try check(items.first { $0.name == "text" }?.value == "Team sync + Q&A")
        try check(items.first { $0.name == "action" }?.value == "TEMPLATE")
        try check(items.first { $0.name == "dates" }?.value?.contains("Z/") == true)
        try check(!items.contains { $0.name == "add" } && url.absoluteString.contains("%2B"))
        try check(controller.micOn && controller.status.contains("Save"))
        speech.emit?(.final("Open Chrome and create an event at 10:30 tomorrow called standup"))
        try await until { controller.browserReview != nil }
        let pending = controller.operation
        controller.stop()
        controller.approveBrowser(pending)
        try check(visits.count == 1)
        var number: CGWindowID = 1
        controller.currentWindow = { target in Window(target: target, number: number, bounds: .zero) }
        controller.voice()
        try await until { controller.recording }
        speech.emit?(.final(request))
        try await until { controller.browserReview != nil }
        number = 2
        controller.approveBrowser(controller.operation)
        try await until { controller.recording }
        try check(visits.count == 1 && controller.status == Window.changed.message)
        let dropped = speech.emit
        dropped?(.failed("Audio stopped"))
        controller.stop()
        dropped?(.final(request))
        try await Task.sleep(for: .milliseconds(150))
        try check(!controller.micOn && !controller.listening && !controller.planning)
        controller.voice()
        for _ in 0..<4 {
            try await until { controller.recording }
            speech.emit?(.failed("Audio stopped"))
        }
        try check(!controller.micOn && controller.status.contains("Unmute") && visits.count == 1)

        let zone = TimeZone(identifier: "America/New_York")!
        for time in ["2026-03-08T02:30", "2026-11-01T01:30"] {
            try rejects {
                _ = try CalendarDraft(
                    title: "Meeting", start: time, minutes: "30", browser: "default", zone: zone)
            }
        }
        let draft = try CalendarDraft(
            title: "Meeting &add=extra", start: "2026-03-08T01:45", minutes: "30", browser: "default",
            zone: zone)
        try rejects { try draft.validateTime(now: draft.start, currentZone: zone) }
        try rejects { try draft.validateTime(now: .distantPast, currentZone: .gmt) }
        try draft.validateTime(now: .distantPast, currentZone: zone)
        let fields = URLComponents(url: draft.url!, resolvingAgainstBaseURL: false)!.queryItems!
        try check(fields.first { $0.name == "dates" }?.value == "20260308T064500Z/20260308T071500Z")
        try check(!fields.contains { $0.name == "add" })
        for (old, new) in [
            ("2099-04-12", "2099-02-29"), ("10:30", "25:17"), ("10:30", "10:30Z"),
            (#""minutes":"30""#, #""minutes":"-1""#),
            (#""minutes":"30""#, #""minutes":"1441""#),
            (#""minutes":"30""#, #""minutes":"30","minutes":"50""#),
            (#""minutes":"30""#, #""minutes":"30","add":"test""#),
            ("Google Chrome", "/tmp/path"), ("Team sync + Q&A", " "), ("calendar", "shell"),
        ] {
            try rejects { _ = try Proposal.decodeText(json.replacingOccurrences(of: old, with: new)) }
        }
    }
}
