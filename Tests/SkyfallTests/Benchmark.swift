import Foundation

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
    }
}
