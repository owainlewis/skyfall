import AppKit

#if SWIFT_PACKAGE
    @testable import Skyfall
#endif

extension Checks {
    static func benchmark() throws {
        let state = Controller()
        let corpus = ["open Calculator", "scroll down", "next tab", "zoom in", "type hello", "press left"]
        var samples: [Double] = []
        var start: UInt64 = 0
        state.perform = { _, _, _, done in
            let elapsed = DispatchTime.now().uptimeNanoseconds - start
            samples.append(Double(elapsed) / 1_000_000)
            done(nil)
        }
        for i in 0..<10_500 {
            state.input = corpus[i % corpus.count]
            start = DispatchTime.now().uptimeNanoseconds
            state.submit()
        }
        try check(samples.count == 10_500)
        let sorted = samples.dropFirst(500).sorted()
        print(
            String(
                format: "Committed text to executor, 10000 samples · p50 %.4f ms · p95 %.4f ms",
                sorted[4999], sorted[9499]))
        try check(sorted[9499] < 50)
        try costs()
    }
}

extension Checks {
    static func sampleWindow() -> CGImage {
        let context = CGContext(
            data: nil, width: 1280, height: 800, bitsPerComponent: 8, bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        for row in 0..<800 {
            let value = CGFloat(row % 63) / 63
            context.setFillColor(CGColor(red: value, green: 0.5, blue: 1 - value, alpha: 1))
            context.fill(CGRect(x: 0, y: row, width: 1280, height: 1))
        }
        return context.makeImage()!
    }

    static func measure(_ label: String, samples: Int, run: () throws -> Void) rethrows {
        var durations = [Double]()
        for i in 0..<(samples + 5) {
            let start = DispatchTime.now().uptimeNanoseconds
            try run()
            if i >= 5 {
                durations.append(Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000)
            }
        }
        durations.sort()
        print(
            label,
            String(
                format: "%d samples · p50 %.4f ms · p95 %.4f ms", samples, durations[samples / 2 - 1],
                durations[samples * 95 / 100 - 1]))
    }

    static func costs() throws {
        try measure("Calculator bundle lookup", samples: 200) {
            _ = try Desktop.application("Calculator")
        }
        let image = sampleWindow()
        let first = try Snapshot(image)
        try measure("1280×800 verification", samples: 100) {
            let second = try Snapshot(image)
            try check(first.digest == second.digest)
        }
    }
}
