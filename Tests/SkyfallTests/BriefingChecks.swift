import Foundation
import Security

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func briefingChecks() async throws {
        let sop = """
            ## Every morning
            1. Recommend the one piece to finish today. Use Airtime’s weekly schedule, open slots and Writing items, plus due commitments in Linear.
            2. List blockers. Leave out routine activity and daily stats.
            ## Weekly review
            Never use this section for the morning.
            """
        let business = """
            # Test Co
            [Dashboard](https://eu.posthog.com/project/123/dashboard/99)
            ## Priorities
            1. **Content.** Aim for 2 YouTube videos per week.
            ## Goals
            """
        let rules = try BriefRules(business: business, daily: sop, workflow: nil)
        try check(rules.project == "123" && rules.name == "Test Co")
        try check(rules.matches("Run my morning briefing."))
        for text in [
            "don't run my morning briefing", "type run my morning briefing", "morning briefing and quit",
            "what is a morning briefing?",
        ] {
            try check(!rules.matches(text))
        }
        try rejects { _ = try BriefRules(business: business, daily: "", workflow: nil) }
        try rejects {
            _ = try BriefRules(
                business: business, daily: sop, workflow: "# Bad\n## Say\n- Go\n## Steps\n1. shell.exec")
        }
        let now = ISO8601DateFormatter().date(from: "2026-03-29T23:10:00Z")!
        let dates = BriefDays(now)
        try check(
            dates.today == "2026-03-30" && dates.yesterday == "2026-03-29" && dates.previous == "2026-03-22")
        let calls = BriefClients(send: { request in
            try check(request.httpMethod == "POST")
            guard let data = request.httpBody,
                let body = try JSONSerialization.jsonObject(with: data) as? JSON
            else { throw Failure("No body") }
            switch request.url?.host {
            case "useairtime.com":
                let params = body["params"] as? JSON
                let week = params?["name"] as? String == "get_week"
                let raw =
                    week
                    ? #"{"days":[{"date":"2026-03-30","posts":[],"open_slots":["youtube"]}]}"#
                    : #"{"total":1,"items":[{"id":"i_test","title":"Demo","platform":"youtube","status":"Writing","date":null}]}"#
                return try JSONSerialization.data(withJSONObject: [
                    "result": ["content": [["type": "text", "text": raw]]]
                ])
            case "api.linear.app":
                return Data(
                    #"{"data":{"issues":{"nodes":[{"identifier":"GRA-8","title":"Check outline","url":"https://linear.app/example/issue/GRA-8","priority":2,"dueDate":"2026-03-30","state":{"name":"Review / Waiting"}}],"pageInfo":{"hasNextPage":false}}}}"#
                        .utf8)
            case "eu.posthog.com":
                return Data(#"{"results":[["2026-03-29",42,70],["2026-03-22",28,40]]}"#.utf8)
            default: throw Failure("Unexpected request")
            }
        })
        let keys = Dictionary(uniqueKeysWithValues: BriefSource.allCases.map { ($0, "fixture") })
        let result = try await calls.run(rules, keys: keys, now: now)
        try check(result.summary.contains("Demo") && result.summary.contains("Check outline"))
        try check(
            !result.summary.contains("42")
                && result.rows.contains { $0.text.contains("42") && $0.text.contains("14") })
        let partial = try await calls.run(rules, keys: [.airtime: "fixture"], now: now)
        try check(partial.summary.contains("Demo") && partial.rows.filter { $0.problem }.count == 2)

        let page = Data(
            #"""
            {"issues":[
              {"id":"ENG-42","title":"Ship it","url":"https://linear.app/example/issue/ENG-42","priority":{"value":1},"status":"Todo","statusType":"unstarted"},
              {"id":"GRA-1","title":"Already done","url":"https://linear.app/example/issue/GRA-1","priority":{"value":1},"dueDate":"2025-05-04","status":"Done","statusType":"completed"},
              {"id":"ENG-1","title":"Later","url":"https://linear.app/example/issue/ENG-1","priority":null,"status":"Backlog","statusType":"backlog"}
            ],"hasNextPage":false}
            """#.utf8)
        let fallback = BriefClients(connectedLinear: { try ConnectedLinear.decode(page).issues })
        let connected = try await fallback.run(rules, keys: [:], now: now)
        try check(connected.summary.contains("Urgent, Ship it.") && !connected.summary.contains("Plus"))
        try check(try BriefKeys.value(errSecItemNotFound, nil) == nil)
        try rejects { _ = try BriefKeys.value(errSecUserCanceled, nil) }
        try rejects { _ = try BriefKeys.value(errSecAuthFailed, nil) }
        let denied = try await fallback.run(
            rules, keys: [:], now: now, lookup: { _ in throw Failure("Keychain denied.") })
        try check(denied.rows.allSatisfy { $0.problem && $0.text == "Keychain denied." })
        let pipe = Pipe()
        try rejects {
            _ = try CodexPipe.read(pipe.fileHandleForReading, until: .now.advanced(by: .milliseconds(20)))
        }
        try pipe.fileHandleForWriting.write(contentsOf: Data([42]))
        try check(
            try CodexPipe.read(pipe.fileHandleForReading, until: .now.advanced(by: .seconds(2))) == Data([42])
        )
        let alias = try BriefRules(
            business: business, daily: sop,
            workflow: """
                # Morning
                ## Say
                - What's the plan
                ## Steps
                1. linear.commitments
                2. airtime.schedule
                """)
        try check(alias.matches("What's the plan?") && alias.sources == [.linear, .airtime])
        let broken = try await BriefClients(send: { _ in Data("{}".utf8) }).run(rules, keys: keys)
        try check(broken.rows.allSatisfy(\.problem) && !broken.summary.contains("No matching"))
        let missing = try await BriefClients(send: { _ in Data(#"{"results":[["2026-03-29",0]]}"#.utf8) })
            .run(rules, keys: [.posthog: "fixture"], now: now)
        try check(missing.rows.allSatisfy(\.problem))
        let controller = Controller()
        controller.loadBriefRules = { alias }
        controller.customBriefTrigger = { alias.matches($0) }
        controller.front = { nil }
        controller.perform = { _, _, _, _ in throw Failure("Unexpected desktop action") }
        var reads = 0
        var spoken = [String]()
        controller.speak = { spoken.append($0) }
        controller.fetchBrief = { _ in
            reads += 1
            return result
        }
        controller.input = "What's the plan?"
        controller.sendText()
        try await until { controller.brief != nil }
        try check(reads == 1 && spoken.isEmpty && controller.live == nil)
        let text = Realtime(textOnly: true)
        controller.connect(text)
        controller.input = "Run my morning briefing"
        controller.sendText()
        try check(!controller.briefing && reads == 1 && controller.input != "")
        let session = Realtime(audio: GeneratedVoice())
        controller.connect(session)
        func event(_ type: String, _ id: String) throws {
            try session.receive(["type": type, "item_id": id, "transcript": "Run my morning briefing."])
        }
        let final = "conversation.item.input_audio_transcription.completed"
        try event("input_audio_buffer.speech_started", "b")
        try event(final, "b")
        try check(reads == 1)
        try event("input_audio_buffer.committed", "b")
        try event("input_audio_buffer.committed", "b")
        try event(final, "b")
        try await until { !controller.briefing }
        try check(reads == 2 && spoken == [result.summary] && session.expected == nil)
        controller.fetchBrief = { _ in
            reads += 1
            try? await Task.sleep(for: .milliseconds(60))
            return result
        }
        try event("input_audio_buffer.speech_started", "c")
        try event("input_audio_buffer.committed", "c")
        try event(final, "c")
        try await until { reads == 3 }
        controller.stop()
        try await Task.sleep(for: .milliseconds(100))
        try check(controller.brief == nil && spoken.count == 1 && !controller.busy)
        let local = FakeSpeech()
        controller.speech = local
        controller.voice()
        try await until { controller.recording }
        local.emit?(.partial("Run my morning briefing"))
        try check(reads == 3)
        local.emit?(.final("Run my morning briefing"))
        try await until { reads == 4 && controller.recording }
        try check(spoken.count == 1 && controller.brief != nil)
        controller.stop()
    }

    // Live speech recognition, synthetic business results. No device or service credentials needed beyond Realtime.
    static func briefVoice() async throws {
        guard let key = Realtime.parseKey(try String(contentsOfFile: ".env", encoding: .utf8)) else {
            throw Failure("Missing Realtime key")
        }
        let repo = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .deletingLastPathComponent().appendingPathComponent("operations")
        let rules = try BriefRules.load(at: repo)
        try check(rules.sources == BriefSource.allCases && rules.project != nil && rules.contentFirst)
        let fixture = GeneratedVoice()
        let session = Realtime(audio: fixture)
        let state = Controller()
        state.front = { nil }
        state.loadBriefRules = { rules }
        var requests = 0
        var replies = 0
        state.fetchBrief = { _ in
            requests += 1
            return MorningBrief(name: "Test", summary: "Finish the sample video today.", rows: [])
        }
        state.speak = { _ in replies += 1 }
        state.connect(session)
        defer { state.stop() }
        session.start(key: key)
        func wait(_ predicate: () -> Bool) async throws {
            for _ in 0..<400 {
                if !state.micOn { throw Failure(state.status) }
                if predicate() { return }
                try await Task.sleep(for: .milliseconds(50))
            }
            throw Failure("Timed out waiting for the briefing.")
        }
        try await wait { fixture.input != nil }
        try await fixture.say("Run my morning briefing")
        try await wait { requests == 1 && !state.briefing }
        try check(session.expected == nil && replies == 1 && state.brief != nil && state.micOn)
        print(
            "PASS · operations context + daily-plan loaded, generated voice triggered exactly one local briefing and speech callback"
        )
        try await fixture.say("What is two plus two?")
        try await wait { fixture.output > 0 && session.phase == .listening }
        try check(requests == 1 && replies == 1)
        print("PASS · normal Realtime conversation resumed without a second briefing")
    }
}
