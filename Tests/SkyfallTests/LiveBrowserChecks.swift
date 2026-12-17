import AppKit
import SwiftUI

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func liveBrowserChecks() async throws {
        let draw =
            ##"{"action":"draw","shapes":[["#E87227","#113355",3,300,192,100,120],["none","#113355",2,"M10 20 Q 30 40 50 60 Z"]]}"##
        let prompt = "Can you draw a fox in the browser?"
        guard case .draw(let shapes) = try BrowserPlan.decode(draw, for: prompt) else {
            throw Failure("No drawing")
        }
        try check(shapes.count == 2)
        let pinned = BrowserPage.Frame(
            png: Data([1]), revision: 1, url: BrowserPage.paint, time: .now, canvas: "a")
        var refreshed = BrowserPage.Frame(
            png: Data([2]), revision: 1, url: BrowserPage.paint, time: .now, canvas: "a")
        try check(pinned.matches(refreshed, for: .draw(shapes)))
        try check(!pinned.matches(refreshed, for: .link(12, 13)))
        var article = pinned
        article.links = [
            .init(href: "https://en.wikipedia.org/wiki/Dog", text: "Dog", x: 10, y: 10, width: 40, height: 30)
        ]
        refreshed.links = article.links
        try check(article.matches(refreshed, for: .link(12, 13)))
        refreshed.links = [
            .init(href: "https://en.wikipedia.org/wiki/Cat", text: "Cat", x: 10, y: 10, width: 40, height: 30)
        ]
        try check(!article.matches(refreshed, for: .link(12, 13)))
        refreshed.canvas = "b"
        try check(!pinned.matches(refreshed, for: .answer("unchanged")))
        try check(!pinned.matches(refreshed, for: .draw(shapes)))
        let fractional = draw.replacingOccurrences(of: ",3,300", with: ",2.5,300.5")
            .replacingOccurrences(of: "M10 20 Q", with: "M10.5 20 L11 21 14 25 Q")
        try check((try? BrowserPlan.decode(fractional, for: prompt)) != nil)
        for raw in [
            draw.replacingOccurrences(of: "300", with: "99999"),
            draw.replacingOccurrences(of: "300", with: "true"),
            draw.replacingOccurrences(of: "#113355", with: "url(x)"),
            draw.replacingOccurrences(of: "10 20", with: "10 20);location.reload("),
            draw.replacingOccurrences(of: "10 20", with: "10 20e999"),
            draw.replacingOccurrences(of: "10 20", with: "10 9999999999"),
            draw.replacingOccurrences(of: "Q 30", with: "Q"),
            draw.replacingOccurrences(of: "{", with: #"{"action":"answer","#),
            #"{"action":"draw","shapes":[]}"#, #"{"action":"script","text":"alert()"}"#,
        ] {
            try check((try? BrowserPlan.decode(raw, for: prompt)) == nil)
        }
        for words in [
            "What's on screen?", "Don't draw a fox", "How do I draw a fox?", "stop", "Open calculator",
            "Give me a description of this picture", "Make a list of the animals",
        ] {
            try check((try? BrowserPlan.decode(draw, for: words)) == nil)
        }
        let link = #"{"action":"link","x":125,"y":234}"#
        try check((try? BrowserPlan.decode(link, for: "Open Calculator")) == nil)
        try check((try? BrowserPlan.decode(link, for: "Open the first article")) != nil)
        for url in [
            "https://jspaint.app.evil.com/", "http://jspaint.app/", "https://a@jspaint.app/",
            "https://jspaint.app:8000/", "https://jspaint.app/#load:x", "file:///secret",
        ] {
            try check(!BrowserPage.allowed(URL(string: url)!))
        }
        try check(BrowserPage.allowed(URL(string: "https://jspaint.app/#local:abc123")!))
    }
}

extension Checks {
    static func browserSurface() async throws {
        _ = NSApplication.shared
        let page = BrowserPage(reading: false)
        defer { page.close() }
        page.failed = { print($0) }
        page.open()
        let start = ContinuousClock.now
        let frame = try await page.fresh(after: start)
        print("JS Paint ready", start.duration(to: .now))
        let plan = try BrowserPlan.decode(
            ##"{"action":"draw","shapes":[["#e87338","#231109",5,320,180,100,120]]}"##, for: "Draw an oval")
        try await Task.sleep(for: .seconds(2))
        print(try await page.apply(plan, to: frame))
        let after = try await page.fresh(after: .now)
        try check(after.png != frame.png)
        do {
            _ = try await page.apply(plan, to: frame)
            throw Failure("Accepted a stale frame")
        } catch let failure as Failure {
            try check(failure.localizedDescription.contains("changed"))
        }
        let bytes = try await page.canvasPNG()
        try check(NSBitmapImageRep(data: bytes) != nil)
        let extra = try BrowserPlan.decode(
            ##"{"action":"draw","shapes":[["#112233","none",0,90,50,20,20]]}"##, for: "Add a dot")
        let paste = Task { try await page.apply(extra, to: after) }
        try await until { page.pendingPaste }
        paste.cancel()
        do {
            _ = try await paste.value
            throw Failure("Late paste committed")
        } catch is CancellationError {}
        try await Task.sleep(for: .milliseconds(500))
        do {
            _ = try await page.canvasPNG()
            throw Failure("Saved an uncommitted paste")
        } catch let error as Failure {
            try check(error.message == BrowserPage.recovery)
        }
        let wiki = BrowserPage(reading: true)
        defer { wiki.close() }
        wiki.open()
        let home = try await wiki.fresh(after: .now)
        print(try await wiki.scroll(up: false, target: home))
        let next = try await wiki.fresh(after: .now)
        try check(next.png != home.png)
        print("Browser surfaces passed")
    }
}

extension Checks {
    static func untilListening(_ stream: Realtime) async throws {
        for _ in 0..<250 {
            if stream.phase == .listening { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure("Realtime microphone did not start")
    }
    static func browserVoice() async throws {
        _ = NSApplication.shared
        guard let key = Realtime.parseKey(try String(contentsOfFile: ".env", encoding: .utf8)) else {
            throw Failure("No Realtime key in .env")
        }
        let controller = Controller()
        let voice = GeneratedVoice()
        let stream = Realtime(audio: voice)
        controller.connect(stream)
        stream.start(key: key)
        try await untilListening(stream)
        controller.liveBrowser()
        guard let session = controller.browserSession else { throw Failure("Browser not created") }
        defer { controller.stop() }
        func wait(_ predicate: () -> Bool) async throws {
            let end = ContinuousClock.now.advanced(by: .seconds(70))
            while !predicate() {
                guard session.page != nil, ContinuousClock.now < end else { throw Failure(session.status) }
                try await Task.sleep(for: .milliseconds(50))
            }
        }
        session.open(reading: false)
        try await wait { session.ready }
        guard let page = session.page as? BrowserPage, let before = page.latest else {
            throw Failure("No page")
        }
        try check(session.voice === stream)
        try await wait { voice.input != nil || session.voice == nil }
        guard voice.input != nil else { throw Failure(session.status) }
        let start = ContinuousClock.now
        try await voice.say("Draw a dog in the browser.")
        try await wait { session.committed > 0 && !session.busy || session.voice == nil }
        session.mute()
        print(
            "Voice through redraw", start.duration(to: .now), "Planning", session.planningTime,
            "Apply and refresh", session.actionTime, "Sample", page.captureDuration, "Frame age",
            session.frameAge, "Frames", page.samples)
        fflush(stdout)
        guard session.committed == 1, session.drawings == 1, let after = page.latest, after.png != before.png
        else { throw Failure(session.status) }
        try after.png.write(to: URL(fileURLWithPath: ".build/browser-dog.png"))
        session.submit("What animal is visible in the middle of the canvas? Answer with its name only.")
        try await wait { !session.busy }
        guard let animal = session.lastAnswer?.lowercased(),
            ["dog", "puppy", "canine"].contains(where: animal.contains)
        else {
            throw Failure("Independent readback failed. " + session.status)
        }
        print("PASS · independent visual readback", animal)
    }
}

@MainActor private final class TestPage: BrowserSurface {
    var latest: BrowserPage.Frame? = .init(png: Data([2]), revision: 0, url: BrowserPage.paint, time: .now)
    var failed: ((String) -> Void)?
    var closed: (() -> Void)?
    var effects = 0
    func open() {}
    func close() { latest = nil }
    func show() {}
    func fresh(after time: ContinuousClock.Instant) async throws -> BrowserPage.Frame {
        guard let latest else { throw Failure("Closed") }
        return latest
    }
    func apply(_ plan: BrowserPlan, to target: BrowserPage.Frame) async throws -> String {
        effects += 1
        return "applied"
    }
    func scroll(up: Bool, target: BrowserPage.Frame) async throws -> String {
        effects += 1
        return "scrolled"
    }
}

extension Checks {
    static func browserLifecycle() async throws {
        let fixture = Fixture()
        fixture.response = ##"{"action":"draw","shapes":[["#fff111","none",0,20,25,6,4]]}"##
        let page = TestPage()
        let session = LiveBrowser(planner: fixture)
        session.submit("Draw an oval")
        try check(session.committed == 0 && fixture.calls == 0)
        session.share(page, reading: false)
        try await until { session.ready }
        session.voiceShortcut()
        try check(session.voice == nil && session.status.contains("Start voice"))
        let voice = Realtime(audio: GeneratedVoice())
        session.startVoice(voice, key: nil)
        try voice.receive(["type": "input_audio_buffer.cleared"])
        let event = "conversation.item.input_audio_transcription.completed"
        try voice.receive(["type": "input_audio_buffer.speech_started", "item_id": "1"])
        try voice.receive(["type": event, "item_id": "1", "transcript": "Draw an oval"])
        try check(session.committed == 0)
        try voice.receive(["type": "input_audio_buffer.committed", "item_id": "1"])
        try await until { !session.busy }
        try voice.receive(["type": event, "item_id": "1", "transcript": "Draw another oval"])
        try check(session.committed == 1 && !fixture.textOnly && page.effects == 1)
        try check(session.lastDrawing == "Draw an oval" && session.lastRequest == "Draw an oval")
        try voice.receive(["type": "input_audio_buffer.speech_started", "item_id": "2"])
        page.latest = .init(png: Data([3]), revision: 1, url: BrowserPage.paint, time: .now)
        try voice.receive(["type": event, "item_id": "2", "transcript": "Draw another oval"])
        try voice.receive(["type": "input_audio_buffer.committed", "item_id": "2"])
        try check(session.committed == 1 && fixture.calls == 1)
        session.voiceShortcut()
        try check(session.voice == nil && session.ready)
        fixture.held = true
        for cancel in [session.halt, session.stop] {
            session.submit("Draw an oval")
            try await until { fixture.release != nil }
            cancel()
            fixture.release?.resume()
            fixture.release = nil
            await Task.yield()
            try check(!session.busy && page.effects == 1)
        }
        try check(session.page == nil && session.voice == nil && page.latest == nil)
        let state = Controller()
        state.refreshPermissions(trusted: false)
        try check(!state.showAccessHelp)
        state.status = Desktop.accessRequired.message
        try check(state.showAccessHelp)
        let active = Realtime(audio: GeneratedVoice())
        state.connect(active)
        try active.receive(["type": "input_audio_buffer.speech_started", "item_id": "old"])
        let testPlanner = Fixture()
        testPlanner.response = fixture.response
        state.liveBrowser(planner: testPlanner)
        try check(state.browserSession?.voice === active)
        try check(state.browserSession != nil && state.live == nil && state.desktop == nil)
        let waiting = TestPage()
        waiting.latest = nil
        state.browserSession?.share(waiting, reading: false)
        try active.receive(["type": "input_audio_buffer.speech_started", "item_id": "preSwitch"])
        try active.receive(["type": "input_audio_buffer.committed", "item_id": "preSwitch"])
        try active.receive(["type": event, "item_id": "preSwitch", "transcript": "Draw a circle"])
        try check(state.browserSession?.input == "")
        try active.receive(["type": "input_audio_buffer.cleared"])
        try active.receive(["type": "input_audio_buffer.speech_started", "item_id": "pending"])
        try active.receive(["type": "input_audio_buffer.committed", "item_id": "pending"])
        try active.receive(["type": event, "item_id": "pending", "transcript": "Draw an oval"])
        try check(state.browserSession?.input == "Draw an oval")
        waiting.latest = .init(png: Data([4]), revision: 1, url: BrowserPage.paint, time: .now)
        try await until { state.browserSession?.ready == true }
        try await until { waiting.effects == 1 }
        try check(testPlanner.calls == 1)
        state.emergencyStop()
        try check(state.browserSession?.ready == true)
        state.hide()
        try check(state.browserSession?.ready == true)
        state.stop()
        try check(state.browserSession == nil)
        let slow = TestPage()
        slow.latest = nil
        let demo = LiveBrowser(planner: testPlanner)
        let speech = Realtime(audio: GeneratedVoice())
        demo.share(slow, reading: false)
        demo.startVoice(speech, key: nil)
        try speech.receive(["type": "input_audio_buffer.cleared"])
        try speech.receive(["type": "input_audio_buffer.speech_started", "item_id": "drawing"])
        try speech.receive(["type": "input_audio_buffer.committed", "item_id": "drawing"])
        try speech.receive(["type": event, "item_id": "drawing", "transcript": "Draw an oval"])
        try speech.receive(["type": "input_audio_buffer.speech_started", "item_id": "stop"])
        slow.latest = .init(png: Data([4]), revision: 0, url: BrowserPage.paint, time: .now)
        try await until { demo.ready }
        try speech.receive(["type": "input_audio_buffer.committed", "item_id": "stop"])
        try speech.receive(["type": event, "item_id": "stop", "transcript": "Stop."])
        try check(demo.voice == nil && demo.committed == 0 && testPlanner.calls == 1)
        slow.failed?("Site unavailable")
        try check(demo.page == nil && demo.notice == "Site unavailable")
    }
}

extension Checks {
    static func browserRead() async throws {
        _ = NSApplication.shared
        let state = Controller()
        state.realtimeEnabled = true
        state.liveBrowser()
        guard let session = state.browserSession else { throw Failure("missing browser") }
        defer { state.stop() }
        let panel = CommandPanel()
        let host = NSHostingView(rootView: Widget(state: state))
        host.sizingOptions = [.minSize, .intrinsicContentSize, .maxSize]
        panel.contentView = host
        panel.setContentSize(host.fittingSize)
        panel.makeKeyAndOrderFront(nil)
        defer { panel.orderOut(nil) }
        session.open(reading: true)
        try await waitForBrowser { session.ready }
        try await Task.sleep(for: .seconds(1))
        let before = session.page?.latest?.url
        session.submit("Open the featured article")
        try await waitForBrowser { !session.busy }
        guard session.page?.latest?.url != before, session.status.hasPrefix("Opened ") else {
            throw Failure(session.status)
        }
        print("Verified article navigation")
        session.submit("Scroll down the page")
        try await waitForBrowser { !session.busy }
        guard session.status == "Scrolled down." else { throw Failure(session.status) }
        print("PASS · panel, visible link, navigation and scroll")
    }
    private static func waitForBrowser(_ predicate: () -> Bool) async throws {
        for _ in 0..<650 {
            if predicate() { return }
            try await Task.sleep(for: .milliseconds(100))
        }
        throw Failure("timed out")
    }
}
