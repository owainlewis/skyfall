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
    static func terraChecks() throws {
        let state = Controller()
        try check(state.planner as? Terra === state.terra)
        var result: JSON = [
            "model": "gpt-6.1-terra", "modelProvider": "openai", "approvalPolicy": "never",
            "sandbox": ["type": "readOnly"], "thread": ["ephemeral": true],
        ]
        try check(Terra.accepts(result))
        for (key, value) in [
            "model": "different", "modelProvider": "other", "approvalPolicy": "on-request",
            "sandbox": ["type": "workspaceWrite"], "thread": ["ephemeral": false],
        ] as JSON {
            let saved = result[key]
            result[key] = value
            try check(!Terra.accepts(result))
            result[key] = saved
        }
    }
}
