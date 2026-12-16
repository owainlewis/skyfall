import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

@MainActor final class Fixture: Planner {
    let destination = "Synthetic"
    var response = #"{"action":"click","x":250,"y":500}"#
    var calls = 0
    var last = ""
    var textOnly = false
    var held = false
    var release: CheckedContinuation<Void, Never>?
    func plan(_ request: PlanRequest) async throws -> String {
        calls += 1
        last = request.prompt
        textOnly = request.png == nil
        if held { await withCheckedContinuation { release = $0 } }
        return response
    }
}

extension Checks {
    static func until(file: String = #fileID, line: Int = #line, _ condition: () -> Bool) async throws {
        for _ in 0..<200 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        throw Failure("Condition timed out at \(file):\(line)")
    }

    static func pixels(_ value: Int) throws -> Snapshot {
        let c = CGContext(
            data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor(srgbRed: CGFloat(value) / 255, green: 0, blue: 0, alpha: 1))
        c.fill(CGRect(x: 1, y: 1, width: 1, height: 1))
        return try Snapshot(c.makeImage()!)
    }

    static func visual() async throws {
        try check(try pixels(1).digest != pixels(2).digest)
        let png = try await pixels(42).png()
        try check(NSBitmapImageRep(data: png)?.pixelsWide == 8)

        let bounds = CGRect(x: -960, y: 30, width: 800, height: 400)
        for bad in [
            #"{"action":"done","action":"done"}"#,
            "{}", "[]", #"{"action":"click","x":0.5,"y":0}"#, "click", #"{"action":"click","x":true,"y":0}"#,
            #"{"action":"click","x":1000,"y":0}"#, #"{"action":"click","x":0,"y":-1}"#,
            #"{"action":"type","text":"\n"}"#, #"{"action":"key","text":"return"}"#,
            #"{"action":"done","extra":0}"#, #"{"action":"shell"}"#,
        ] {
            try rejects { _ = try Proposal.decode(bad, bounds: bounds) }
        }
        let fixture = Fixture()
        let state = Controller(planner: fixture)
        let target = Target(pid: 42, name: "Example")
        let window = Window(target: target, number: 1, bounds: bounds)
        let front: JSON = [
            kCGWindowBounds as String: bounds.dictionaryRepresentation,
            kCGWindowNumber as String: window.number,
            kCGWindowOwnerPID as String: target.pid,
        ]
        var popup = front
        popup[kCGWindowNumber as String] = CGWindowID(2)
        let center = CGPoint(x: bounds.midX, y: bounds.midY)
        try check(window.isExposed(at: center, in: [front, popup]))
        try check(!window.isExposed(at: center, in: [popup, front]))
        try check(!window.isExposed(at: center, in: []))
        let focus = AXUIElementCreateApplication(42)
        var pixel = 1
        var captures = 0
        var sent: [Action] = []
        state.front = { target }
        state.currentWindow = { _ in window }
        state.capture = { window in
            captures += 1
            return Frame(window: window, focus: focus, snapshot: try pixels(pixel))
        }
        state.perform = { action, _, _, done in
            sent.append(action)
            done(nil)
        }
        state.focused = { _ in focus }
        state.input = "enter"
        state.submit()
        let enter = state.operation
        try check(sent.isEmpty && state.submission != nil)
        state.enter(UUID())
        try check(sent.isEmpty)
        state.enter(enter)
        state.enter(enter)
        try check(sent == [.key(.enter)])
        state.input = "next tab"
        state.submit()
        try check(captures == 0 && fixture.calls == 0)
        sent = []
        func request() -> UUID {
            state.input = "find the inspector"
            state.submit()
            return state.operation
        }
        let id = request()
        try check(captures == 0 && state.sharing != nil)
        state.share(id)
        try await until { state.review != nil }
        try check(sent.isEmpty && captures == 1)
        state.approve(UUID())
        try check(state.review != nil)
        state.approve(id)
        state.approve(id)
        try await until { !state.supervised }
        try check(sent == [.click(CGPoint(x: -760, y: 230))] && captures == 2)
        let stale = request()
        state.share(stale)
        try await until { state.review != nil }
        pixel = 2
        state.approve(stale)
        try await until { !state.supervised }
        try check(sent.count == 1 && state.status == Window.changed.message)
        fixture.response = #"{"action":"type","text":"hello"}"#
        let changed = request()
        state.share(changed)
        try await until { state.review != nil }
        state.currentWindow = { _ in Window(target: target, number: 2, bounds: bounds) }
        state.approve(changed)
        try await until { !state.supervised }
        try check(sent.count == 1)
        state.currentWindow = { _ in window }
        let stuck = request()
        state.share(stuck)
        try await until { state.review != nil }
        state.approve(stuck, continuing: true)
        try await until { !state.supervised }
        try check(sent.count == 2 && state.status.contains("did not change"))
        sent = []
        state.perform = { action, _, _, done in
            sent.append(action)
            pixel += 1
            done(nil)
        }
        state.share(request())
        for step in 1...4 {
            try await until { state.review != nil }
            try check(state.review?.canContinue == (step < 4))
            if step > 1 { try check(fixture.last.contains("Already dispatched")) }
            state.approve(state.operation, continuing: true)
            try await until { sent.count == step }
        }
        try check(!state.supervised && sent.count == 4)
        fixture.held = true
        for timeout in [false, true] {
            let pending = request()
            state.share(pending)
            try await until { fixture.release != nil }
            if timeout { state.timeout(pending, seconds: 0) } else { state.stop() }
            try await until { !state.supervised }
            fixture.release?.resume()
            fixture.release = nil
            await Task.yield()
            state.approve(pending)
            try check(sent.count == 4 && state.review == nil)
        }
        state.capture = { _ in throw Failure("Denied") }
        state.share(request())
        try await until { !state.supervised }
        try check(state.status == "Denied")
        try rejects {
            try state.terra.receive(Data(#"{"id":5,"method":"item/commandExecution/requestApproval"}"#.utf8))
        }
    }
}
