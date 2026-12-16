import Foundation

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func computerUseChecks() async throws {
        let bridge = ComputerUse()
        bridge.start()
        defer { bridge.stop() }
        guard let id = bridge.sessionID?.uuidString else { throw Failure(bridge.status) }
        let client = Task.detached { try DesktopChannel.request([id, "next"]) }
        try await until { bridge.connected }
        let voice = Realtime(audio: GeneratedVoice())
        bridge.startVoice(voice, key: nil)
        try voice.receive(["type": "input_audio_buffer.speech_started", "item_id": "a"])
        try voice.receive(["type": "input_audio_buffer.committed", "item_id": "a"])
        try check(bridge.submit("visit google.com"))
        let response = try await client.value
        let receipt = try JSONDecoder().decode([String: String].self, from: Data(response.utf8))
        try check(receipt["request"] == "visit google.com" && receipt["tab"] == "new")
        let rid = receipt["id"] ?? ""
        let claim = try await Task.detached { try DesktopChannel.request([id, "claim", rid]) }.value
        try check(claim == "ready")
        let done = try await Task.detached {
            try DesktopChannel.request([id, "done", rid, "55", "visited"])
        }.value
        try check(done == "accepted" && bridge.tab == "55")
        let final = "conversation.item.input_audio_transcription.completed"
        try voice.receive(["type": final, "item_id": "a", "transcript": "stale"])
        try check(!bridge.busy)
        try voice.receive(["type": "input_audio_buffer.speech_started", "item_id": "b"])
        try voice.receive(["type": final, "item_id": "b", "transcript": "scroll down"])
        try check(!bridge.busy)
        try voice.receive(["type": "input_audio_buffer.committed", "item_id": "b"])
        try check(bridge.busy && voice.expected == nil)
        let spoken = try bridge.pendingID()
        try check(bridge.handle(["claim", spoken]) == "ready")
        try check(bridge.handle(["done", spoken, "55", "down"]) == "accepted")
        try voice.receive(["type": final, "item_id": "b", "transcript": "scroll down"])
        try check(!bridge.busy)
        bridge.stop()
        try rejects { _ = try DesktopChannel.request([id, "next"]) }
        let session = ComputerUse()
        let start = ContinuousClock.now
        try check(!session.submit("visit google.com", now: start))
        try check(session.handle(["next"], now: start) == "waiting")
        try check(session.submit("visit google.com", now: start))
        try check(!session.submit("duplicate", now: start))
        let first = try session.pendingID()
        try check(session.handle(["done", first, "71", "visited"], now: start) == "stop")
        try check(session.handle(["claim", first], now: start) == "ready")
        try check(session.handle(["claim", first], now: start) == "stop")
        try check(session.handle(["done", first, "71", "visited"], now: start) == "accepted")
        try check(session.tab == "71")
        try check(session.handle(["done", first, "71", "visited"], now: start) == "stop")
        try check(session.submit("scroll down", now: start))
        let second = try session.pendingID()
        try check(session.handle(["claim", first], now: start) == "stop")
        try check(session.handle(["claim", second], now: start) == "ready")
        try check(session.handle(["done", second, "72", "down"], now: start) == "stop")
        try check(session.handle(["done", second, "71", "unknown"], now: start) == "stop")
        try check(session.handle(["done", second, "71", "down"], now: start) == "accepted")
        try check(session.submit("close this tab", now: start))
        let last = try session.pendingID()
        try check(session.handle(["claim", last], now: start.advanced(by: .seconds(91))) == "stop")
        try check(session.handle(["next"], now: start.advanced(by: .seconds(92))) == "stop")
        let other = ComputerUse()
        _ = other.handle(["next"])
        try check(other.submit("scroll down"))
        let cancelled = try other.pendingID()
        other.stop()
        try check(other.handle(["claim", cancelled]) == "stop")
        try check(other.handle(["next"]) == "stop")
    }
}

extension ComputerUse {
    fileprivate func pendingID() throws -> String {
        let response = handle(["next"])
        guard let json = try JSONSerialization.jsonObject(with: Data(response.utf8)) as? JSON,
            let id = json["id"] as? String
        else { throw Failure("Missing Computer Use request") }
        return id
    }
}

extension Checks {
    /// An opt-in rehearsal with a real desktop chat and no personal audio or tabs.
    static func desktopDemo() async throws {
        guard let key = Realtime.parseKey(try String(contentsOfFile: ".env", encoding: .utf8)) else {
            throw Failure("No Realtime key in .env")
        }
        let host = ComputerUse()
        host.start()
        defer { host.stop() }
        guard let id = host.sessionID else { throw Failure(host.status) }
        print("Temporary test session", id.uuidString)
        fflush(stdout)
        func wait(_ predicate: () -> Bool) async throws {
            while !predicate() && !host.ended { try await Task.sleep(for: .milliseconds(100)) }
            if host.ended { throw Failure(host.status) }
        }
        try await wait { host.connected }
        let voice = GeneratedVoice()
        for (request, result) in [
            ("Go to google.com", "Page opened"),
            ("Type swift programming into the Google search box", "Search text entered"),
            ("Search for swift programming", "Search results loaded"),
            ("Scroll down the page", "Scrolled down"),
            ("Close this tab", "Tab closed"),
        ] {
            if result == "Scrolled down" {
                host.startVoice(Realtime(audio: voice), key: key)
                try await wait { voice.input != nil || host.voice == nil }
                guard voice.input != nil else { throw Failure(host.status) }
                try await voice.say(request)
                try await wait { host.busy || host.voice == nil || host.status == "Codex · " + result }
                guard host.voice != nil else { throw Failure(host.status) }
            } else {
                try check(host.submit(request))
            }
            try await wait { !host.busy }
            try check(host.status == "Codex · " + result)
            print("Received", result)
            fflush(stdout)
        }
        try check(host.tab == nil)
    }
}
