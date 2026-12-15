import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func sample() throws -> PlanRequest {
        let c = CGContext(
            data: nil, width: 800, height: 400, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        c.setFillColor(CGColor.white)
        c.fill(CGRect(x: 0, y: 0, width: 800, height: 400))
        c.setFillColor(CGColor(red: 1, green: 0, blue: 0, alpha: 1))
        c.fill(CGRect(x: 500, y: 240, width: 200, height: 120))
        let png = NSBitmapImageRep(cgImage: c.makeImage()!).representation(using: .png, properties: [:])!
        return PlanRequest(prompt: "Click the center of the red rectangle.", png: png)
    }

    static func exercise(_ planner: Planner) async throws {
        let request = try sample()
        let task = Task { try await planner.plan(request) }
        let timer = Task {
            try await Task.sleep(for: .seconds(45))
            task.cancel()
        }
        defer { timer.cancel() }
        let start = ContinuousClock.now
        let result = try await task.value
        let proposal = try Proposal.decode(result, bounds: CGRect(x: 0, y: 0, width: 800, height: 400))
        guard case .act(.click(let point)) = proposal, (500..<700).contains(point.x),
            (40..<160).contains(point.y)
        else { throw Failure("Missed synthetic rectangle") }
        print("Synthetic click", point, "validated in", start.duration(to: .now))
    }
}

extension Checks {
    static func compatibleChecks() throws {
        let state = Controller()
        state.compatible = true
        state.endpoint = Compatible.local
        state.model = "example"
        try check(try state.selected() is Compatible)
        let env = ["SKYFALL_API_KEY": "test", "SKYFALL_ENDPOINT": Compatible.local]
        let planner = try Compatible(endpoint: Compatible.local, model: "vision", environment: env)
        let sample = try sample()
        let request = try planner.message(sample)
        try check(request.url?.absoluteString == Compatible.local && request.httpMethod == "POST")
        try check(request.value(forHTTPHeaderField: "Authorization") == "Bearer test")
        let json = try JSONSerialization.jsonObject(with: request.httpBody!) as! JSON
        let messages = json["messages"] as! [JSON]
        let content = messages[1]["content"] as! [JSON]
        try check(content[1]["text"] as? String == sample.prompt)
        try check((content[0]["image_url"] as? JSON)?["url"] as? String == sample.imageURL)
        let other = try Compatible(
            endpoint: "https://example.org/completions", model: "vision", environment: env)
        try check(try other.message(sample).value(forHTTPHeaderField: "Authorization") == nil)
        for url in [
            "file:///tmp", "http://example.com", "https://key@example.org", "https://example.org?secret=key",
        ] {
            try rejects { _ = try Compatible(endpoint: url, model: "test") }
        }
        let body = Data(#"{"choices":[{"message":{"content":"{\"action\":\"done\"}"}}]}"#.utf8)
        let result = try Compatible.content(body, status: 200)
        try check(try Proposal.decode(result, bounds: .zero) == .done)
        try rejects { _ = try Compatible.content(body, status: 401) }
        try rejects { _ = try Compatible.content(Data(), status: 200) }
    }
}
