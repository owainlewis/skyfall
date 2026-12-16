import AppKit

/// Launch Services may otherwise reuse yesterday's running binary after a rebuild.
@main enum Launch {
    static func fail(_ text: String) -> Never {
        FileHandle.standardError.write(Data((text + "\n").utf8))
        exit(1)
    }

    @MainActor static func main() async {
        let url = URL(fileURLWithPath: ".build/Skyfall.app").standardizedFileURL
        let identifier = "org.skyfall.widget"
        guard Bundle(url: url)?.bundleIdentifier == identifier else { fail("Missing Skyfall bundle.") }
        let executable = url.appendingPathComponent("Contents/MacOS/Skyfall")
        let modified = try? executable.resourceValues(forKeys: [.contentModificationDateKey])
            .contentModificationDate
        let running = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).filter {
            app in
            guard app.bundleURL?.resolvingSymlinksInPath() == url.resolvingSymlinksInPath(),
                let modified, let launched = app.launchDate
            else { return true }
            return launched < modified
        }
        for app in running { app.terminate() }
        for _ in 0..<50 {
            if running.allSatisfy({ $0.isTerminated }) { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        guard running.allSatisfy({ $0.isTerminated }) else {
            fail("Skyfall is still running. Quit it using the power button and retry.")
        }
        do {
            let app = try await NSWorkspace.shared.openApplication(at: url, configuration: .init())
            guard app.bundleURL?.resolvingSymlinksInPath() == url.resolvingSymlinksInPath() else {
                fail("macOS launched a different copy of Skyfall.")
            }
            print("Running \(url.path) (PID \(app.processIdentifier))")
        } catch {
            fail("Could not launch Skyfall. " + error.localizedDescription)
        }
    }
}
